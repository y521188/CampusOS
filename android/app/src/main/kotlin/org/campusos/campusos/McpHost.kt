package org.campusos.campusos

import android.app.Activity
import android.app.AlertDialog
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

internal class McpHost(private val host: Activity, messenger: BinaryMessenger) {
    private val gate = McpGate(SystemClock::elapsedRealtime)
    private val main = Handler(Looper.getMainLooper())
    private val pool = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "org.campusos/mcp")
    private class Task(val job: McpGate.Job, val reply: MethodChannel.Result) {
        var dialog: AlertDialog? = null
        var alarm: Runnable? = null
    }
    private var active: Task? = null
    private var resumed = false
    private fun ready() = resumed && !host.isFinishing && !host.isDestroyed

    init {
        channel.setMethodCallHandler { call, reply ->
            val args = call.arguments as? Map<*,*>
                ?: return@setMethodCallHandler reply.error("invalid",null,null)
            val task = active
            when (call.method) {
                "cancel" -> {
                    val id = args["id"]
                    if (id !is Int || id <= 0 || args.size != 1)
                        return@setMethodCallHandler reply.error("invalid",null,null)
                    if (task != null && task.job.id == id) finish(task)
                    return@setMethodCallHandler reply.success(null)
                }
                "close" -> {
                    val key = args["connection"] as? String
                    if (key == null || args.size != 1)
                        return@setMethodCallHandler reply.error("invalid",null,null)
                    gate.forget(key)
                    if (task != null && task.job.owner.handle == key) finish(task)
                    return@setMethodCallHandler reply.success(null)
                }
                "list", "call" -> Unit
                else -> return@setMethodCallHandler reply.notImplemented()
            }
            if (task != null || !ready() || !host.hasWindowFocus())
                return@setMethodCallHandler reply.error("busy",null,null)
            val job = try { gate.prepare(call.method, args) }
            catch (e: Exception) {
                val reason = if (e.message == "expired") "expired" else "invalid"
                return@setMethodCallHandler reply.error(reason,null,null)
            }
            val next = Task(job, reply)
            active = next
            try { prompt(next) } catch (_: RuntimeException) { finish(next,error="unavailable") }
        }
    }

    private fun timer(task: Task) {
        task.alarm?.let { main.removeCallbacks(it) }
        val alarm = Runnable { finish(task,error="timeout") }
        task.alarm = alarm
        main.postDelayed(alarm, (task.job.until-SystemClock.elapsedRealtime()).coerceAtLeast(0L))
    }

    private fun prompt(task: Task) {
        val job = task.job
        val dialog = AlertDialog.Builder(host)
            .setTitle(if (job.name == null) "确认连接 MCP 服务" else "确认调用外部工具")
            .setMessage(job.preview)
            .setNegativeButton("取消",null).setPositiveButton("允许这一次",null).create()
        task.dialog = dialog
        timer(task)
        dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        dialog.setOnDismissListener { if (task.dialog === dialog) finish(task) }
        dialog.show()
        dialog.window?.decorView?.filterTouchesWhenObscured = true
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).apply {
            filterTouchesWhenObscured = true
            setOnTouchListener { _, event ->
                val blocked = Build.VERSION.SDK_INT >= 29 &&
                    event.flags and MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED != 0
                if (blocked) finish(task)
                blocked
            }
            setOnClickListener {
                if (active !== task || task.dialog !== dialog) return@setOnClickListener
                if (!ready() || !dialog.isShowing || !hasWindowFocus()) return@setOnClickListener finish(task)
                if (!gate.live(job)) return@setOnClickListener finish(task,error="expired")
                task.dialog = null
                dialog.dismiss()
                // Wait for window focus to return from this dialog. No request has started.
                val limit = SystemClock.elapsedRealtime()+1000
                main.post { start(task,limit) }
            }
        }
    }

    private fun start(task: Task, limit: Long) {
        if (active !== task) return
        val job = task.job
        if (!ready()) return finish(task)
        if (!gate.live(job) || SystemClock.elapsedRealtime() >= limit) return finish(task,error="expired")
        if (!host.hasWindowFocus()) {
            main.postDelayed({ start(task,limit) },32)
            return
        }
        try {
            gate.approve(job)
            timer(task)
            pool.execute {
                val data = try { gate.execute(job) } catch (_: Exception) { null }
                main.post {
                    if (active !== task) return@post
                    when {
                        !ready() || !host.hasWindowFocus() -> finish(task)
                        !gate.live(job) -> finish(task,error="timeout")
                        data == null -> finish(task,error="unavailable")
                        else -> finish(task,data)
                    }
                }
            }
        } catch (_: RuntimeException) { finish(task,error="unavailable") }
    }

    private fun finish(task: Task, data: Any? = null, error: String? = null) {
        if (active !== task) return
        active = null
        val accepted = gate.finish(task.job,data != null)
        task.alarm?.let { main.removeCallbacks(it) }
        task.dialog?.dismiss()
        task.dialog = null
        if (accepted && task.job.name == null) {
            val key = task.job.owner.handle
            main.postDelayed({ gate.forget(key) },300000)
        }
        when {
            error != null -> task.reply.error(error,null,null)
            data != null && !accepted -> task.reply.error("expired",null,null)
            else -> task.reply.success(data)
        }
    }

    fun resume() { resumed = true }

    fun pause() {
        resumed = false
        gate.forget()
        active?.let { finish(it) }
        main.removeCallbacksAndMessages(null)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        pause()
        pool.shutdownNow()
    }
}
