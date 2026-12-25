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
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import org.jsoup.Jsoup

internal object PublicWeb {
    const val MAX_BYTES = 1_048_576
    // Keyless GET tier listed at https://agents.circle.com/services/you-com .
    // The separate paid /v1/search API requires authentication. Never switch to it.
    private const val YOU_PUBLIC = "https://api.you.com/v1/agents/search?count=6"
    private val privateData = Regex(
        """(?i)(?:passw(?:or)?d|pwd|密钥|密码|学号|验证码|token|cookie|auth(?:orization)?|session(?:[_-]?id)?|sid|sig(?:nature)?|credential|(?:api|access|secret)[_-]?key|\bkey|secret|\bcode)\s*[:=：]|bearer\s+|sk-[a-z0-9_-]{10,}|1[3-9]\d{9}|\S+@\S+\.\S+"""
    )
    private val controls = Regex("""[\p{Cc}\p{Cf}\\]""")

    fun page(raw: String): HttpUrl? {
        if (raw.length !in 10..2048 || !raw.startsWith("https://") ||
            raw.any { it.isWhitespace() } || controls.containsMatchIn(raw) ||
            '@' in raw.substringAfter("://").substringBefore('/')) return null
        val u = raw.toHttpUrlOrNull() ?: return null
        if (!u.isHttps || u.port != 443 || u.username.isNotEmpty() || u.password.isNotEmpty()) return null
        if (!Regex("""[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,63}""").matches(u.host) ||
            u.host.substringAfterLast('.') in setOf("local","localhost","internal","lan","home","arpa","test","invalid","onion")) return null
        val decoded = u.host + "/" + u.pathSegments.joinToString("/") + "?" + u.query.orEmpty()
        if (Regex("%[0-9a-fA-F]{2}").containsMatchIn(decoded)) return null
        if (privateData.containsMatchIn(decoded) || controls.containsMatchIn(decoded)) return null
        return u.newBuilder().fragment(null).build()
    }

    fun destination(mode: String, input: String): HttpUrl {
        if (mode == "read") return requireNotNull(page(input))
        require(input.isNotBlank() && input.length <= 200 && !controls.containsMatchIn(input) &&
            !privateData.containsMatchIn(input) && "://" !in input && !Regex("%[0-9a-fA-F]{2}").containsMatchIn(input))
        val base = when (mode) {
            "duck" -> "https://html.duckduckgo.com/html/"
            "you" -> YOU_PUBLIC
            else -> throw IllegalArgumentException()
        }
        return base.toHttpUrl().newBuilder().addQueryParameter(if (mode == "duck") "q" else "query", input).build()
    }

    // Reject mixed DNS answers too. The checked addresses are the exact ones used by OkHttp.
    fun external(ip: InetAddress): Boolean {
        if (ip.isAnyLocalAddress || ip.isLoopbackAddress || ip.isSiteLocalAddress ||
            ip.isLinkLocalAddress || ip.isMulticastAddress) return false
        val a = ip.address.map { it.toInt() and 255 }
        val (x,y,z) = a
        if (a.size == 16) {
            val prefix = 256*x+y
            return prefix in 0x2000..0x3fff && prefix != 0x2002 &&
                !(prefix == 0x2001 && (z <= 1 || (z == 13 && a[3] == 184))) &&
                !(prefix == 0x3fff && z <= 15)
        }
        return x in 1..223 && !(x == 100 && y in 64..127) &&
            !(x == 192 && (y == 0 && z in setOf(0,2) || y == 88 && z == 99)) &&
            !(x == 198 && (y in 18..19 || y == 51 && z == 100)) &&
            !(x == 203 && y == 0 && z == 113)
    }

    private val client by lazy {
        OkHttpClient.Builder().cookieJar(CookieJar.NO_COOKIES).proxy(Proxy.NO_PROXY)
            .followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false)
            .connectTimeout(6, TimeUnit.SECONDS).readTimeout(7, TimeUnit.SECONDS)
            .callTimeout(14, TimeUnit.SECONDS).dns(object : Dns {
                override fun lookup(hostname: String): List<InetAddress> {
                    val records = Dns.SYSTEM.lookup(hostname)
                    if (records.isEmpty() || !records.all(::external)) throw UnknownHostException()
                    return records
                }
            }).build()
    }

    fun load(mode: String, target: HttpUrl, started: (Call) -> Unit): List<Map<String,String>> {
        require(if (mode == "read") page(target.toString()) == target
            else target == destination(mode, requireNotNull(target.queryParameter(if (mode == "duck") "q" else "query"))))
        var url = target
        repeat(3) {
            val call = client.newCall(Request.Builder().url(url)
                .header("User-Agent","CampusOS/1.0 (Android; research assistant)").build())
            started(call)
            call.execute().use { response ->
                if (response.code == 429 || mode == "you" && response.code in setOf(401,403)) throw IOException("limited")
                if (response.isRedirect && mode == "read" && it < 2) {
                    val next = response.header("Location")?.let { value -> url.resolve(value) }
                    url = requireNotNull(next?.let { link -> page(link.toString()) })
                    require(url.host == target.host)
                    return@repeat
                }
                if (!response.isSuccessful) throw IOException()
                val body = response.body ?: throw IOException()
                val type = body.contentType() ?: throw IOException()
                val mime = type.type + "/" + type.subtype
                require(if (mode == "you") mime == "application/json" else mime in setOf("text/plain","text/html","application/xhtml+xml"))
                val source = body.source()
                if (body.contentLength() > MAX_BYTES || source.request(MAX_BYTES + 1L)) throw IOException("large")
                val raw = source.readString(type.charset(Charsets.UTF_8) ?: Charsets.UTF_8)
                return parse(mode, url, raw, mime == "text/plain")
            }
        }
        throw IOException()
    }

    fun parse(mode: String, u: HttpUrl, raw: String, plain: Boolean = false): List<Map<String,String>> {
        val results = linkedMapOf<String,Map<String,String>>()
        fun add(link: String, title: String, text: String) {
            val url = page(link) ?: return
            val source = url.toString()
            if (source in results || results.size >= 6) return
            fun clip(s: String, n: Int) = s.trim().take(n).trimEnd { it.isHighSurrogate() }
            val excerpt = clip(text, if (mode == "read") 14000 else 550)
            if (title.isBlank() && excerpt.isBlank()) return
            results[source] = mapOf("url" to source, "title" to clip(title, 150).ifBlank { url.host }, "text" to excerpt)
        }
        when (mode) {
            "you" -> {
                val web = JSONObject(raw).getJSONObject("results").optJSONArray("web") ?: return emptyList()
                for (i in 0 until minOf(web.length(), 10)) {
                    val row = web.optJSONObject(i) ?: continue
                    add(row.optString("url"), row.optString("title"), row.optString("description").ifBlank {
                        row.optJSONArray("snippets")?.optString(0).orEmpty()
                    })
                }
            }
            "duck" -> {
                val doc = Jsoup.parse(raw)
                for (row in doc.select(".result").take(12)) {
                    val a = row.selectFirst("a.result__a") ?: continue
                    val link = u.resolve(a.attr("href")) ?: continue
                    val dest = if (link.host in setOf("duckduckgo.com","html.duckduckgo.com")) link.queryParameter("uddg") ?: continue else link.toString()
                    add(dest, a.text(), row.selectFirst(".result__snippet")?.text().orEmpty())
                }
            }
            "read" -> {
                if (plain) add(u.toString(), u.host, raw)
                else {
                    val doc = Jsoup.parse(raw)
                    doc.select("script, style, noscript, iframe, form, nav, aside, footer, header, template, svg, [hidden], [aria-hidden=true]").remove()
                    val body = doc.selectFirst("article, main, [role=main]") ?: doc.body()
                    add(u.toString(), doc.title(), body.text())
                }
            }
        }
        return results.values.toList()
    }
}
