package org.campusos.campusos

import java.util.UUID
import okhttp3.Call
import okhttp3.HttpUrl

/** One connection, one approval, one worker. Only the opaque local handle is
 * exposed to Flutter. A cancelled exchange is never resumed on its protocol. */
internal class McpGate(
    private val now: () -> Long,
    private val create: (HttpUrl, (Call) -> Unit) -> McpProtocol =
        { url, started -> McpProtocol(McpHttps(url, started)::post) }
) {
    class Session(val url: HttpUrl) {
        val handle = UUID.randomUUID().toString()
        var until = Long.MAX_VALUE
        lateinit var protocol: McpProtocol
    }
    class Job(val id: Int, val owner: Session, val name: String?, val fields: Map<*,*>,
              val json: String, var until: Long) {
        var approved = false
        var running = false
        var call: Call? = null
        val preview get() = "外部服务地址\n" + owner.url + "\n\n" +
            (if (name == null) "向该地址发送 CampusOS 客户端信息，协商协议并获取工具列表。不会调用工具。"
            else "工具名\n$name\n\n本次发送的全部参数（JSON）\n$json\n\n" +
                "第三方会收到工具名和这些参数，可能修改数据或执行无法撤回的操作。禁止用于提交作业。") +
            "\n\n第三方服务可能收费。请核对地址和外发内容。已发出的请求无法撤回。"
    }

    private var lastId = 0
    private var current: Session? = null
    private var pending: Job? = null
    private val hidden = Regex("""[\p{Cc}\p{Cf}\u2028\u2029\ufffd]""")
    private val coursework = Regex("""(?i)(作业|考试|测验|chaoxing|xuexitong|homework|assignment|quiz|exam)""")

    @Synchronized fun prepare(method: String, args: Map<*,*>): Job {
        check(pending == null)
        val id = args["id"] as? Int ?: error("invalid")
        require(id > lastId)
        lastId = id
        val owner: Session
        val name: String?
        val fields: Map<*,*>
        val json: String
        if (method == "list") {
            require(args.keys == setOf("id", "url"))
            owner = Session(McpHttps.endpoint(args["url"] as String))
            owner.protocol = create(owner.url) { attach(owner, it) }
            name = null
            fields = emptyMap<String,String>()
            json = ""
            current = null
        } else {
            require(method == "call" && args.keys == setOf("id","connection","name","fields"))
            owner = current?.takeIf { it.handle == args["connection"] && now() < it.until }
                ?: error("expired")
            name = args["name"] as String
            val input = args["fields"] as Map<*,*>
            require(input.size <= 24)
            fields = input.toMap()
            json = owner.protocol.arguments(name, fields).toString()
            val request = owner.url.toString() + " " + name + " " + json
            require(!(coursework.containsMatchIn(request) &&
                Regex("""(?i)(submit|提交|交卷|hand[_-]?in)""").containsMatchIn(request)))
        }
        return Job(id, owner, name, fields, json, minOf(owner.until, now()+60000)).also { pending = it }
    }

    @Synchronized fun live(job: Job) = pending === job && now() < job.until &&
        (job.name == null || current === job.owner)

    @Synchronized fun approve(job: Job) {
        check(live(job) && !job.approved)
        job.approved = true
        job.until = minOf(job.owner.until, now() + if (job.name == null) 90000 else 25000)
    }

    // McpHttps invokes this immediately before each send, even on pagination.
    @Synchronized private fun attach(owner: Session, call: Call) {
        val job = pending
        if (job == null || job.owner !== owner || !job.running || !live(job)) {
            call.cancel()
            error("expired")
        }
        job.call = call
    }

    fun execute(job: Job): Any {
        synchronized(this) {
            check(live(job) && job.approved && !job.running)
            job.running = true
        }
        val protocol = job.owner.protocol
        val result = if (job.name == null) {
            val tools = protocol.connect().map { row ->
                val schema = row.getValue("schema")
                require(!hidden.containsMatchIn(schema))
                row + ("description" to hidden.replace(row.getValue("description"), " "))
            }
            mapOf("connection" to job.owner.handle, "tools" to tools)
        } else {
            check(protocol.arguments(job.name, job.fields).toString() == job.json)
            protocol.invoke(job.name, job.fields)
        }
        check(live(job))
        return result
    }

    @Synchronized fun finish(job: Job, success: Boolean): Boolean {
        if (pending !== job) return false
        val keep = success && job.running && live(job)
        pending = null
        if (keep && job.name == null) {
            current = job.owner
            job.owner.until = now()+300000
        } else if (!keep && job.approved) {
            current = null
            job.call?.cancel()
        }
        job.call = null
        return keep
    }

    @Synchronized fun forget(handle: String? = null) {
        if (handle == null || current?.handle == handle) current = null
        // Revoke a pending list as well, before the next handshake page can start.
        pending?.let { if (handle == null || it.owner.handle == handle) finish(it,false) }
    }
}
