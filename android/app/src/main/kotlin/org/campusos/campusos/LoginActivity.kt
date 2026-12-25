package org.campusos.campusos

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.WindowManager
import android.webkit.*
import android.widget.*
import java.net.URI

class ChaoxingLogin : LoginActivity("chaoxing")
class UnipusLogin : LoginActivity("unipus")
class MoocLogin : LoginActivity("mooc")

// Each non-exported activity runs in its own process and WebView data directory.
abstract class LoginActivity(private val profile: String) : Activity() {
    companion object { private var configured = false }
    private var loaded: String? = null
    private var collecting = false
    @Volatile private var epoch = 0
    private var browser: WebView? = null
    internal val workSubmission = WorkSubmission(profile, { if (isDestroyed || isFinishing) null else browser }) { allowed(it) != null }
    private val panel by lazy {
        WorkPanel(this, { done ->
            // No verified platform adapter is registered yet.
            workSubmission.prepare(null) { preview ->
                done(preview?.let { p ->
                    WorkPanel.Review(p.campus, p.account, p.course, p.work, p.title, p.answers) { reply ->
                        workSubmission.confirm(p) { reply(it.name) }
                    }
                })
            }
        }, workSubmission::invalidate)
    }
    private val domains by lazy { intent.getStringArrayListExtra("domains").orEmpty() }

    private fun allowed(url: String): String? = try {
        val uri = URI(url)
        uri.host?.takeIf { it in domains && it == Uri.parse(url).host &&
            uri.scheme == "https" && uri.rawUserInfo == null && uri.port in listOf(-1, 443) }
    } catch (_: Exception) { null }

    // Some legacy Chaoxing redirects still name a public HTTP landing page.
    // Never issue an HTTP request or rewrite arbitrary links or credentials.
    private fun landing(request: WebResourceRequest): String? {
        if (reading || profile != "chaoxing" || request.method != "GET") return null
        val url = request.url
        if (url.scheme != "http" || url.encodedQuery != null || url.encodedFragment != null ||
            url.encodedAuthority !in setOf("i.chaoxing.com", "i.mooc.chaoxing.com") ||
            url.encodedPath !in setOf("", "/", "/space", "/space/", "/space/index", "/space/index.shtml")) return null
        return url.buildUpon().scheme("https").build().toString().takeIf { allowed(it) != null }
    }

    private val week by lazy { profile == "chaoxing" && intent.getBooleanExtra("week", false) }
    private val reading by lazy { intent.getBooleanExtra("readPage", false) }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus) panel.cancel()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val entry = intent.getStringExtra("url") ?: return finish()
        if (android.os.Build.VERSION.SDK_INT < 28 || allowed(entry) == null) return finish()
        try {
            if (!configured) {
                WebView.setDataDirectorySuffix(profile)
                configured = true
            }
            display(entry)
        } catch (_: Exception) { finish() }
    }

    private fun display(entry: String) {
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            fitsSystemWindows = true
            setBackgroundColor(Color.WHITE)
        }
        val header = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL }
        val domain = TextView(this).apply { textSize = 14f; setTextColor(Color.DKGRAY) }
        header.addView(Button(this).apply { text = "返回"; setOnClickListener { returnPage() } })
        header.addView(domain, LinearLayout.LayoutParams(0, -2, 1f))
        if (!week) header.addView(panel.button)
        else header.addView(Button(this).apply {
            text = "读取课表"
            filterTouchesWhenObscured = true
            setOnClickListener {
                val web = browser ?: return@setOnClickListener
                if (collecting || loaded == null || web.url != Lessons.page ||
                    !web.isShown || !hasWindowFocus()) return@setOnClickListener
                val generation = epoch
                collecting = true
                isEnabled = false
                text = "读取中…"
                Thread {
                    val payload = runCatching { Lessons.read { generation == epoch } }.getOrNull()
                    runOnUiThread {
                        if (isDestroyed || isFinishing) return@runOnUiThread
                        if (generation == epoch && web.url == Lessons.page && hasWindowFocus()) {
                            setResult(RESULT_OK, Intent().putExtra("lessons", payload))
                        } else setResult(RESULT_CANCELED)
                        finish()
                    }
                }.start()
            }
        })
        column.addView(header)
        WebView.setWebContentsDebuggingEnabled(false)
        val web = WebView(this)
        browser = web
        column.addView(web, LinearLayout.LayoutParams(-1, 0, 1f))
        setContentView(column)
        val title = intent.getStringExtra("title")
        fun showHost(host: String) { domain.text = "$title\n$host" }
        showHost(allowed(entry)!!)
        web.settings.apply {
            // Use the desktop MOOC login with the installed WebView major version.
            if (!reading && profile == "mooc") {
                Regex("""Chrome/\d+""").find(userAgentString)?.value?.let { chrome ->
                    userAgentString = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 " +
                        "(KHTML, like Gecko) $chrome.0.0.0 Safari/537.36"
                }
            }
            useWideViewPort = true
            loadWithOverviewMode = true
            builtInZoomControls = true
            displayZoomControls = false
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            javaScriptCanOpenWindowsAutomatically = false
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, false)
        web.webChromeClient = object : WebChromeClient() {
            override fun onConsoleMessage(message: ConsoleMessage) = true
        }
        var upgrades = 0
        web.webViewClient = object : WebViewClient() {
            fun blocked() {
                loaded = null
                setResult(RESULT_CANCELED)
                Toast.makeText(this@LoginActivity,"暂不支持此登录跳转", Toast.LENGTH_SHORT).show()
                finish()
            }
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (!request.isForMainFrame) return request.url.scheme != "https"
                if (allowed(request.url.toString()) != null) return false
                val secure = landing(request)
                if (secure != null && upgrades++ < 3) {
                    loaded = null
                    view.loadUrl(secure)
                    return true
                }
                blocked()
                return true
            }
            override fun onPageStarted(view: WebView, url: String, icon: Bitmap?) {
                epoch++
                loaded = null
                val host = allowed(url) ?: return blocked()
                panel.cancel()
                showHost(host)
                setResult(RESULT_CANCELED)
            }
            // The MOOC home can keep loading secondary resources long after login
            // controls are visible. This early signal is for fixed hints only.
            override fun onPageCommitVisible(view: WebView, url: String) {
                if (!reading && !isFinishing && !collecting && view.url == url) loaded = allowed(url)
            }
            override fun onPageFinished(view: WebView, url: String) {
                if (!isFinishing && !collecting && allowed(url) != null && view.url == url) {
                    loaded = allowed(url)
                    if (!week) setResult(RESULT_OK)
                }
            }
            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                if (request.isForMainFrame) {
                    setResult(RESULT_CANCELED)
                    finish()
                }
            }
            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) {
                    loaded = null
                    Toast.makeText(this@LoginActivity, "页面加载失败，请稍后重试", Toast.LENGTH_SHORT).show()
                    finish()
                }
            }
        }
        web.loadUrl(entry)
    }

    @Deprecated("System back returns a hint only, never work data")
    override fun onBackPressed() {
        if (reading) finish() else returnPage()
    }

    // Login returns only a fixed state. No cookie extraction, script bridge or background scan.
    private fun returnPage() {
        if (week) {
            epoch++
            setResult(RESULT_CANCELED)
            return finish()
        }
        val web = browser
        val origin = web?.url
        if (collecting) return
        if (web == null || origin == null || !web.isShown || !hasWindowFocus() || allowed(origin) == null) {
            finish()
            return
        }
        // Leaving during a slow load or a hint timeout provides no evidence.
        if (reading) setResult(RESULT_CANCELED) else setResult(RESULT_OK, Intent().putExtra("hint", "closed"))
        if (loaded == null || allowed(origin) != loaded) return finish()
        collecting = true
        val generation = epoch
        val timeout = Runnable { if (!isDestroyed) finish() }
        web.postDelayed(timeout, 1500)
        try {
            val asset = if (reading) "work-page.js" else "session-hint.js"
            val script = assets.open(asset).bufferedReader().use { it.readText() }
            web.evaluateJavascript(script) { raw ->
                web.removeCallbacks(timeout)
                if (isDestroyed || isFinishing) return@evaluateJavascript
                if (generation == epoch && loaded != null && allowed(origin) == loaded &&
                    web.url == origin && web.isShown && hasWindowFocus() &&
                    raw != null) {
                    if (reading && raw.length <= 49152 && raw.startsWith("{")) {
                        setResult(RESULT_OK, Intent().putExtra("page", raw))
                    } else if (!reading) {
                        val hint = when (raw) {
                            "\"observed\"" -> "observed"
                            "\"signIn\"" -> "signIn"
                            else -> "closed"
                        }
                        setResult(RESULT_OK, Intent().putExtra("hint", hint))
                    }
                }
                finish()
            }
        } catch (_: Exception) {
            web.removeCallbacks(timeout)
            finish()
        }
    }

    override fun onPause() {
        epoch++
        panel.cancel()
        if (browser != null) CookieManager.getInstance().flush()
        super.onPause()
    }

    override fun onDestroy() {
        panel.cancel()
        browser?.apply {
            stopLoading()
            (parent as? LinearLayout)?.removeView(this)
            destroy()
        }
        super.onDestroy()
    }
}
