package org.campusos.campusos

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/** Encrypted metadata only. Stored separately from accounts and chats, outside backups. */
internal class ModelPreference(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "model-choice-v1"))
    private val cipher = ChatArchiveCipher("preference", "v1", null)
    private val alias = "campusos.model.choice.v1"

    fun access(method: String, value: Any?, session: ChatArchiveSession): Map<String, String> {
        if (method == "save") {
            val pair = ModelCatalog.preference(value as Map<*, *>)
            val plain = (pair.getValue("provider") + "\n" + pair.getValue("model")).toByteArray()
            val bytes = cipher.seal(plain, key(true))
            session.checkOpen()
            val out = file.startWrite()
            try {
                out.write(bytes)
                session.checkOpen()
                file.finishWrite(out)
            } catch (e: Exception) {
                file.failWrite(out)
                throw e
            }
            check(file.readFully().contentEquals(bytes))
            return pair
        }
        require(value == null)
        val backup = File(file.baseFile.path + ".bak")
        if (method == "clear") {
            session.checkOpen()
            file.delete()
            check(!file.baseFile.exists() && !backup.exists())
            return emptyMap()
        }
        require(method == "load")
        if (!file.baseFile.exists() && !backup.exists()) return emptyMap()
        val data = file.openRead().use {
            require(it.channel.size() in 29L..256L)
            it.readBytes()
        }
        val parts = String(cipher.open(data, key(false)), Charsets.UTF_8).split('\n')
        require(parts.size == 2)
        return ModelCatalog.preference(mapOf("provider" to parts.first(), "model" to parts.last()))
    }

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        val generator = KeyGenerator.getInstance("AES", "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).build())
        return generator.generateKey()
    }
}
