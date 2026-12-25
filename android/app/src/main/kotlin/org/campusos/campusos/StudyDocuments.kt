package org.campusos.campusos

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.system.Os
import android.system.OsConstants
import android.system.StructPollfd
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.Future
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.roundToInt

/** One local picker selection per preview. No persistent URI grant or file path from Flutter. */
internal class StudyDocuments(private val host: Activity) {
    private class Job(val id: Int, val reply: MethodChannel.Result) {
        val request = next.incrementAndGet()
        val signal = CancellationSignal()
        var work: Future<*>? = null
    }
    private data class Page(val kind: String, val text: String, val count: Int, val ocr: Boolean = false)
    private class Book(val id: Int, val pdf: ByteArray?, val kind: String, val parts: List<String>)
    private val main = Handler(Looper.getMainLooper())
    private var active: Job? = null
    private var book: Book? = null

    private companion object {
        // Disjoint from photo and login activity codes. No queued backlog of provider reads.
        val next = AtomicInteger(0x32000000 + (SystemClock.elapsedRealtime() % 0x00ffffff).toInt())
        val pool = ThreadPoolExecutor(0, 2, 20L, TimeUnit.SECONDS, SynchronousQueue())
        val formats = arrayOf(
            "application/pdf", "text/plain", "text/markdown",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        )
    }

    fun bind(messenger: BinaryMessenger) {
        MethodChannel(messenger, "org.campusos/documents").setMethodCallHandler { call, reply ->
            val args = call.arguments as? Map<*, *>
            val id = args?.get("id") as? Int
            if (id == null || id <= 0) return@setMethodCallHandler reply.error("invalid", null, null)
            if (call.method == "close") {
                active?.takeIf { it.id == id }?.let { finish(it) }
                if (book?.id == id) book = null
                return@setMethodCallHandler reply.success(null)
            }
            if (active != null || host.isFinishing || host.isDestroyed) {
                return@setMethodCallHandler reply.error("busy", null, null)
            }
            val job = Job(id, reply)
            when (call.method) {
                "open" -> {
                    active = job
                    book = null
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            type = "*/*"
                            addCategory(Intent.CATEGORY_OPENABLE)
                            putExtra(Intent.EXTRA_MIME_TYPES, formats)
                            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, false)
                        }
                        host.startActivityForResult(intent, job.request)
                    } catch (_: Exception) {
                        finish(job, error = "unavailable")
                    }
                }
                "page" -> {
                    val index = args["index"] as? Int
                    val current = book
                    if (current?.id != id || index == null || index < 0) {
                        return@setMethodCallHandler reply.error("invalid", null, null)
                    }
                    active = job
                    process(job, index) { current }
                }
                else -> reply.notImplemented()
            }
        }
    }

    fun result(code: Int, status: Int, data: Intent?): Boolean {
        if ((code ushr 24) != 0x32) return false
        val job = active ?: return true
        if (job.request != code || job.work != null) return true
        val uri = data?.data
        if (status != Activity.RESULT_OK) finish(job)
        else if (uri == null || uri.scheme != "content" || uri.authority.isNullOrBlank() ||
            uri.authority == host.packageName + ".questions") finish(job, error = "invalid")
        else process(job, 0) { load(job, uri) }
        return true
    }

    private fun process(job: Job, index: Int, source: () -> Book) {
        main.postAtTime({ finish(job, error = "timeout") }, job, SystemClock.uptimeMillis() + 45000)
        try {
            job.work = pool.submit {
                try {
                    val selected = source()
                    job.signal.throwIfCanceled()
                    val page = selected.pdf?.let { pdf(it, index) }
                        ?: Page(selected.kind, selected.parts[index], selected.parts.size)
                    main.post {
                        if (active !== job) return@post
                        book = selected
                        finish(job, mapOf("kind" to page.kind, "count" to page.count,
                            "text" to page.text, "ocr" to page.ocr))
                    }
                } catch (_: StudyDocumentText.TooLarge) {
                    main.post { finish(job, error = "large") }
                } catch (_: StudyDocumentText.Legacy) {
                    main.post { finish(job, error = "legacy") }
                } catch (_: OutOfMemoryError) {
                    main.post { finish(job, error = "large") }
                } catch (_: Exception) {
                    main.post { finish(job, error = "invalid") }
                }
            }
        } catch (_: RejectedExecutionException) {
            finish(job, error = "busy")
        }
    }

    private fun finish(job: Job, value: Any? = null, error: String? = null) {
        if (active !== job) return
        active = null
        main.removeCallbacksAndMessages(job)
        if (value == null && job.work?.cancel(true) == true) {
            Thread { job.signal.cancel() }.start()
        }
        if (error == null) job.reply.success(value) else job.reply.error(error, null, null)
    }

    fun close() {
        active?.let { finish(it) }
        book = null
    }

    private fun load(job: Job, uri: Uri): Book {
        val asset = requireNotNull(host.contentResolver.openAssetFileDescriptor(uri, "r", job.signal))
        val bytes = asset.use {
            if (it.declaredLength > StudyDocumentText.maxFile) throw StudyDocumentText.TooLarge()
            it.createInputStream().use { stream ->
                job.signal.setOnCancelListener { runCatching { stream.close() } }
                try {
                    job.signal.throwIfCanceled()
                    val poll = arrayOf(StructPollfd().apply {
                        fd = asset.fileDescriptor
                        events = OsConstants.POLLIN.toShort()
                    })
                    StudyDocumentText.read(stream) { Os.poll(poll, 250) > 0 }
                } finally {
                    job.signal.setOnCancelListener(null)
                }
            }
        }
        job.signal.throwIfCanceled()
        if (bytes.size >= 5 && String(bytes, 0, 5, Charsets.US_ASCII) == "%PDF-") {
            return Book(job.id, bytes, "PDF", emptyList())
        }
        val (kind, parts) = StudyDocumentText.parse(bytes)
        return Book(job.id, null, kind, parts)
    }

    private fun pdf(bytes: ByteArray, index: Int): Page {
        // PdfRenderer needs a seekable descriptor. Unlink before writing any private contents.
        val path = File.createTempFile("study-", ".pdf", host.cacheDir)
        val fd = try {
            RandomAccessFile(path, "rw").use {
                check(path.delete())
                it.write(bytes)
                it.seek(0)
                ParcelFileDescriptor.dup(it.fd)
            }
        } finally { path.delete() }
        fd.use {
            PdfRenderer(fd).use { renderer ->
                renderer.openPage(index).use { page ->
                    if (Build.VERSION.SDK_INT >= 35) {
                        val text = buildString {
                            for (part in page.textContents) {
                                if (length >= 30000) break
                                if (isNotEmpty()) append('\n')
                                append(part.text.take(30000 - length))
                            }
                        }.trim()
                        if (text.isNotEmpty()) return Page("PDF", text.take(30000), renderer.pageCount)
                    }
                    require(page.width in 1..100000 && page.height in 1..100000)
                    val scale = 1900.0 / maxOf(page.width, page.height)
                    val bitmap = Bitmap.createBitmap((page.width * scale).roundToInt().coerceAtLeast(1),
                        (page.height * scale).roundToInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
                    var submitted = false
                    try {
                        bitmap.eraseColor(Color.WHITE)
                        page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        val client = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
                        try {
                            val task = client.process(InputImage.fromBitmap(bitmap, 0))
                            task.addOnCompleteListener { bitmap.recycle() }
                            submitted = true
                            val text = Tasks.await(task, 25, TimeUnit.SECONDS).text.trim()
                            return Page("PDF", text.take(30000), renderer.pageCount, true)
                        } finally { client.close() }
                    } finally { if (!submitted) bitmap.recycle() }
                }
            }
        }
    }
}
