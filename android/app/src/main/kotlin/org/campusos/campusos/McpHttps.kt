package org.campusos.campusos

import java.io.IOException
import java.net.InetAddress
import java.net.Proxy
import java.net.UnknownHostException
import java.util.concurrent.TimeUnit
import okhttp3.Call
import okhttp3.CookieJar
import okhttp3.Dns
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okio.BufferedSink
import okio.BufferedSource
import org.json.JSONObject

/** Dedicated Streamable HTTP transport. Each session has one fixed origin
 * and path. No app cookies, server-supplied endpoints, userinfo or redirects.
 */
internal class McpHttps(val url: HttpUrl, private val started: (Call) -> Unit) {
    init { require(endpoint(url.toString()) == url) }

    private val client = OkHttpClient.Builder()
        .cookieJar(CookieJar.NO_COOKIES).proxy(Proxy.NO_PROXY)
        .followRedirects(false).followSslRedirects(false)
        .retryOnConnectionFailure(false).dns(object : Dns {
            override fun lookup(hostname: String): List<InetAddress> {
                if (hostname != url.host) throw UnknownHostException()
                val ips = Dns.SYSTEM.lookup(hostname)
                if (ips.isEmpty() || !ips.all(PublicWeb::external)) throw UnknownHostException()
                return ips
            }
        }).connectTimeout(6,TimeUnit.SECONDS).readTimeout(12,TimeUnit.SECONDS)
        .callTimeout(20,TimeUnit.SECONDS).build()

    fun post(message: JSONObject, version: String?, session: String?): McpProtocol.Reply {
        val bytes = message.toString().toByteArray()
        require(bytes.size <= 32768)
        val body = object: RequestBody() {
            override fun contentLength() = bytes.size.toLong()
            override fun contentType() = "application/json".toMediaType()
            override fun isOneShot() = true
            override fun writeTo(sink: BufferedSink) { sink.write(bytes) }
        }
        val request = Request.Builder().url(url).post(body)
            .header("Accept","application/json, text/event-stream")
        if (version != null) request.header("MCP-Protocol-Version",version)
        if (session != null) request.header("Mcp-Session-Id",session)
        val call = client.newCall(request.build())
        started(call)
        call.execute().use { r ->
            require(!r.isRedirect && r.request.url == url && r.priorResponse == null)
            val headers = r.headers("Mcp-Session-Id")
            require(headers.size <= 1)
            val sid = headers.singleOrNull()
            if (!message.has("id")) {
                require(r.code == 202)
                return McpProtocol.Reply(null,sid)
            }
            require(r.code == 200)
            val data = requireNotNull(r.body)
            require(data.contentLength() <= LIMIT)
            val type = data.contentType()
            require(type != null && type.charset(Charsets.UTF_8) == Charsets.UTF_8)
            val mime = type.type + "/" + type.subtype
            return McpProtocol.Reply(decode(data.source(),mime,message.getInt("id")),sid)
        }
    }

    companion object {
        private const val LIMIT = 262144L

        fun endpoint(raw: String): HttpUrl {
            require(raw.length <= 512 && raw.matches(Regex("https://[a-z0-9.-]+(/[a-zA-Z0-9._~/-]*)?")))
            val url = requireNotNull(PublicWeb.page(raw))
            require(raw == url.toString() || "$raw/" == url.toString())
            return url
        }

        private fun utf8(bytes: ByteArray): String {
            val text = bytes.toString(Charsets.UTF_8)
            require(!text.contains('\ufffd'))
            return text
        }

        fun decode(source: BufferedSource, mime: String, id: Int): JSONObject {
            if (mime == "application/json") {
                require(!source.request(LIMIT+1))
                return requireNotNull(McpProtocol.envelope(utf8(source.readByteArray()),id))
            }
            require(mime == "text/event-stream")
            var left = LIMIT
            val data = StringBuilder()
            // Stop on the first matching response, even if the stream stays open.
            // Do not follow SSE retries, endpoint events or server requests.
            while(left > 0) {
                val size = source.indexOf(10.toByte(),0,left)
                if (size < 0) throw IOException()
                val line = utf8(source.readByteArray(size)).removeSuffix("\r")
                source.skip(1)
                left -= size+1
                if (line.isEmpty()) {
                    if (data.isNotBlank()) {
                        McpProtocol.envelope(data.toString(),id)?.let { return it }
                    }
                    data.clear()
                } else if(line.startsWith("data:")) {
                    data.append(line.substring(5).removePrefix(" ")).append('\n')
                }
            }
            throw IOException()
        }
    }
}
