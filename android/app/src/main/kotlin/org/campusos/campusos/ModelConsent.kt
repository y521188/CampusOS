package org.campusos.campusos

import android.app.Activity
import android.app.AlertDialog
import android.os.Build
import android.text.InputType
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
    private var prompt: AlertDialog? = null

    fun cancel() { prompt?.dismiss() }

    fun bind(messenger: BinaryMessenger) {
        MethodChannel(messenger, "org.campusos/consent").setMethodCallHandler { call, reply ->
            if (call.method != "confirmText") return@setMethodCallHandler reply.notImplemented()
            val args = call.arguments as? Map<*, *>
            val provider = args?.get("provider") as? String
            val model = args?.get("model") as? String
            val question = args?.get("question") as? String
            val account = args?.get("account") as? String
            if (prompt != null || host.isFinishing || host.isDestroyed || !host.hasWindowFocus() ||
                provider.isNullOrBlank() || model.isNullOrBlank() || question.isNullOrBlank() ||
                question.length > 8000 || model.length > 160 || provider.length > 32 ||
                (account != null && !account.matches(Regex("[0-9a-fA-F]{32}")))) {
                return@setMethodCallHandler reply.success(null)
            }

            val input = EditText(host).apply {
                hint = "本次 API 密钥"
                isSingleLine = true
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD or
                    InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or EditorInfo.IME_ACTION_DONE
                isSaveEnabled = false
                if (Build.VERSION.SDK_INT >= 26) importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
                filterTouchesWhenObscured = true
            }
            val body = LinearLayout(host).apply {
                orientation = LinearLayout.VERTICAL
                val inset = (20 * resources.displayMetrics.density).toInt()
                setPadding(inset, inset, inset, inset)
                fun line(value: String) { addView(TextView(host).apply { text = value; textSize = 16f }) }
                line("服务商  $provider")
                line("模型  $model")
                if (account != null) line("账号编号  $account")
                line("\n本次发送原文")
                line(question)
                line("\n密钥仅用于本次请求。确认后可能产生费用。")
                addView(input)
            }
            val dialog = AlertDialog.Builder(host).setTitle("核对发送内容")
                .setView(ScrollView(host).apply { addView(body) })
                .setNegativeButton("取消", null).setPositiveButton("确认发送", null).create()
            dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            var approved = false
            dialog.setOnDismissListener {
                val value = if (approved && !host.isDestroyed && !host.isFinishing) input.text.toString() else null
                input.text.clear()
                prompt = null
                reply.success(value)
            }
            prompt = dialog
            dialog.show()
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).apply {
                filterTouchesWhenObscured = true
                setOnClickListener {
                    if (!dialog.isShowing || !hasWindowFocus()) return@setOnClickListener
                    if (!input.text.matches(Regex("[!-~]{8,1024}"))) {
                        input.error = "请检查本次密钥"
                        return@setOnClickListener
                    }
                    approved = true
                    dialog.dismiss()
                }
            }
        }
    }
}
