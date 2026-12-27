package org.campusos.campusos

import android.app.Activity
import android.app.AlertDialog
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.InputType
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Local, one-use authorization for the trusted ModelApi callback only. */
internal class ModelConsent(private val host: Activity) {
    private val main = Handler(Looper.getMainLooper())
    private val grant = ModelGrant(SystemClock::elapsedRealtime)
    private val workers = WorkerSlots(SystemClock::elapsedRealtime)
    private val expire = Runnable { grant.revoke(); workers.revoke() }
    private var cancelPrompt: (() -> Unit)? = null
    private var streamId: String? = null
    private var stopStream: (() -> Unit)? = null
    private val agent = AgentTransfer()

    fun cancel() {
        main.removeCallbacks(expire)
        grant.revoke()
        workers.cancel()
        cancelPrompt?.invoke()
        stopStream?.invoke()
        agent.cancel()
    }

    // An unregistered build cannot request a credential or start a transport.
    // Only this native sender sees a credential. It must not return it in the reply.
    fun interface Sender {
        fun post(args: Map<*, *>, credential: String, reply: MethodChannel.Result)
    }

    private fun ready() = !host.isFinishing && !host.isDestroyed && host.hasWindowFocus()

    fun bind(messenger: BinaryMessenger, sender: Sender? = null) {
        val channel = MethodChannel(messenger, "org.campusos/approved_model")
        channel.setMethodCallHandler { call, reply ->
            if (call.method == "stopWorker") {
                workers.stop(call.arguments)
                return@setMethodCallHandler reply.success(null)
            }
            if (call.method == "askWorker") {
                val input = call.arguments as? Map<*, *>
                if (input == null || sender !== ModelTransport || !ready()) {
                    workers.stop(input?.get("key"))
                    return@setMethodCallHandler reply.error("denied", null, null)
                }
                return@setMethodCallHandler workers.send(input, { value, error ->
                    if (error == null) reply.success(value) else reply.error(error, null, null)
                }) { verified, secret, finish ->
                    ModelTransport.cancellable(verified, secret, object : MethodChannel.Result {
                        override fun success(value: Any?) = finish(value, null)
                        override fun error(code: String, message: String?, details: Any?) = finish(null, code)
                        override fun notImplemented() = finish(null, "unavailable")
                    }, worker = true)
                }
            }
            if (call.method == "stopAgent") {
                grant.stopAgent(call.arguments)
                agent.stop(call.arguments)
                return@setMethodCallHandler reply.success(null)
            }
            if (call.method == "stop") {
                grant.stop(call.arguments)
                if (call.arguments == streamId) stopStream?.invoke()
                return@setMethodCallHandler reply.success(null)
            }
            if (call.method != "ask") return@setMethodCallHandler reply.notImplemented()
            val args = call.arguments as? Map<*, *>
            if (!workers.pendingGrant) main.removeCallbacks(expire)
            if (args == null || sender == null || host.isFinishing || host.isDestroyed) {
                grant.revoke()
                return@setMethodCallHandler reply.error("denied", null, null)
            }
            val approved = grant.dispatch(args) { verified, credential ->
                if (verified["mode"] == "agent" || verified["mode"] == "agentFinal") {
                    if (sender !== ModelTransport) return@dispatch reply.error("denied", null, null)
                    agent.start(args["key"] as String, { value, error ->
                        if (error == null) reply.success(value) else reply.error(error, null, null)
                    }) { finish ->
                        ModelTransport.cancellable(verified, credential, object : MethodChannel.Result {
                            override fun success(value: Any?) = finish(value, null)
                            override fun error(code: String, message: String?, details: Any?) = finish(null, code)
                            override fun notImplemented() = finish(null, "unavailable")
                        })
                    }
                }
                else if (verified["stream"] != true) sender.post(verified, credential, reply)
                else if (sender !== ModelTransport || streamId != null) reply.error("denied", null, null)
                else {
                    val id = args["key"] as String
                    streamId = id
                    val result = object : MethodChannel.Result {
                        fun finish(send: () -> Unit) {
                            if (streamId != id) return
                            streamId = null
                            stopStream = null
                            send()
                        }
                        override fun success(value: Any?) = finish { reply.success(value) }
                        override fun error(code: String, message: String?, details: Any?) =
                            finish { reply.error(code, null, null) }
                        override fun notImplemented() = error("unavailable", null, null)
                    }
                    val abort = ModelTransport.cancellable(verified, credential, result) { part ->
                        if (streamId == id) channel.invokeMethod("delta", mapOf("id" to id, "text" to part))
                    }
                    if (streamId == id) stopStream = { abort(); result.error("stopped", null, null) }
                }
            }
            if (!approved) reply.error("denied", null, null)
        }

        MethodChannel(messenger, "org.campusos/consent").setMethodCallHandler { call, reply ->
            val worker = call.method == "confirmWorker"
            if (!worker && call.method !in setOf("confirmText","confirmStudy","confirmAgent"))
                return@setMethodCallHandler reply.notImplemented()
            if (sender == null || streamId != null || agent.busy || cancelPrompt != null || !ready())
                return@setMethodCallHandler reply.success(null)
            if (worker && sender !== ModelTransport || !worker && workers.busy)
                return@setMethodCallHandler reply.success(null)
            if (!worker) cancel() else {
                main.removeCallbacks(expire)
                grant.revoke()
                workers.revoke()
            }
            val fields = call.arguments as? Map<*, *> ?: return@setMethodCallHandler reply.success(null)
            val request = ModelGrant.Request.parse(
                if (call.method == "confirmAgent") fields.filterKeys { it != "effort" } else fields,
                allowEffort = worker || call.method == "confirmText"
            ) ?: return@setMethodCallHandler reply.success(null)
            if (worker && (!workers.accepts(request) ||
                    fields.keys.any { it !in setOf("provider", "model", "question", "account", "effort") }))
                return@setMethodCallHandler reply.success(null)
            val study = try {
                when (call.method) {
                    "confirmStudy" -> StudyPacket.create(request, fields)
                    "confirmAgent" -> AgentPacket.create(request, fields)
                    else -> null
                }
            } catch (_: Exception) { return@setMethodCallHandler reply.error("invalid", null, null) }
            val account = request.account
            val input = EditText(host).apply {
                hint = "本次 API 密钥"
                isSingleLine = true
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD or
                    InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or EditorInfo.IME_ACTION_DONE
                isSaveEnabled = false
                isLongClickable = false
                if (Build.VERSION.SDK_INT >= 29) importantForContentCapture = View.IMPORTANT_FOR_CONTENT_CAPTURE_NO
                if (Build.VERSION.SDK_INT >= 26) importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
                filterTouchesWhenObscured = true
            }
            val body = LinearLayout(host).apply {
                orientation = LinearLayout.VERTICAL
                if (Build.VERSION.SDK_INT >= 29) importantForContentCapture = View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS
                if (Build.VERSION.SDK_INT >= 26) importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
                val inset = (20 * resources.displayMetrics.density).toInt()
                setPadding(inset, inset, inset, inset)
                fun line(value: String) { addView(TextView(host).apply { text = value; textSize = 16f }) }
                line("服务商  ${request.provider}")
                line("模型  ${request.model}")
                if (worker) line("独立请求 · 仅发送下列内容，不含对话历史或工具")
                if (request.stream) line("流式回答 · 可停止接收正文")
                request.effort?.let { effort ->
                    val label = when (effort) {
                        "none" -> "关闭"
                        "low" -> "低"
                        "medium" -> "中"
                        "high" -> "高"
                        "xhigh" -> "超高"
                        "max" -> "最高"
                        else -> error("Unsupported effort")
                    }
                    line("推理强度  $label ($effort)")
                }
                if (account != null) line("账号编号  $account")
                line("\n本次发送原文")
                line(request.question)
                if (study != null) line("\n" + study.notice)
                line("\n密钥仅用于本次请求。确认后可能产生费用。")
                addView(input)
            }
            val dialog = AlertDialog.Builder(host).setTitle("核对发送内容")
                .setView(ScrollView(host).apply { addView(body) })
                .setNegativeButton("取消", null).setPositiveButton("确认发送", null).create()
            dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            var finished = false
            fun finish(receipt: String?) {
                if (finished) return
                finished = true
                input.text.clear()
                cancelPrompt = null
                dialog.dismiss()
                // The next prompt may be requested immediately. Wait for the
                // underlying activity to regain focus after dismissing this one.
                if (!worker || receipt == null) reply.success(receipt) else {
                    fun awaitFocus(left: Int) {
                        when {
                            ready() -> reply.success(receipt)
                            left <= 0 -> { workers.stop(receipt); reply.success(null) }
                            else -> main.postDelayed({ awaitFocus(left - 1) }, 25)
                        }
                    }
                    main.post { awaitFocus(20) }
                }
            }
            cancelPrompt = { finish(null) }
            dialog.setOnDismissListener { finish(null) }
            try {
                dialog.show()
                dialog.window?.decorView?.filterTouchesWhenObscured = true
            } catch (_: RuntimeException) {
                return@setMethodCallHandler finish(null)
            }
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).apply {
                filterTouchesWhenObscured = true
                setOnTouchListener { _, event ->
                    val partial = Build.VERSION.SDK_INT >= 29 &&
                        event.flags and MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED != 0
                    if (partial) finish(null)
                    partial
                }
                setOnClickListener {
                    if (finished || !dialog.isShowing || !hasWindowFocus() ||
                        host.isDestroyed || host.isFinishing) return@setOnClickListener
                    val receipt = if (worker) workers.approve(request, input.text.toString())
                        else grant.approve(request, input.text.toString(), study)
                    if (receipt == null) {
                        input.error = "请检查本次密钥"
                        return@setOnClickListener
                    }
                    main.postDelayed(expire, 5000)
                    finish(receipt)
                }
            }
        }
    }
}
