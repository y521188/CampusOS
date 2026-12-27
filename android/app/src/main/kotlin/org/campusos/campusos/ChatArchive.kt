package org.campusos.campusos

import android.app.Activity
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/** Standalone bridge. The later chat integration supplies only completed pairs and explicit notes. */
internal class ChatArchive(host: Activity) {
    private val app = host.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var session: ChatArchiveSession? = null

    fun bind(messenger: BinaryMessenger) {
        close()
        val current = ChatArchiveSession(worker) { main.post(it) }
        session = current
        val active = MethodChannel(messenger, "org.campusos/chat-archive")
        channel = active
        active.setMethodCallHandler { call, result ->
            if (call.method !in setOf("load", "save", "loadPrompts", "savePrompts", "loadTasks", "saveTasks")) {
                return@setMethodCallHandler result.notImplemented()
            }
            try {
                current.submit({ access(call.method, call.arguments as Map<*, *>, current) }) { response ->
                    if (response != null) result.success(response)
                    else result.error("archive_unavailable", null, null)
                }
            } catch (_: RejectedExecutionException) {
                result.error("archive_busy", null, null)
            }
        }
    }

    fun close() {
        channel?.setMethodCallHandler(null)
        channel = null
        val old = session
        session = null
        old?.close()
    }

    private fun access(method: String, args: Map<*, *>, current: ChatArchiveSession): Map<String, Any> {
        val provider = args["provider"] as String
        val model = args["model"] as String
        val account = args["account"] as String?
        // Reuse the provider, account and model checks without creating a grant.
        require(ModelGrant.Request.parse(mapOf(
            "provider" to provider, "account" to account, "model" to model, "question" to "archive"
        )) != null)
        // Different methods, files, keys and revisions. Old app versions
        // cannot lose templates by writing their v1 chat snapshots.
        val prompts = method == "loadPrompts" || method == "savePrompts"
        val tasks = method == "loadTasks" || method == "saveTasks"
        val alias = when {
            tasks -> "campusos.tasks.v1"
            prompts -> "campusos.prompts.v1"
            else -> ALIAS
        }
        val limit = when {
            tasks -> TaskArchive.LIMIT
            prompts -> 320 * 1024
            else -> ChatArchiveCipher.LIMIT
        }
        val cipher = ChatArchiveCipher(provider, model, account, prompts, tasks)
        val file = AtomicFile(File(app.noBackupFilesDir, cipher.name))
        val previous = if (file.baseFile.exists() || File(file.baseFile.path + ".bak").exists()) {
            file.openRead().use {
                require(it.channel.size() in 29L..(limit + 28L))
                it.readBytes()
            }
        } else null
        val revision = previous?.let { ChatArchiveCipher.digest(it) }.orEmpty()
        if (method == "load" || method == "loadPrompts" || method == "loadTasks") {
            if (previous == null) return mapOf("revision" to revision)
            return mapOf("revision" to revision, "data" to cipher.open(previous, key(alias, false)))
        }
        // Reject writes from stale engines, including after a delete on another instance.
        require(args["revision"] == revision)
        val data = args["data"] as ByteArray
        require(data.size in 1..limit)
        if (tasks) TaskArchive.validate(data)
        current.checkOpen()
        val local = key(alias, previous == null)
        if (previous != null) {
            val old = cipher.open(previous, local)
            try {
                if (method == "save") {
                    val deleted = TaskArchive.removed(old, data)
                    if (deleted.isNotEmpty()) {
                        // Serialize deletion with all snapshots, including across
                        // engines. Advance the queue revision even for an empty
                        // queue so no older writer can recreate a deleted task.
                        val scope = mapOf("provider" to provider, "model" to model, "account" to account)
                        val loaded = access("loadTasks", scope, current)
                        val prior = loaded["data"] as ByteArray?
                        try {
                            val kept = TaskArchive.without(prior, deleted)
                            try {
                                access("saveTasks", scope + mapOf(
                                    "revision" to loaded["revision"], "data" to kept,
                                ), current)
                            } finally { kept.fill(0) }
                        } finally { prior?.fill(0) }
                    }
                }
            } finally { old.fill(0) }
        }
        val encrypted = cipher.seal(data, local)
        current.checkOpen()
        val output = file.startWrite()
        try {
            output.write(encrypted)
            output.fd.sync()
            current.checkOpen()
            file.finishWrite(output)
        } catch (e: Exception) {
            file.failWrite(output)
            throw e
        }
        check(file.readFully().contentEquals(encrypted))
        return mapOf("revision" to ChatArchiveCipher.digest(encrypted))
    }

    private fun key(alias: String, create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).build())
        return generator.generateKey()
    }

    private companion object {
        const val ALIAS = "campusos.chats.v1"
        // One serializer across Activity recreation, with a bounded backlog.
        val worker = ThreadPoolExecutor(1, 1, 30L, TimeUnit.SECONDS, ArrayBlockingQueue(8))
    }
}
