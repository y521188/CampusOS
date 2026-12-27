package org.campusos.campusos

import java.util.UUID

// The UI thread owns one short-lived grant. Only a random receipt crosses the bridge.
internal class ModelGrant(private val now: () -> Long) {
    class Study(val input: Map<String, String>, val body: String, val notice: String)
    private class Ticket(val id: String, val created: Long, val request: Request, val key: String, val study: Study?)
    private var active: Ticket? = null

    fun revoke() { active = null }
    fun stop(id: Any?) {
        active?.let { if (it.id == id && it.request.stream) revoke() }
    }

    fun stopAgent(id: Any?) {
        val ticket = active ?: return
        val mode = ticket.study?.input?.get("mode")
        if (id == ticket.id && (mode == "agent" || mode == "agentFinal")) revoke()
    }

    fun approve(request: Request, secret: String, study: Study? = null): String? {
        revoke()
        if (study != null && (request.stream || request.effort != null)) return null
        if (!secret.matches(Regex("[!-~]{8,1024}")) ||
            listOf(request.question, request.model, request.account.orEmpty(),
                request.body, request.provider, study?.body.orEmpty(), study?.notice.orEmpty()).any { it.contains(secret) }) return null
        val id = UUID.randomUUID().toString()
        active = Ticket(id, now(), request, secret, study)
        return id
    }

    // Native transport calls this on the UI thread before spawning its worker.
    // Fail closed on any mismatch, including extra messages or changed options.
    fun dispatch(args: Map<*, *>, send: (Map<*, *>, String) -> Unit): Boolean {
        val ticket = active ?: return false
        revoke()
        val r = ticket.request
        if (now() - ticket.created !in 0L..4999L || args["key"] != ticket.id ||
            args["provider"] != r.provider || args["model"] != r.model ||
            args["account"] != r.account) return false
        val study = ticket.study
        if (study == null) {
            if (args["body"] != r.body || args.containsKey("mode") ||
                args.containsKey("stream") != r.stream || r.stream && args["stream"] != true ||
                args["effort"] != r.effort || args.containsKey("effort") != (r.effort != null)) return false
        } else if (args != study.input + ("key" to ticket.id)) return false
        val verified = mutableMapOf<String, Any?>("provider" to r.provider, "model" to r.model,
            "account" to r.account, "body" to (study?.body ?: r.body))
        if (r.stream) verified["stream"] = true
        if (study != null) verified["mode"] = study.input.getValue("mode")
        study?.input?.get("allowed")?.let { verified["allowed"] = it }
        send(verified, ticket.key)
        return true
    }

    class Request private constructor(
        val provider: String, val model: String, val question: String, val account: String?,
        val effort: String?, val stream: Boolean
    ) {
        // Mirror the exact jsonEncode payload of ModelApi. No arbitrary JSON is authorized.
        val body: String by lazy {
            val content = question.replace("\\", "\\\\").replace("\"", "\\\"")
                .replace("\n", "\\n").replace("\t", "\\t").replace("\r", "\\r")
            val messages = """[{"role":"user","content":"$content"}]"""
            when (provider) {
                "gemini" -> """{"contents":[{"role":"user","parts":[{"text":"$content"}]}]}"""
                "openai" -> if (effort == null) """{"model":"$model","input":"$content","store":false}"""
                    else """{"model":"$model","input":"$content","store":false,"reasoning":{"effort":"$effort"}}"""
                "qwen" -> if (effort == null) """{"model":"$model","messages":$messages}"""
                    else """{"model":"$model","messages":$messages,"enable_thinking":false}"""
                "deepseek", "kimi" -> when (effort) {
                    null -> """{"model":"$model","messages":$messages}"""
                    "none" -> """{"model":"$model","messages":$messages,"thinking":{"type":"disabled"}}"""
                    else -> """{"model":"$model","messages":$messages,"reasoning_effort":"$effort"}"""
                }
                "anthropic" -> """{"model":"$model","messages":$messages,"max_tokens":2048}"""
                else -> """{"model":"$model","messages":$messages}"""
            }.let { if (stream) it.dropLast(1) + ""","stream":true}""" else it }
        }

        companion object {
            private val providers = setOf(
                "deepseek", "qwen", "bailianPlan", "kimi", "zhipu", "zhipuCoding", "siliconFlow",
                "ark", "arkCoding", "arkAgent", "minimax", "stepFun", "hunyuan", "qianfan",
                "openRouter", "openCodeGo", "anthropic", "gemini", "openai", "xai", "mistral",
                "groq", "cloudflare"
            )
            private val blocked = Regex(
                """https?://|cookie\s*[:=]|bearer\s+|(?:password|token|密码|密钥)\s*[:=：]|[\w.-]+@[\w.-]+\.\w+|1[3-9]\d{9}|sk-[\w-]{10,}""",
                RegexOption.IGNORE_CASE
            )
            private val modelId = Regex("[a-zA-Z0-9@][a-zA-Z0-9._:/@-]{0,159}")
            fun validModel(provider: String, model: String) =
                provider in providers && modelId.matches(model) &&
                    (provider != "gemini" || model.matches(Regex("[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}")))

            fun supportsStream(provider: String, model: String) = provider == "deepseek" &&
                model in setOf("deepseek-flash", "deepseek-v4-flash", "deepseek-v4-pro")

            fun supportsAgent(provider: String, model: String) = when (provider) {
                "deepseek" -> model in setOf("deepseek-flash", "deepseek-v4-flash", "deepseek-v4-pro")
                "kimi" -> model == "kimi-k2.6"
                "openai" -> model in setOf("gpt-5.4", "gpt-5.4-2026-03-05")
                "qwen" -> model in setOf("qwen-plus", "qwen-flash", "qwen3.5-plus",
                    "qwen3.5-flash", "qwen3.6-plus", "qwen3.6-flash")
                else -> false
            }

            private fun accepts(provider: String, model: String, effort: String) = when (provider) {
                "qwen", "kimi" -> effort == "none" && supportsAgent(provider, model)
                "deepseek" -> supportsStream(provider, model) &&
                    effort in setOf("none", "low", "high", "max")
                "openai" -> model in setOf("gpt-5.4", "gpt-5.4-2026-03-05") &&
                    effort in setOf("none", "low", "medium", "high", "xhigh")
                else -> false
            }

            fun validText(question: String) =
                question.length in 1..8000 && question.isNotBlank() && !blocked.containsMatchIn(question) &&
                    question.none { (it.isISOControl() && it !in "\n\t\r") ||
                        it in '\u202a'..'\u202e' || it in '\u2066'..'\u2069' } &&
                    question.toByteArray().toString(Charsets.UTF_8) == question

            fun parse(args: Map<*, *>, allowEffort: Boolean = false): Request? {
                val provider = args["provider"] as? String ?: return null
                val model = args["model"] as? String ?: return null
                val question = args["question"] as? String ?: return null
                val account = args["account"]
                val effort = args["effort"]
                val stream = args.containsKey("stream")
                if (stream && (!allowEffort || args.containsKey("mode") ||
                        args["stream"] != true || !supportsStream(provider, model))) return null
                if (args.containsKey("effort") &&
                    (!allowEffort || args.containsKey("mode") || effort !is String ||
                        !accepts(provider, model, effort))) return null
                if (!validModel(provider, model) || !validText(question)) return null
                if (provider == "cloudflare") {
                    if (account !is String || !account.matches(Regex("[0-9a-fA-F]{32}"))) return null
                } else if (account != null) return null
                return Request(provider, model, question, account as? String, effort as? String, stream)
            }
        }
    }
}
