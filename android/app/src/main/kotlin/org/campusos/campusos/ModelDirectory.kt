package org.campusos.campusos

import android.app.Activity
import android.app.AlertDialog
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import okhttp3.OkHttpClient
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

internal class ModelDirectory(private val host: Activity) {
    private val main = Handler(Looper.getMainLooper())
    private val preference by lazy { ModelPreference(host.applicationContext) }
    private var session: ChatArchiveSession? = null
    private var channel: MethodChannel? = null
    private var cancel: (() -> Unit)? = null

    fun pause() { cancel?.invoke() }

    fun close() {
        pause()
        channel?.setMethodCallHandler(null)
        channel = null
        session?.close()
        session = null
    }

    fun bind(messenger: BinaryMessenger) {
        close()
        val active = ChatArchiveSession(storage) { main.post(it) }
        session = active
        channel = MethodChannel(messenger, "org.campusos/model-directory").also { bridge ->
            bridge.setMethodCallHandler { call, reply ->
                when (call.method) {
                    "load", "save", "clear" -> try {
                        active.submit({ preference.access(call.method, call.arguments, active) }) {
                            if (it == null) reply.error("storage", null, null) else reply.success(it)
                        }
                    } catch (_: RuntimeException) { reply.error("storage", null, null) }
                    "list" -> {
                        val source = ModelCatalog.entries.singleOrNull { it.provider == call.arguments }
                        if (source == null || cancel != null || host.isFinishing || host.isDestroyed ||
                            !host.hasWindowFocus()) reply.error("unavailable", null, null)
                        else if (source.locked) confirm(source, reply)
                        else fetch(source, "", reply)
                    }
                    "cancel" -> { pause(); reply.success(null) }
                    else -> reply.notImplemented()
                }
            }
        }
    }

    private fun confirm(source: ModelCatalog, reply: MethodChannel.Result) {
        val field = EditText(host).apply {
            hint = "本次 API 密钥"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD or
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or EditorInfo.IME_ACTION_DONE
            isSingleLine = true
            isSaveEnabled = false
            isLongClickable = false
            filterTouchesWhenObscured = true
            if (Build.VERSION.SDK_INT >= 26) importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            if (Build.VERSION.SDK_INT >= 29) importantForContentCapture = View.IMPORTANT_FOR_CONTENT_CAPTURE_NO
        }
        val dialog = AlertDialog.Builder(host).setTitle("获取 " + source.name + " 模型")
            .setMessage(source.endpoint + "\n仅向此地址查询模型列表。密钥用后即弃，不发送聊天内容。")
            .setView(field).setNegativeButton("取消", null).setPositiveButton("获取模型", null).create()
        dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        var closed = false
        fun finish(secret: String? = null) {
            if (closed) return
            closed = true
            field.text.clear()
            cancel = null
            dialog.dismiss()
            if (secret == null) reply.success(null) else fetch(source, secret, reply)
        }
        cancel = { finish() }
        dialog.setOnDismissListener { finish() }
        try {
            dialog.show()
            dialog.window?.decorView?.filterTouchesWhenObscured = true
        } catch (_: RuntimeException) { return finish() }
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).apply {
            filterTouchesWhenObscured = true
            setOnTouchListener { _, event ->
                val blocked = Build.VERSION.SDK_INT >= 29 &&
                    event.flags and MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED != 0
                if (blocked) finish()
                blocked
            }
            setOnClickListener {
                if (closed || !dialog.isShowing || !hasWindowFocus() || host.isDestroyed || host.isFinishing)
                    return@setOnClickListener
                val key = field.text.toString().trim()
                if (!key.matches(Regex("[!-~]{8,1024}"))) field.error = "请检查本次密钥"
                else finish(key)
            }
        }
    }

    private fun fetch(source: ModelCatalog, secret: String, reply: MethodChannel.Result) {
        val call = try { client.newCall(source.request(secret)) }
            catch (_: Exception) { return reply.error("invalid", null, null) }
        var done = false
        cancel = {
            done = true
            cancel = null
            call.cancel()
            reply.success(null)
        }
        Thread {
            var failure = "unavailable"
            val rows = try {
                call.execute().use { response ->
                    if (response.code == 401 || response.code == 403) failure = "denied"
                    require(response.code == 200)
                    val input = checkNotNull(response.body).source()
                    require(!input.request(4194305L))
                    source.parse(input.readUtf8(), secret)
                }
            } catch (_: Exception) { null }
            main.post {
                if (!done) {
                    cancel = null
                    if (rows == null) reply.error(failure, null, null) else reply.success(rows)
                }
            }
        }.start()
    }

    private companion object {
        val client by lazy {
            OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
                .retryOnConnectionFailure(false).callTimeout(20, TimeUnit.SECONDS).build()
        }
        val storage = ThreadPoolExecutor(1, 1, 30, TimeUnit.SECONDS, ArrayBlockingQueue(8))
    }
}
