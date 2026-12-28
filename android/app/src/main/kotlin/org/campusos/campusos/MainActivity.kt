package org.campusos.campusos

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val archive by lazy { ChatArchive(this) }
    private val documents = StudyDocuments(this)
    private var pending: MethodChannel.Result? = null
    private val directory = ModelDirectory(this)
    private val consent = ModelConsent(this)
    private val dictation = Dictation(this)
    private val phone = PhoneAccess(this) { PhoneService.current }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        consent.cancel()
        phone.pause()
        PhoneService.current?.stop()
        directory.close()
        archive.close()
        documents.close()
        AppUpdates.detach(this)
        research?.close()
        research = null
        mcp?.close()
        mcp = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        mcp?.resume()
        AppUpdates.resume(this)
    }

    override fun onPause() {
        mcp?.pause()
        phone.pause()
        AppUpdates.pause(this)
        research?.pause()
        dictation.pause()
        directory.pause()
        consent.cancel()
        super.onPause()
    }

    private var research: PublicResearch? = null
    private var mcp: McpHost? = null
    private val loginCode = 4192
    private var reading = false
    private var cxMode = false

    private fun study(args: Map<*,*>?, reply: MethodChannel.Result) {
        val mode = args?.get("mode") as? String
        val ticket = args?.get("ticket") as? String
        val plan = args?.get("plan") as? String
        val reviewingDraft = mode == "draft"
        if (pending != null || Build.VERSION.SDK_INT < 28 || isFinishing || isDestroyed ||
            !hasWindowFocus() || mode !in listOf("courses","tasks","sheet","draft") ||
            args?.keys != (if(reviewingDraft) setOf("mode","ticket","plan") else setOf("mode")) ||
            reviewingDraft && (ticket?.matches(Regex("[a-f0-9-]{36}")) != true ||
                plan == null || plan.length !in 9..4096)) return reply.success(null)
        val request = Intent(this,ChaoxingLogin::class.java)
            .putExtra("cx",mode).putExtra("cxTask",ticket).putExtra("cxPlan",plan)
            .putExtra("title","学习通")
            .putStringArrayListExtra("domains",arrayListOf("passport2.chaoxing.com","i.chaoxing.com",
                "i.mooc.chaoxing.com","mooc1.chaoxing.com","mooc1-1.chaoxing.com","mooc2-ans.chaoxing.com"))
        pending = reply
        cxMode = true
        try {
            startActivityForResult(request,loginCode)
        } catch (_: Exception) {
            pending = null
            cxMode = false
            reply.success(null)
        }
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        directory.bind(engine.dartExecutor.binaryMessenger)
        archive.bind(engine.dartExecutor.binaryMessenger)
        documents.bind(engine.dartExecutor.binaryMessenger)
        AppUpdates.bind(this, engine.dartExecutor.binaryMessenger)
        phone.bind(engine.dartExecutor.binaryMessenger)
        dictation.bind(engine.dartExecutor.binaryMessenger)
        consent.bind(engine.dartExecutor.binaryMessenger, ModelTransport)
        research = PublicResearch(this).also { it.bind(engine.dartExecutor.binaryMessenger) }
        mcp?.close()
        mcp = McpHost(this, engine.dartExecutor.binaryMessenger)
        MethodChannel(engine.dartExecutor.binaryMessenger, "org.campusos/portal")
            .setMethodCallHandler { call, result ->
                if (call.method == "theme") {
                    val prefs = getSharedPreferences("appearance", MODE_PRIVATE)
                    val choice = call.argument<String>("choice")
                    // Style is independent of the existing system/light/dark preference.
                    if (choice == "style" || choice == "simple" || choice == "glass") {
                        if (choice != "style") {
                            prefs.edit().putString("style", choice).apply()
                        }
                        return@setMethodCallHandler result.success(prefs.getString("style", "simple"))
                    }
                    if (choice in listOf("light", "dark", "system")) {
                        prefs.edit().putString("theme", choice).apply()
                    }
                    return@setMethodCallHandler result.success(prefs.getString("theme", "system"))
                }
                if (call.method == "cx") return@setMethodCallHandler study(call.arguments as? Map<*,*>,result)
                if (call.method !in setOf("open", "readPage")) return@setMethodCallHandler result.notImplemented()
                val target = when (call.argument<String>("campus")) {
                    "chaoxing" -> ChaoxingLogin::class.java
                    "unipus" -> UnipusLogin::class.java
                    "mooc" -> MoocLogin::class.java
                    else -> null
                }
                if (target == null || pending != null || Build.VERSION.SDK_INT < 28)
                    return@setMethodCallHandler result.success("unavailable")
                reading = call.method == "readPage"
                val intent = Intent(this, target)
                    .putExtra("readPage", reading)
                    .putExtra("url", call.argument<String>("url"))
                    .putExtra("title", call.argument<String>("title"))
                    .putStringArrayListExtra("domains", call.argument<ArrayList<String>>("domains"))
                pending = result
                try {
                    startActivityForResult(intent, loginCode)
                } catch (_: Exception) {
                    pending = null
                    result.success("unavailable")
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (documents.result(requestCode, resultCode, data)) return
        if (requestCode == loginCode) {
            val reply = pending
            pending = null
            if (cxMode) {
                cxMode = false
                reply?.success(if(resultCode==RESULT_OK) data?.getStringExtra("cxData") else null)
            } else if (reading) {
                reply?.success(if (resultCode == RESULT_OK) data?.getStringExtra("page") else null)
            } else {
                val hint = data?.getStringExtra("hint")
                reply?.success(when {
                    resultCode != RESULT_OK -> "unavailable"
                    hint == "signIn" || hint == "observed" -> hint
                    else -> "closed"
                })
            }
        }
    }
}
