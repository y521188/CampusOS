package org.campusos.campusos

import android.app.Activity
import android.graphics.Color
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast

/** Native-only overlay in the activity window so a dialog cannot change WebView focus. */
internal class WorkPanel(
    private val host: Activity,
    private val prepare: (((Review?) -> Unit) -> Unit),
    private val invalidate: () -> Unit
) {
    class Review(
        val platform: String, val account: String, val course: String, val work: String,
        val title: String, val answers: List<Pair<String, String>>,
        val confirm: ((String) -> Unit) -> Unit
    )

    private var sheet: ScrollView? = null
    private var generation = 0L
    private var busy = false

    val button = Button(host).apply {
        text = "核对提交"
        filterTouchesWhenObscured = true
        setOnClickListener { checkPage() }
    }

    private fun notice(message: String) {
        if (!host.isFinishing && !host.isDestroyed) Toast.makeText(host, message, Toast.LENGTH_LONG).show()
    }

    fun cancel() {
        generation++
        invalidate()
        close()
    }

    private fun close() {
        sheet?.let { (it.parent as? ViewGroup)?.removeView(it) }
        sheet = null
        busy = false
    }

    private fun checkPage() {
        if (busy || !host.hasWindowFocus() || host.isFinishing) return
        busy = true
        val request = ++generation
        prepare { review ->
            if (generation != request || host.isFinishing || host.isDestroyed) return@prepare
            if (review == null || !host.hasWindowFocus()) {
                cancel()
                notice("无法独立核实当前账号和作业，未提交。请在原平台手动处理。")
                return@prepare
            }
            show(review, request)
        }
    }

    private fun show(review: Review, request: Long) {
        val content = LinearLayout(host).apply {
            orientation = LinearLayout.VERTICAL
            val pad = (18 * resources.displayMetrics.density).toInt()
            setPadding(pad, pad, pad, pad)
        }
        fun line(value: String) {
            content.addView(TextView(host).apply {
                text = value
                textSize = 16f
                setTextColor(Color.BLACK)
                isSaveEnabled = false
            })
        }
        fun action(label: String, run: () -> Unit) {
            content.addView(Button(host).apply {
                text = label
                filterTouchesWhenObscured = true
                setOnClickListener { if (request == generation && hasWindowFocus()) run() }
            })
        }
        action("取消核对") { cancel() }
        line("平台  ${review.platform}\n账号  ${review.account}\n课程  ${review.course}")
        line("作业  ${review.title}\n编号  ${review.work}")
        for ((number, answer) in review.answers) {
            line("\n题号  $number")
            line(answer)
        }
        action("确认提交本次作业") {
            generation++
            close()
            review.confirm { status ->
                notice(when (status) {
                    "REQUESTED" -> "已请求提交，请到原平台核对结果。"
                    "BLOCKED" -> "核验未通过，未提交。请在原平台处理。"
                    else -> "结果未知，请在原平台核对，勿重复提交。"
                })
            }
        }
        val overlay = ScrollView(host).apply {
            fitsSystemWindows = true
            setBackgroundColor(Color.WHITE)
            isClickable = true
            isSaveEnabled = false
            addView(content)
        }
        sheet = overlay
        host.addContentView(overlay, ViewGroup.LayoutParams(-1, -1))
        button.postDelayed({ if (generation == request) cancel() }, 60000)
    }
}
