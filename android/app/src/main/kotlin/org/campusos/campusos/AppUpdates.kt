package org.campusos.campusos

import android.app.Activity
import android.content.*
import android.net.*
import android.os.*
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

// lib/presentation/about.dart subscribes to state and echoes the displayed hash for actions.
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
                    "resume" -> Unit // Snapshot for Dart.
                    "check" -> checkLatest(true)
                    "auto" -> {
                        val on = call.arguments as? Boolean ?: return@setMethodCallHandler reply.notImplemented()
                        prefs.edit().putBoolean("auto", on).remove("skip").apply()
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
                            "install" -> if (phase == "ready" && activity.hasWindowFocus())
                                install(activity, r)
                            else -> return@setMethodCallHandler reply.notImplemented()
                        }
                    }
                }
                reply.success(state())
            }
        }
    }

    fun resume(activity: Activity) {
        if (host == activity) checkLatest(false)
    }

    fun pause(activity: Activity) {
        if (host == activity && phase == "verifying") generation++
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
        if (!fetch && phase != "idle") return
        // Invalidate before I/O.
        if (fetch) prefs.edit().putLong("attempt", now).remove("body").apply()
        phase = "checking"
        message = ""
        emit()
        worker.execute {
            val result = runCatching {
                val body = if (fetch) latestRelease() else requireNotNull(prefs.getString("body", null))
                val found = parseRelease(body, current)
                if (fetch) prefs.edit().putString("body", body).apply()
                body to found
            }.getOrNull()
            val r = result?.second
            val file = File(dir, "${r?.hash}.apk")
            if (result != null) dir.listFiles()?.filter { it != file }?.forEach { it.delete() }
            val ready = r != null && file.isFile && runCatching { r.verify(app, file) }.isSuccess
            if (!ready) file.delete()
            main.post {
                checked = if (fetch) now else attempt
                release = r
                phase = when {
                    ready -> "ready"
                    r != null -> "available"
                    result == null -> "idle"
                    result.first.isEmpty() -> "empty"
                    else -> "latest"
                }
                if (result == null) message = "checkFailed"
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
        if (phase != "available" || !enabled || prefs.getString("skip", null) == r.hash) return
        val net = wifi() ?: return
        if (due(System.currentTimeMillis(), checked)) checkLatest(false) else download(r, net)
    }

    private fun cancel() {
        generation++
        release?.abort()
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
        val id = generation
        phase = "verifying"
        message = ""
        worker.execute {
            val file = File(dir, "${r.hash}.apk")
            val ok = runCatching { r.verify(app, file) }.isSuccess
            if (!ok) file.delete()
            main.post {
                phase = if (ok) "ready" else "failed"
                if (ok && id == generation && activity == host && activity.hasWindowFocus() && !activity.isFinishing) {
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
