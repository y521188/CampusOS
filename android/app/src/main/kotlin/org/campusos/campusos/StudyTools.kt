package org.campusos.campusos

import org.json.JSONArray
import org.json.JSONObject

/** No arbitrary code execution. Accept at most one fully formed, declared proposal. */
internal object StudyTools {
    private val definitions = mapOf(
        "calculate" to "计算表达式。仅限数字、小数、括号、+ - * / ^ 和一元负号。",
        "search" to "在公开互联网搜索。value 为简短检索词，不含私人信息。",
        "read_page" to "阅读单个公开 HTTPS 网页，value 为完整网址。",
        "document" to "请求用户选择本机学习资料并摘录。value 为待查找的问题，不是文件路径。"
    )

    fun schemas() = JSONArray().apply {
        for ((name, description) in definitions) {
            val schema = JSONObject().put("type","object").put("additionalProperties",false)
                .put("properties",JSONObject().put("value",JSONObject().put("type","string")))
                .put("required", JSONArray().put("value"))
            put(JSONObject().put("type","function").put("function",JSONObject().put("name", name)
                .put("description",description).put("parameters",schema)))
        }
    }

    fun call(id: String, name: String, value: String): JSONObject {
        require(id.matches(Regex("[a-zA-Z0-9_-]{1,128}")) && name in definitions)
        require(value.isNotBlank() && value.length <= 1024 &&
            value.none { it.isISOControl() || it in '\u202a'..'\u202e' || it in '\u2066'..'\u2069' })
        if (name == "read_page") require(value.startsWith("https://"))
        val fn = JSONObject().put("name",name).put("arguments",JSONObject().put("value",value).toString())
        return JSONObject().put("id",id).put("type","function").put("function",fn)
    }

    fun response(raw: String, credential: String, proposing: Boolean): Map<String, String> {
        require(!raw.contains(credential))
        val root = JSONObject(raw)
        require(root.isNull("error"))
        val choices = root.getJSONArray("choices")
        require(choices.length() == 1)
        val choice = choices.getJSONObject(0)
        if (choice.get("finish_reason") != "tool_calls") {
            return mapOf("answer" to modelText("chat",raw,credential))
        }
        require(proposing)
        val msg = choice.getJSONObject("message")
        require(msg.get("role") == "assistant")
        val calls = msg.getJSONArray("tool_calls")
        require(calls.length() == 1)
        val tool = calls.getJSONObject(0)
        require(tool.get("type") == "function")
        val fn = tool.getJSONObject("function")
        val args = JSONObject(fn.get("arguments") as String)
        require(args.length() == 1)
        val name = fn.get("name") as String
        val id = tool.get("id") as String
        val value = args.get("value") as String
        call(id,name,value)
        require(listOf(id,name,value).none { it.contains(credential) })
        return mapOf("name" to name,"id" to id,"value" to value)
    }
}
