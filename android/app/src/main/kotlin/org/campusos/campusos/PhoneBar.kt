package org.campusos.campusos

import android.accessibilityservice.AccessibilityService
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/** Non-focusable, task-local controls. Never cover the whole display. */
internal class PhoneBar(private val host: AccessibilityService, private val stop: () -> Unit) {
    private val wm = host.getSystemService(WindowManager::class.java)
    private fun dp(n: Int) = (n * host.resources.displayMetrics.density).toInt()
    private val label = TextView(host).apply {
        setTextColor(Color.WHITE)
        textSize = 15f
    }
    private val go = Button(host).apply { text = "填入"; visibility = View.GONE }
    private val bar = LinearLayout(host).apply {
        gravity = Gravity.CENTER_VERTICAL
        setPadding(dp(14), dp(5), dp(5), dp(5))
        background = GradientDrawable().apply {
            setColor(Color.rgb(32, 33, 42))
            cornerRadius = dp(22).toFloat()
        }
        addView(label, LinearLayout.LayoutParams(0, -2, 1f))
        addView(go)
        addView(Button(host).apply { text = "停止"; setOnClickListener { stop() } })
    }

    fun attach() {
        val flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_SECURE
        wm.addView(bar, WindowManager.LayoutParams(
            host.resources.displayMetrics.widthPixels - dp(28), -2,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY, flags, PixelFormat.TRANSLUCENT
        ).apply { gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL; y = dp(12) })
    }

    fun show(text: String, confirm: (() -> Unit)? = null) {
        label.text = text
        go.visibility = if (confirm == null) View.GONE else View.VISIBLE
        go.filterTouchesWhenObscured = true
        go.setOnTouchListener { _, e ->
            val obscured = e.flags and MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED != 0
            if (obscured) stop()
            obscured
        }
        go.setOnClickListener {
            if (go.isShown && confirm != null) {
                go.visibility = View.GONE
                confirm()
            }
        }
    }

    fun remove() {
        go.setOnClickListener(null)
        label.text = ""
        runCatching { wm.removeViewImmediate(bar) }
    }
}
