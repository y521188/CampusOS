package org.campusos.campusos

import okhttp3.Request
import org.json.JSONObject

/** Only these fixed GET targets can receive catalog requests. */
internal enum class ModelCatalog(val provider: String, val endpoint: String, val locked: Boolean = true) {
    DeepSeek("deepseek", "https://api.deepseek.com/models"),
    OpenAI("openai", "https://api.openai.com/v1/models"),
    OpenRouter("openRouter", "https://openrouter.ai/api/v1/models", false);

    fun request(secret: String): Request {
        val builder = Request.Builder().url(endpoint).header("Accept", "application/json")
        if (locked) {
            require(secret.matches(Regex("[!-~]{8,1024}")) && !endpoint.contains(secret))
            builder.header("Authorization", "Bearer $secret")
        } else require(secret.isEmpty())
        return builder.build()
    }

    fun parse(text: String, secret: String): List<Map<String, String>> {
        val root = JSONObject(text)
        require(!root.has("error"))
        val models = root.getJSONArray("data")
        require(models.length() <= 10000)
        val rows = linkedMapOf<String, Map<String, String>>()
        fun safe(s: String) = (secret.isEmpty() || !s.contains(secret, ignoreCase = true)) &&
            !s.startsWith("sk-", ignoreCase = true)
        for (index in 0 until models.length()) {
            val item = models.optJSONObject(index) ?: continue
            val id = item.opt("id") as? String ?: continue
            if (id in rows || !safe(id) || !ModelGrant.Request.validModel(provider, id)) continue
            val label = (item.opt("display_name") as? String ?: item.opt("name") as? String)?.trim()
            val name = label?.takeIf { it.length in 1..160 && safe(it) && title.matches(it) } ?: id
            rows[id] = mapOf("id" to id, "name" to name)
        }
        return rows.values.toList()
    }

    companion object {
        private val title = Regex("""[\p{L}\p{N}\p{P}\p{M} +&|=]{1,160}""")

        fun preference(pair: Map<*, *>): Map<String, String> {
            require(pair.keys == setOf("provider", "model"))
            val provider = pair["provider"] as String
            val model = pair["model"] as String
            require(!model.startsWith("sk-", true))
            require(ModelGrant.Request.validModel(provider, model))
            return mapOf("provider" to provider, "model" to model)
        }
    }
}
