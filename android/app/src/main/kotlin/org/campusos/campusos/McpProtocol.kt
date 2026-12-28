package org.campusos.campusos

import org.json.JSONArray
import org.json.JSONObject

/** Session and server capabilities never leave Android. The caller serializes operations.
 * No client capabilities, executable resources, remote prompts or automatic retries.
 */
internal class McpProtocol(private val post: (JSONObject, String?, String?) -> Reply) {
    data class Reply(val result: JSONObject?, val session: String?)
    private var session: String? = null
    private var version: String? = null
    private var next = 0
    private val catalogue = linkedMapOf<String, JSONObject>()

    private fun send(method: String, params: JSONObject, notify: Boolean = false): JSONObject {
        val msg = JSONObject().put("jsonrpc", "2.0").put("method", method).put("params", params)
        if (!notify) msg.put("id", ++next)
        val (result, sid) = post(msg, version, session)
        if (sid != null) {
            require(sid.length in 1..256 && sid.all { it.code in 33..126 })
            if (method == "initialize") session = sid else require(session == sid)
        }
        if (notify) {
            require(result == null)
            return JSONObject()
        }
        return requireNotNull(result)
    }

    fun connect(): List<Map<String,String>> {
        check(next == 0)
        val hello = send("initialize", JSONObject().put("protocolVersion", "2025-11-25")
            .put("capabilities", JSONObject()).put("clientInfo", JSONObject()
                .put("name", "CampusOS").put("version", "1.0")))
        version = (hello.get("protocolVersion") as String).also {
            require(it in setOf("2025-11-25", "2025-06-18", "2025-03-26"))
        }
        hello.getJSONObject("capabilities").getJSONObject("tools")
        send("notifications/initialized", JSONObject(), true)
        val cursors = mutableSetOf<String>()
        val rows = mutableListOf<Map<String,String>>()
        var page = JSONObject()
        repeat(4) {
            val result = send("tools/list", page)
            val tools = result.getJSONArray("tools")
            require(rows.size + tools.length() <= 80)
            for (i in 0 until tools.length()) {
                val item = tools.getJSONObject(i)
                val name = item.get("name") as String
                require(identifier.matches(name) && !catalogue.containsKey(name))
                val schema = item.getJSONObject("inputSchema")
                val encoded = schema.toString()
                require(encoded.length <= 8192 && schema.opt("type") == "object")
                val description = item.opt("description") as? String ?: ""
                require(description.length <= 4096)
                val row = mapOf("name" to name, "description" to description, "schema" to encoded)
                require(row.values.none { text -> session?.let { text.contains(it) } == true })
                catalogue[name] = schema
                rows.add(row)
            }
            if (result.isNull("nextCursor")) return rows
            val cursor = result.get("nextCursor") as String
            require(cursor.length in 1..512 && cursors.add(cursor))
            page = JSONObject().put("cursor", cursor)
        }
        error("Too many pages")
    }

    /** Only a bounded object of literal scalar values is supported. No interpolated JSON. */
    fun arguments(name: String, fields: Map<*,*>): JSONObject {
        val schema = catalogue.getValue(name)
        val result = JSONObject()
        val properties = schema.optJSONObject("properties") ?: JSONObject()
        val required = schema.optJSONArray("required") ?: JSONArray()
        require(fields.size <= 24)
        for (i in 0 until required.length()) require(fields.containsKey(required.get(i) as String))
        fields.forEach { (key, raw) ->
            require(key is String && identifier.matches(key))
            val prop = properties.getJSONObject(key)
            val number = raw is Int || raw is Long && raw in -9007199254740991L..9007199254740991L
            require(when (prop.opt("type")) {
                "integer" -> number
                "number" -> number || raw is Double && raw.isFinite()
                "boolean" -> raw is Boolean
                "string" -> raw is String && raw.length <= 2000 &&
                    raw.toByteArray().toString(Charsets.UTF_8) == raw && !unsafe.containsMatchIn(raw)
                else -> false
            })
            prop.optJSONArray("enum")?.let { options ->
                require((0 until options.length()).any { options.get(it) == raw })
            }
            result.put(key, raw)
        }
        require(result.toString().length <= 4096 && !privateData.containsMatchIn(result.toString()))
        return result
    }

    fun invoke(name: String, fields: Map<*,*>): String {
        val params = JSONObject().put("name", name).put("arguments", arguments(name,fields))
        val result = send("tools/call", params)
        require(!result.has("isError") || result.get("isError") == false)
        val content = result.getJSONArray("content")
        require(content.length() in 1..32)
        val text = (0 until content.length()).joinToString("\n") { i ->
            val block = content.getJSONObject(i)
            require(block.opt("type") == "text")
            block.get("text") as String
        }
        require(text.isNotBlank() && text.length <= 16000 && session?.let { it in text } != true)
        return text
    }

    companion object {
        private val identifier = Regex("[A-Za-z0-9_.-]{1,100}")
        private val unsafe = Regex("""[\p{Cc}\p{Cf}\u2028\u2029\ufffd]""")
        private val privateData = Regex(
            """(?i)bearer\s+|password|cookie|authorization|api[_-]?key|secret|token|密码|验证码|学号|密钥|sk-[a-z0-9_-]{10,}|1[3-9]\d{9}|[\w.-]+@[\w.-]+\.\w+"""
        )

        /** Ignore notifications on SSE but never execute server requests. */
        fun envelope(source: String, id: Int): JSONObject? {
            val msg = JSONObject(source)
            require(msg.opt("jsonrpc") == "2.0")
            if (!msg.has("id") && msg.opt("method") is String) return null
            require(msg.get("id") == id && !msg.has("method") && !msg.has("error"))
            return msg.getJSONObject("result")
        }
    }
}
