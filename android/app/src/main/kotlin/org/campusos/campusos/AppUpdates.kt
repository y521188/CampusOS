package org.campusos.campusos

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.*
import android.os.*
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

// One owner on the main thread, one serial worker for network, files and package inspection.
internal object AppUpdates {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private lateinit var app: Context
    private val prefs by lazy { app.getSharedPreferences("updates", 0) }
    private val current by lazy { app.packageManager.getPackageInfo(app.packageName, 0).versionName.orEmpty() }
    private val network by lazy { app.getSystemService(ConnectivityManager::class.java) }
    private val dir by lazy { File(app.cacheDir, "updates") }
    private var host: Activity? = null
    private var channel: MethodChannel? = null
    private var release: UpdateRelease? = null
    private var phase = "idle"
    private var message = ""
    private var progress = 0
    private var automatic = false
    private var checked = 0L
    private val busy get() = phase in setOf("checking", "downloading", "verifying")
    @Volatile private var generation = 0
    private val enabled get() = prefs.getBoolean("auto", true)

    fun bind(activity: Activity, messenger: BinaryMessenger) {
        host = activity
        channel?.setMethodCallHandler(null)
        if (!::app.isInitialized) {
            app = activity.applicationContext
            runCatching {
                network.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                    override fun onCapabilitiesChanged(n: Network, caps: NetworkCapabilities) {
                        main.post { autoDownload() }
                    }
                })
            }
        }
        channel = MethodChannel(messenger, "org.campusos/updates").also { ch ->
            ch.setMethodCallHandler { call, reply ->
                val r = release
                when (call.method) {
                    "resume", "check" -> checkLatest(call.method == "check")
                    "auto" -> {
                        val on = call.arguments as? Boolean ?: return@setMethodCallHandler reply.notImplemented()
                        prefs.edit().putBoolean("auto", on).apply()
                        if (!on && automatic) cancel()
                        if (on) autoDownload()
                    }
                    else -> {
                        if (r == null || call.arguments != r.hash)
                            return@setMethodCallHandler reply.success(state())
                        when (call.method) {
                            "cancel" -> if (phase == "downloading") {
                                prefs.edit().putString("skip", r.hash).apply()
                                cancel()
                            }
                            "download" -> if (!busy && phase != "ready") download(r, null)
                            "install" -> if (!busy && phase == "ready" && activity.hasWindowFocus())
                                install(activity, r)
                            else -> return@setMethodCallHandler reply.notImplemented()
                        }
                    }
                }
                reply.success(state())
            }
        }
    }

    fun detach(activity: Activity) {
        if (host != activity) return
        channel?.setMethodCallHandler(null)
        channel = null
        host = null
    }

    private fun state() = mapOf("current" to current, "auto" to enabled,
        "phase" to phase, "message" to message, "percent" to progress,
        "version" to release?.version, "notes" to release?.notes,
        "id" to release?.hash, "bytes" to release?.size)

    private fun emit() { channel?.invokeMethod("state", state()) }

    private fun checkLatest(manual: Boolean) {
        if (busy) return
        val now = System.currentTimeMillis()
        val attempt = prefs.getLong("attempt", 0)
        val fetch = manual || due(now, attempt)
        if (!fetch && phase != "idle") return autoDownload()
        if (fetch) prefs.edit().putLong("attempt", now).apply()
        phase = "checking"
        message = ""
        worker.execute {
            val cached = prefs.getString("body", null)
            var success = prefs.getLong("success", 0)
            val body = if (!fetch) cached else try {
                latestRelease().also {
                    parseRelease(it, current)
                    success = now
                    prefs.edit().putString("body", it).putLong("success", now).apply()
                }
            } catch (_: Exception) { success = 0; cached }
            val r = runCatching { body?.let { parseRelease(it, current) } }.getOrNull()
            val file = File(dir, "${r?.hash}.apk")
            dir.listFiles()?.filter { it != file }?.forEach { it.delete() }
            val ready = r != null && file.isFile && runCatching { r.verify(app, file) }.isSuccess
            if (!ready) file.delete()
            main.post {
                checked = if (fetch || success == attempt) success else 0
                release = r
                phase = when {
                    ready -> "ready"
                    r != null -> "available"
                    body == null -> "idle"
                    body.isEmpty() -> "empty"
                    else -> "latest"
                }
                if (checked == 0L) message = "checkFailed"
                emit()
                autoDownload()
            }
        }
    }

    private fun wifi() = runCatching {
        network.activeNetwork?.takeIf {
            val caps = network.getNetworkCapabilities(it) ?: return@takeIf false
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        }
    }.getOrNull()

    private fun autoDownload() {
        val r = release ?: return
        if (phase != "available" || !enabled || checked == 0L || prefs.getString("skip", null) == r.hash) return
        val net = wifi() ?: return
        if (due(System.currentTimeMillis(), checked)) checkLatest(false) else download(r, net)
    }

    private fun cancel() {
        generation++
        automatic = false
        phase = "available"
        message = ""
    }

    private fun download(r: UpdateRelease, bound: Network?) {
        val id = ++generation
        automatic = bound != null
        phase = "downloading"
        message = ""
        progress = 0
        emit()
        worker.execute {
            val tmp = File(dir, "part-$id.apk")
            var last = -1
            val valid = runCatching {
                check(generation == id && (bound == null || bound == wifi()))
                dir.mkdirs()
                r.download(bound, tmp) { value ->
                    check(generation == id)
                    if (last != value) {
                        check(bound == null || bound == wifi())
                        last = value
                        main.post { if (generation == id) { progress = value; emit() } }
                    }
                }
                check(generation == id)
                r.verify(app, tmp)
            }.isSuccess
            main.post {
                // Publish atomically with the state transition.
                if (generation != id) {
                    tmp.delete()
                    return@post
                }
                val ok = valid && tmp.renameTo(File(dir, "${r.hash}.apk"))
                if (!ok) tmp.delete()
                automatic = false
                phase = when {
                    ok -> "ready"
                    bound != null && bound != wifi() -> "available"
                    else -> "failed"
                }
                emit()
                autoDownload()
            }
        }
    }

    private fun install(activity: Activity, r: UpdateRelease) {
        phase = "verifying"
        message = ""
        worker.execute {
            val file = File(dir, "${r.hash}.apk")
            val ok = runCatching { r.verify(app, file) }.isSuccess
            if (!ok) file.delete()
            main.post {
                phase = if (ok) "ready" else "failed"
                if (ok && activity == host && activity.hasWindowFocus() && !activity.isFinishing) {
                    try {
                        if (Build.VERSION.SDK_INT >= 26 && !app.packageManager.canRequestPackageInstalls()) {
                            message = "permission"
                            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:${app.packageName}")))
                        } else {
                            val uri = Uri.parse("content://${app.packageName}.updates/${file.name}")
                            activity.startActivity(Intent(Intent.ACTION_INSTALL_PACKAGE, uri)
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        }
                    } catch (_: Exception) { message = "installFailed" }
                }
                emit()
            }
        }
    }
}
