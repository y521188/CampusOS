package org.campusos.campusos

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.text.InputType
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.ScrollView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Re-resolve each launch target, including its install identity, before using it. */
internal data class PhoneApp(val pkg: String, val name: String, val uid: Int, val updated: Long) {
    fun valid(context: Context): Boolean = resolve(context, pkg) == this

    companion object {
        private val denied = Regex(
            "browser|webview|chrome|firefox|opera|edge|bank|wallet|pay|auth|password|keychain|install|" +
            "launcher|settings|systemui|inputmethod|keyboard|permission|messaging|dialer|contacts|vpn",
            RegexOption.IGNORE_CASE
        )
        private val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)

        @Suppress("DEPRECATION")
        fun resolve(context: Context, pkg: String): PhoneApp? = runCatching {
            if (pkg == context.packageName || denied.containsMatchIn(pkg)) return null
            val pm = context.packageManager
            val info = pm.getPackageInfo(pkg, 0)
            val app = info.applicationInfo ?: return null
            if (!app.enabled || app.uid < 10000 ||
                app.flags and ApplicationInfo.FLAG_SYSTEM != 0 &&
                pkg !in setOf("com.android.deskclock","com.android.calendar","com.android.calculator2",
                    "com.google.android.deskclock","com.google.android.calendar","com.google.android.calculator")) return null
            val web = Intent(Intent.ACTION_VIEW, Uri.parse("https://example.org/"))
                .addCategory(Intent.CATEGORY_BROWSABLE).setPackage(pkg)
            if (pm.queryIntentActivities(web, 0).isNotEmpty()) return null
            if (pm.getLaunchIntentForPackage(pkg)?.component?.packageName != pkg) return null
            val name = pm.getApplicationLabel(app).toString().trim()
            if (!name.matches(Regex("[\\p{L}\\p{N} ._·()（）-]{1,40}"))) return null
            PhoneApp(pkg, name, app.uid, info.lastUpdateTime)
        }.getOrNull()

        @Suppress("DEPRECATION")
        fun list(context: Context) = context.packageManager.queryIntentActivities(launcher, 0)
            .map { it.activityInfo.packageName }.distinct().mapNotNull { resolve(context, it) }
            .sortedBy { it.name }.associate { it.pkg to it.name }
    }
}

internal interface PhoneDriver {
    val busy: Boolean
    fun stop()
    fun begin(request: ModelGrant.Request, apps: List<PhoneApp>, secret: String, result: (String) -> Unit)
}

internal class PhoneAccess(private val host: Activity, private val driver: () -> PhoneDriver?) {
    private var prompt: AlertDialog? = null
    private var loading = false
    fun pause() { prompt?.dismiss() }

    private fun ready() = !host.isFinishing && !host.isDestroyed && host.hasWindowFocus()

    fun bind(messenger: BinaryMessenger) {
        MethodChannel(messenger,"org.campusos/phone").setMethodCallHandler { call, reply ->
            if (Build.VERSION.SDK_INT < 30) return@setMethodCallHandler reply.notImplemented()
            val service = driver()
            if (call.method == "status") return@setMethodCallHandler reply.success(
                if (service == null) "off" else if (service.busy) "busy" else "ready")
            if (call.method == "stop") {
                prompt?.dismiss()
                service?.stop()
                return@setMethodCallHandler reply.success(true)
            }
            if (!ready() || prompt != null || loading || service?.busy == true)
                return@setMethodCallHandler reply.success(null)
            when (call.method) {
                "setup" -> {
                    val dialog = AlertDialog.Builder(host).setTitle("允许读取和操作界面")
                        .setMessage("开启后，系统允许 CampusOS 查看界面并操作控件。只有在你另行确认任务后，才会读取所选应用的控件，向所选模型发送筛选后的标签，执行导航和经确认的填字。可在浮条停止，或随时关闭系统服务。")
                        .setPositiveButton("同意并前往设置") { _, _ ->
                            if (!host.isFinishing) runCatching {
                                host.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                            }
                        }.setNegativeButton("取消", null).create()
                    dialog.setOnDismissListener { prompt = null }
                    prompt = dialog
                    reply.success(runCatching { dialog.show() }.onFailure { prompt = null }.isSuccess)
                }
                "apps" -> {
                    if (service == null) return@setMethodCallHandler reply.success(null)
                    loading = true
                    Thread {
                        val apps = runCatching { PhoneApp.list(host) }.getOrNull()
                        host.runOnUiThread {
                            loading = false
                            reply.success(if (ready() && driver() === service) apps else null)
                        }
                    }.start()
                }
                "start" -> {
                    val args = call.arguments as? Map<*, *>
                    val request = args?.let { ModelGrant.Request.parse(it) }
                    val ids = args?.get("apps") as? List<*>
                    val apps = ids?.takeIf { it.size in 1..5 }?.filterIsInstance<String>()
                        ?.distinct()?.mapNotNull { PhoneApp.resolve(host, it) }
                    if (service == null || request == null || request.question.length > 300 ||
                        apps == null || apps.size != ids.size) return@setMethodCallHandler reply.success(null)
                    confirm(request, apps, service, reply)
                }
                else -> reply.notImplemented()
            }
        }
    }

    private fun confirm(request: ModelGrant.Request, apps: List<PhoneApp>, service: PhoneDriver, reply: MethodChannel.Result) {
        val input = EditText(host).apply {
            hint = "仅本次任务使用的 API 密钥"
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or EditorInfo.IME_ACTION_DONE
            isSaveEnabled = false
            isLongClickable = false
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            importantForContentCapture = View.IMPORTANT_FOR_CONTENT_CAPTURE_NO
            filterTouchesWhenObscured = true
        }
        val names = apps.joinToString("\n") { "${it.name} · ${it.pkg}" }
        val details = "${request.provider} · ${request.model} ${request.account.orEmpty()}\n\n" +
            "本次应用\n$names\n\n任务原文\n${request.question}\n\n" +
            "允许向此模型多次发送任务、应用名和包名、筛选后的控件标签及导航记录。会消耗模型额度。最多 12 步或 3 分钟。可在浮条停止。填入文字另行确认。"
        val dialog = AlertDialog.Builder(host).setTitle("授权本次手机任务")
            .setMessage(details).setView(ScrollView(host).apply { addView(input) })
            .setNegativeButton("取消", null).setPositiveButton("授权并开始", null).create()
        dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        prompt = dialog
        var accepted = false
        dialog.setOnDismissListener {
            input.text.clear()
            prompt = null
            if (!accepted) reply.success("cancel")
        }
        if (runCatching { dialog.show() }.isFailure) {
            prompt = null
            return reply.success("cancel")
        }
        val decor = dialog.window?.decorView
        decor?.filterTouchesWhenObscured = true
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).apply {
            filterTouchesWhenObscured = true
            setOnTouchListener { _, e ->
                val bad = e.flags and MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED != 0
                if (bad) dialog.dismiss()
                bad
            }
            setOnClickListener {
                if (accepted || prompt !== dialog || !dialog.isShowing || !hasWindowFocus() ||
                    driver() !== service || service.busy || host.isFinishing || host.isDestroyed ||
                    apps.any { !it.valid(host) }) {
                    dialog.dismiss()
                    return@setOnClickListener
                }
                val key = input.text.toString()
                if (!key.matches(Regex("[!-~]{8,1024}")) || details.contains(key)) {
                    input.error = "请检查本次密钥"
                    return@setOnClickListener
                }
                accepted = true
                input.text.clear()
                dialog.dismiss()
                service.begin(request, apps, key) { reply.success(it) }
            }
        }
    }
}
