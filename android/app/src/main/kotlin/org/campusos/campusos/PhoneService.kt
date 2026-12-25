package org.campusos.campusos

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.widget.Toast

class PhoneService : AccessibilityService() {
    companion object {
        internal var current: PhoneDriver? = null
            private set
    }

    private val main = Handler(Looper.getMainLooper())
    private val screen = PhoneScreen(this)
    private var active: Run? = null
    private val driver = object : PhoneDriver {
        override val busy get() = active != null
        override fun stop() { active?.end("stopped") }
        override fun begin(request: ModelGrant.Request, apps: List<PhoneApp>, secret: String, result: (String) -> Unit) {
            if (busy || current !== this || !screen.unlocked() || apps.any { !it.valid(this@PhoneService) })
                return result("cancel")
            val task = runCatching {
                PhoneTask(request, apps.associate { it.pkg to it.name }, SystemClock::elapsedRealtime)
            }.getOrNull() ?: return result("cancel")
            val run = Run(task, apps.associateBy { it.pkg }, PhoneModel(task, secret), result)
            active = run
            run.guard { run.start() }
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        current?.stop()
        current = driver
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val run = active ?: return
        if (event == null) return
        run.guard { run.changed(event) }
    }

    override fun onInterrupt() = driver.stop()
    override fun onUnbind(intent: Intent?): Boolean {
        disconnect()
        return super.onUnbind(intent)
    }
    override fun onDestroy() {
        disconnect()
        super.onDestroy()
    }
    private fun disconnect() {
        driver.stop()
        if (current === driver) current = null
    }

    private inner class Run(
        val task: PhoneTask, val apps: Map<String, PhoneApp>, val model: PhoneModel, val result: (String) -> Unit
    ) {
        val bar = PhoneBar(this@PhoneService) { end("stopped") }
        var target: PhoneApp? = null
        var launching = false
        var revision = 0
        var scroll = 0
        var generation = 0

        fun guard(block: () -> Unit) {
            if (active !== this) return
            try {
                if (!task.live || !screen.unlocked() || current !== driver) end("stopped") else block()
            } catch (_: Exception) { end("manual") }
        }

        fun later(ms: Long, block: () -> Unit) {
            main.postDelayed({ guard(block) }, this, ms)
        }

        fun start() {
            bar.attach()
            bar.show("准备本次任务")
            later(800) {
                monitor()
                if (active === this) ask(null)
            }
        }

        fun changed(event: AccessibilityEvent) {
            if (event.eventType == AccessibilityEvent.TYPE_VIEW_SCROLLED &&
                event.packageName?.toString() == target?.pkg) scroll++
            if (event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED &&
                event.packageName?.toString() != packageName) {
                revision++
                if (!launching && target != null && event.packageName?.toString() != target?.pkg)
                    end("manual")
            }
        }

        fun monitor() {
            if (!launching && screen.foreground() != (target?.pkg ?: packageName)) return end("manual")
            later(450) { monitor() }
        }

        fun matches(frame: PhoneFrame?): Boolean {
            val app = target ?: return frame == null && screen.foreground() == packageName
            return frame != null && app.valid(this@PhoneService) && screen.read(app.pkg) == frame
        }

        fun ask(frame: PhoneFrame?, remaining: Int = 4) {
            // Navigation may still be animating. Before requesting a decision
            // only, wait for two equal observations of the same window.
            if (frame != null) {
                val app = target ?: return end("manual")
                if (!app.valid(this@PhoneService) || app.pkg != frame.app) return end("manual")
                val latest = screen.read(app.pkg) ?: return end("manual")
                if (latest != frame) {
                    if (remaining == 0 || latest.window != frame.window) return end("manual")
                    later(350) { ask(latest, remaining - 1) }
                    return
                }
            } else if (!matches(null)) return end("manual")
            val turn = task.offer(frame?.app, frame?.targets?.map { it.caption }.orEmpty()) ?: return end("manual")
            val before = revision
            val position = scroll
            val ticket = ++generation
            bar.show("${target?.name ?: "操作手机"} · ${task.count+1}/12\n正在选择下一步")
            model.ask(turn) { answer ->
                guard {
                    if (ticket != generation || !matches(frame) || before != revision || position != scroll)
                        return@guard end("manual")
                    val choice = answer?.let { task.take(turn, it) } ?: return@guard end("model")
                    when (choice) {
                        PhoneTask.Choice.Manual -> end("manual")
                        PhoneTask.Choice.Done -> end("done")
                        is PhoneTask.Choice.Open -> launch(apps.getValue(choice.pkg))
                        PhoneTask.Choice.Back -> {
                            val page = requireNotNull(frame)
                            act(page, "返回") { performGlobalAction(GLOBAL_ACTION_BACK) }
                        }
                        is PhoneTask.Choice.Control -> {
                            val page = requireNotNull(frame)
                            fun perform() {
                                act(page, page.targets[choice.index].caption) {
                                    screen.perform(page, choice.index, choice.text)
                                }
                            }
                            if (choice.text == null) perform() else {
                                bar.show("${target?.name} · 填入以下文字？\n${choice.text}") {
                                    guard {
                                        if (ticket == generation && before == revision && position == scroll &&
                                            matches(page) && task.confirmText(choice)) perform()
                                        else end("manual")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        fun launch(app: PhoneApp) {
            if (!app.valid(this@PhoneService)) return end("manual")
            val intent = packageManager.getLaunchIntentForPackage(app.pkg) ?: return end("manual")
            if (intent.component?.packageName != app.pkg) return end("manual")
            bar.show("第 ${task.count} 步 · 打开${app.name}")
            target = app
            launching = true
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            fun waitForApp(tries: Int) {
                if (screen.foreground() == app.pkg) {
                    launching = false
                    later(1100) {
                        val page = screen.read(app.pkg) ?: return@later end("manual")
                        ask(page)
                    }
                } else if (tries > 0) later(250) { waitForApp(tries - 1) }
                else end("manual")
            }
            later(300) { waitForApp(15) }
        }

        fun act(frame: PhoneFrame, title: String, execute: () -> Boolean) {
            generation++
            bar.show("第 ${task.count} 步 · $title")
            val oldScroll = scroll
            val oldWindow = revision
            if (!matches(frame) || !execute()) return end("manual")
            later(900) {
                val next = screen.read(frame.app) ?: return@later end("manual")
                if (next == frame && oldScroll == scroll && oldWindow == revision) return@later end("manual")
                ask(next)
            }
        }

        fun end(reason: String) {
            if (active !== this) return
            active = null
            main.removeCallbacksAndMessages(this)
            task.stop()
            model.close()
            bar.remove()
            val text = when (reason) {
                "done" -> "任务结束，请核对结果"
                "manual" -> "任务已停止，请接管"
                "model" -> "模型未返回可用动作，已停止"
                else -> "任务已停止"
            }
            Toast.makeText(this@PhoneService, text, Toast.LENGTH_SHORT).show()
            result(reason)
        }
    }
}
