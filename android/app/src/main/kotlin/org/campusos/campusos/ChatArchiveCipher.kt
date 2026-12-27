package org.campusos.campusos

import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Exact service, model and account binding, independent of API credentials. */
internal class ChatArchiveCipher(
    provider: String, model: String, account: String?, prompts: Boolean = false, tasks: Boolean = false,
    journal: Boolean = false,
) {
    init { require(!(prompts && tasks) && (!journal || tasks)) }
    private val domain = when {
        journal -> "tasks-pending1"
        tasks -> "tasks1"
        prompts -> "prompts1"
        else -> "archive1"
    }
    private val scope = listOf(domain, provider, model, account.orEmpty())
        .joinToString("\u0000").toByteArray()
    val name = (if (tasks) "tasks-" else if (prompts) "prompts-" else "chat-") + digest(scope)

    fun seal(plain: ByteArray, key: SecretKey): ByteArray {
        require(plain.size in 1..LIMIT)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        check(cipher.iv.size == 12)
        cipher.updateAAD(scope)
        return cipher.iv + cipher.doFinal(plain)
    }

    fun open(data: ByteArray, key: SecretKey): ByteArray {
        require(data.size in 29..LIMIT + 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, 12))
        cipher.updateAAD(scope)
        return cipher.doFinal(data, 12, data.size - 12)
    }

    companion object {
        const val LIMIT = 4 * 1024 * 1024
        fun digest(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256")
            .digest(bytes).joinToString("") { "%02x".format(it) }
    }
}
