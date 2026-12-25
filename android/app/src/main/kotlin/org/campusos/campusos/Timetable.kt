package org.campusos.campusos

import android.app.Activity
import android.content.Intent
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

internal class Timetable(private val host: Activity) {
    private val pool = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var code = 0
    private val file by lazy { AtomicFile(File(host.noBackupFilesDir, "week.json")) }

    fun close() {
        pending = null
        pool.shutdownNow()
    }

    fun bind(messenger: BinaryMessenger) {
        MethodChannel(messenger, "org.campusos/week").setMethodCallHandler { call, reply ->
            if (pending != null || pool.isShutdown) return@setMethodCallHandler reply.error("busy", null, null)
            pending = reply
            try {
                when (call.method) {
                    "load" -> background {
                        try { file.readFully().decodeToString() }
                        catch (e: java.io.FileNotFoundException) {
                            if (file.baseFile.exists()) throw e
                            null
                        }
                    }
                    "save" -> background {
                        val bytes = (call.arguments as String).encodeToByteArray()
                        require(bytes.size <= 1500000)
                        val out = file.startWrite()
                        try {
                            out.write(bytes)
                            file.finishWrite(out)
                        } catch (e: Exception) {
                            file.failWrite(out)
                            throw e
                        }
                        check(file.readFully().contentEquals(bytes))
                        true
                    }
                    "excel" -> {
                        code = 4210
                        host.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            type = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                            addCategory(Intent.CATEGORY_OPENABLE)
                            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                        }, code)
                    }
                    "chaoxing" -> {
                        code = 4211
                        host.startActivityForResult(Intent(host, ChaoxingLogin::class.java)
                            .putExtra("week", true).putExtra("title", "核对学习通账号后读取")
                            .putExtra("url", Lessons.page)
                            .putStringArrayListExtra("domains", arrayListOf("kb.chaoxing.com")), code)
                    }
                    else -> finish(null, true)
                }
            } catch (_: Exception) { finish(null, true) }
        }
    }

    fun result(request: Int, status: Int, data: Intent?) {
        if (code == 0 || code != request || pending == null) return
        code = 0
        when {
            status != Activity.RESULT_OK -> finish(null)
            request == 4211 -> {
                val payload = data?.getStringExtra("lessons")
                finish(payload, payload == null)
            }
            else -> background {
                val uri = requireNotNull(data?.data)
                require(uri.scheme == "content")
                val input = requireNotNull(host.contentResolver.openInputStream(uri))
                WeekSheet.parse(input.use { StudyDocumentText.read(it) })
            }
        }
    }

    private fun background(action: () -> Any?) {
        pool.execute {
            val value = runCatching(action)
            host.runOnUiThread { finish(value.getOrNull(), value.isFailure) }
        }
    }

    private fun finish(value: Any?, error: Boolean = false) {
        val reply = pending ?: return
        pending = null
        code = 0
        if (error) reply.error("failed", null, null) else reply.success(value)
    }
}
