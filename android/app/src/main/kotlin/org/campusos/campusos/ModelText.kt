package org.campusos.campusos

import org.json.JSONArray
import org.json.JSONObject

/** Only the final answer crosses the platform channel. Inspect AFTER joining fragments. */
internal fun modelText(provider: String, raw: String, credential: String): String {
    require(!raw.contains(credential))
    val obj = JSONObject(raw)
    require(obj.isNull("error"))
    fun JSONArray.blocks() = (0 until length()).map { getJSONObject(it) }
    val answer = buildString {
        when (provider) {
            "openai" -> {
                require(obj.get("status") == "completed")
                for (msg in obj.getJSONArray("output").blocks()) {
                    if (msg.get("type") != "message") continue
                    require(msg.get("role") == "assistant" && msg.get("status") == "completed")
                    for (part in msg.getJSONArray("content").blocks()) {
                        if (part.get("type") == "output_text") append(part.get("text") as String)
                    }
                }
            }
            "anthropic" -> {
                require(obj.get("role") == "assistant" && obj.get("stop_reason") in listOf("end_turn","stop_sequence"))
                for (b in obj.getJSONArray("content").blocks()) {
                    if (b.get("type") == "text") append(b.get("text") as String)
                }
            }
            "gemini" -> {
                val candidate = obj.getJSONArray("candidates").getJSONObject(0)
                val content = candidate.getJSONObject("content")
                require(candidate.get("finishReason") == "STOP" && content.get("role") == "model")
                for (b in content.getJSONArray("parts").blocks()) {
                    if ((b.isNull("thought") || b.opt("thought") == false) && b.opt("text") is String)
                        append(b.get("text") as String)
                }
            }
            else -> {
                val first = obj.getJSONArray("choices").getJSONObject(0)
                val message = first.getJSONObject("message")
                require(first.get("finish_reason") == "stop" && message.get("role") == "assistant")
                append(message.get("content") as String)
            }
        }
    }
    require(answer.isNotBlank() && !answer.contains(credential))
    return answer
}
