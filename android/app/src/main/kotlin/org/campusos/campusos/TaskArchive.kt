package org.campusos.campusos

import org.json.JSONArray
import org.json.JSONObject

/** Offline queue data only. Never accepts a raw model request or grant. */
internal object TaskArchive {
    const val LIMIT = 1024 * 1024
    private val fields = setOf("v", "goal", "native", "tools", "requests", "issue", "revisions", "results")
    private val tools = setOf("calculate", "document", "ask", "search", "read_page")
    private val blocked = Regex(
        "cookie|bearer|password|passwd|authorization|token|api[ _-]?key|private[ _-]?key|" +
            "secret|session[ _-]?id|密码|验证码|密钥|凭据|口令|学号|令牌|://|sk-[a-z0-9_-]+",
        RegexOption.IGNORE_CASE,
    )

    private fun JSONObject.namesSet() = keys().asSequence().toSet()
    private fun JSONObject.text(name: String, limit: Int) = (get(name) as String).also {
        require(it.isNotBlank() && it.length <= limit && !blocked.containsMatchIn(it))
    }

    fun validate(data: ByteArray) {
        require(data.size in 1..LIMIT)
        val root = JSONObject(data.decodeToString(throwOnInvalidSequence = true))
        require(root.namesSet() == setOf("v", "tasks") && root.get("v") == 1)
        val tasks = root.getJSONArray("tasks")
        require(tasks.length() <= 32)
        val ids = mutableSetOf<String>()
        for (i in 0 until tasks.length()) {
            val row = tasks.getJSONObject(i)
            require(row.namesSet() == setOf("id", "chat", "effort", "run"))
            val id = row.text("id", 32)
            require(id.matches(Regex("[a-f0-9]{32}")) && ids.add(id))
            require(row.text("chat", 48).matches(Regex("chat-[0-9]{1,20}-[0-9]{1,10}")))
            val effort = row.text("effort", 8)
            require(effort in setOf("default", "none", "low", "medium", "high", "xhigh", "max"))
            val run = JSONObject(row.text("run", 100000))
            require(run.namesSet() == fields && run.get("v") == 1)
            run.text("goal", 1800)
            val native = run.get("native") as Boolean
            require(!native || effort == "none")
            val used = run.get("requests") as Int
            require(used in 0..10)
            require(run.isNull("issue") || run.get("issue") in
                setOf("declined", "unavailable", "malformed", "repeated", "limit", "changed"))
            val names = run.getJSONArray("tools")
            val enabled = (0 until names.length()).map { names.get(it) as String }.toSet()
            require(enabled.isNotEmpty() && enabled.size == names.length() && tools.containsAll(enabled))
            require(("search" in enabled) == ("read_page" in enabled))
            val changes = run.getJSONArray("revisions")
            require(changes.length() <= 4)
            for (j in 0 until changes.length()) {
                val value = changes.get(j) as String
                require(value.length in 1..240 && !blocked.containsMatchIn(value))
            }
            val results = run.getJSONArray("results")
            require(results.length() <= minOf(used, 6))
            for (j in 0 until results.length()) {
                val entry = results.getJSONObject(j)
                val keys = if (native) setOf("tool", "text", "id", "argument") else setOf("tool", "text")
                require(entry.namesSet() == keys && entry.text("tool", 16) in enabled)
                entry.text("text", 6000)
                if (native) {
                    entry.text("id", 128)
                    entry.text("argument", 512)
                }
            }
        }
    }

    private fun chatIds(data: ByteArray): Set<String> {
        val chats = JSONObject(data.decodeToString()).getJSONArray("chats")
        return (0 until chats.length()).map { chats.getJSONObject(it).getString("id") }.toSet()
    }

    fun removed(old: ByteArray, data: ByteArray) = chatIds(old) - chatIds(data)

    fun prepare(before: String, after: String, prior: ByteArray?, deleted: Set<String>): ByteArray {
        require(before.length == 64 && after.length == 64 && before != after)
        val kept = without(prior, deleted)
        try {
            validate(kept)
            return (before + after).toByteArray() + kept
        } finally { kept.fill(0) }
    }

    fun recover(entry: ByteArray, revision: String, publish: (ByteArray) -> Unit) {
        require(entry.size in 129..LIMIT + 128)
        if (revision == entry.decodeToString(0, 64)) return
        check(revision == entry.decodeToString(64, 128))
        val kept = entry.copyOfRange(128, entry.size)
        try {
            validate(kept)
            publish(kept)
        } finally { kept.fill(0) }
    }

    fun without(data: ByteArray?, deleted: Set<String>): ByteArray {
        val kept = JSONArray()
        if (data != null) {
            validate(data)
            val rows = JSONObject(data.decodeToString()).getJSONArray("tasks")
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                if (row.getString("chat") !in deleted) kept.put(row)
            }
        }
        return JSONObject().put("v", 1).put("tasks", kept).toString().toByteArray()
    }
}
