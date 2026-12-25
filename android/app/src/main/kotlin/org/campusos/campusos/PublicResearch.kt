package org.campusos.campusos

import android.app.Activity
import android.app.AlertDialog
import android.os.Handler
import android.os.Looper
import android.view.MotionEvent
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import okhttp3.Call
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** A visible, one-use decision, independent of browser profiles and model credentials. */
internal class PublicResearch(private val host: Activity) {
    private class Job(val id: Int, val reply: MethodChannel.Result) {
        val done = AtomicBoolean()
        var deadline: Runnable? = null
        @Volatile var call: Call? = null
        var prompt: AlertDialog? = null
    }
    private val main = Handler(Looper.getMainLooper())
    private val pool = Executors.newFixedThreadPool(2)
    private var pending: Job? = null

    private var channel: MethodChannel? = null

    fun bind(messenger: BinaryMessenger) {
        val current = MethodChannel(messenger, "org.campusos/public-web")
        channel = current
        current.setMethodCallHandler { call, reply ->
            val args = call.arguments as? Map<*, *>
                ?: return@setMethodCallHandler reply.error("invalid", null, null)
            val id = args["id"] as? Int
            if (id == null || id <= 0) return@setMethodCallHandler reply.error("invalid", null, null)
            if (call.method == "cancel") {
                pending?.takeIf { it.id == id }?.let { finish(it) }
                return@setMethodCallHandler reply.success(null)
            }
            if (call.method != "lookup") return@setMethodCallHandler reply.notImplemented()
            if (pending != null || host.isFinishing || host.isDestroyed || !host.hasWindowFocus()) {
                return@setMethodCallHandler reply.error("busy",null,null)
            }
            val input = (args["input"] as? String).orEmpty()
            val mode = (args["mode"] as? String).orEmpty()
            val target = runCatching { PublicWeb.destination(mode,input) }.getOrNull()
                ?: return@setMethodCallHandler reply.error("invalid",null,null)
            val job = Job(id, reply)
            pending = job
            val message = if (mode == "read") "读取以下公开网页及同域跳转，不使用登录信息。\n\n$target"
                else "仅向 ${target.host} 发送以下搜索词。请勿包含个人信息。\n\n$input"
            try {
                val dialog = AlertDialog.Builder(host)
                    .setTitle(if (mode == "read") "确认读取网页" else "确认联网搜索")
                    .setMessage(message)
                    .setNegativeButton("取消",null)
                    .setPositiveButton("允许这一次",null).create()
                job.prompt = dialog
                dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                dialog.setOnDismissListener { if (job.prompt === dialog) finish(job) }
                dialog.show()
                dialog.window?.decorView?.filterTouchesWhenObscured = true
                dialog.getButton(AlertDialog.BUTTON_POSITIVE).apply {
                    filterTouchesWhenObscured = true
                    setOnTouchListener { _, event ->
                        val obscured = android.os.Build.VERSION.SDK_INT >= 29 &&
                            event.flags and MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED != 0
                        if (obscured) finish(job)
                        obscured
                    }
                    setOnClickListener {
                        if (pending !== job || !hasWindowFocus() || !dialog.isShowing ||
                            host.isFinishing || host.isDestroyed) return@setOnClickListener
                        job.prompt = null
                        dialog.dismiss()
                        val deadline = Runnable { finish(job,error="timeout") }
                        job.deadline = deadline
                        main.postDelayed(deadline, 23000)
                        pool.execute {
                            try {
                                if (job.done.get()) return@execute
                                val rows = PublicWeb.load(mode, target) { next ->
                                    job.call = next
                                    if (job.done.get()) next.cancel()
                                }
                                main.post { finish(job, rows) }
                            } catch (e: Exception) {
                                val reason = when {
                                    e.message == "limited" -> "limited"
                                    e.message == "large" -> "large"
                                    e is IllegalArgumentException -> "blocked"
                                    else -> "network"
                                }
                                main.post { finish(job,error=reason) }
                            }
                        }
                    }
                }
            } catch (_: RuntimeException) {
                finish(job,error="busy")
            }
        }
    }

    private fun finish(job: Job, result: Any? = null, error: String? = null) {
        if (pending !== job || job.done.getAndSet(true)) return
        pending = null
        job.deadline?.let { main.removeCallbacks(it) }
        job.prompt?.dismiss()
        job.call?.cancel()
        job.call = null
        if (error == null) job.reply.success(result) else job.reply.error(error,null,null)
    }

    fun pause() {
        pending?.let { finish(it) }
    }

    fun close() {
        channel?.setMethodCallHandler(null)
        channel = null
        pause()
        main.removeCallbacksAndMessages(null)
        pool.shutdownNow()
    }
}
