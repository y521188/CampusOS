package org.campusos.campusos

import java.io.ByteArrayOutputStream
import java.io.InputStream
import org.json.JSONObject

/** Only visible text may leave the worker. Success requires both stop and [DONE]. */
internal fun readDeepSeek(
    input: InputStream, secret: String, cancelled: () -> Boolean, emit: (String) -> Unit
): String {
    require(secret.length in 8..1024)
    val stream = input.buffered()
    val line = ByteArrayOutputStream()
    val answer = StringBuilder()
    val pending = StringBuilder()
    var bytes = 0
    var id: String? = null
    var finished = false
    var boundary = true
    var last: Long? = null

    // Keep a suffix which could become a credential, including escaped and
    // split strings. Never queue raw events, diagnostics or reasoning fields.
    fun flush(final: Boolean) {
        if (pending.isEmpty()) return
        val now = System.nanoTime()
        val recent = last?.let { now - it < 40_000_000L } ?: false
        if (!final && recent && pending.length < 2048) return
        val text = pending.toString()
        require(!text.contains(secret))
        var hold = if (final) 0 else minOf(text.length, secret.length - 1)
        while (hold > 0 && !text.regionMatches(text.length - hold, secret, 0, hold)) hold--
        val end = text.length - hold
        if (end == 0) return
        check(!cancelled())
        emit(text.substring(0, end))
        pending.delete(0, end)
        last = now
    }

    while (true) {
        check(!cancelled())
        val b = stream.read()
        require(b >= 0 && ++bytes <= 8_388_608)
        if (b != 10) {
            require(line.size() < 65536)
            line.write(b)
            continue
        }
        val raw = line.toByteArray().decodeToString(throwOnInvalidSequence = true).removeSuffix("\r")
        line.reset()
        if (raw.isEmpty()) {
            boundary = true
            continue
        }
        if (raw.startsWith(":")) continue
        require(boundary && raw.startsWith("data:") && !raw.contains(secret))
        boundary = false
        val data = raw.substring(5).trim()
        if (data == "[DONE]") {
            require(finished && answer.isNotBlank())
            flush(true)
            check(!cancelled())
            return answer.toString()
        }
        require(!finished)
        val chunk = JSONObject(data)
        require(chunk.isNull("error") && chunk.get("object") == "chat.completion.chunk")
        val messageId = chunk.get("id") as String
        if (id == null) id = messageId
        require(id == messageId && messageId.isNotBlank())
        val choices = chunk.getJSONArray("choices")
        require(choices.length() == 1)
        val choice = choices.getJSONObject(0)
        require(choice.get("index") == 0)
        val delta = choice.getJSONObject("delta")
        require(delta.isNull("role") || delta.get("role") == "assistant")
        require(delta.isNull("tool_calls") && delta.isNull("function_call"))
        if (!delta.isNull("reasoning_content")) {
            val reasoning = delta.get("reasoning_content") as String
            require(reasoning.isEmpty() || answer.isEmpty())
        }
        if (!delta.isNull("content")) {
            val text = delta.get("content") as String
            require(text.toByteArray().toString(Charsets.UTF_8) == text)
            require(answer.length + text.length <= 262144)
            answer.append(text)
            pending.append(text)
            flush(false)
        }
        if (!choice.isNull("finish_reason")) {
            require(choice.get("finish_reason") == "stop")
            finished = true
        }
    }
}
