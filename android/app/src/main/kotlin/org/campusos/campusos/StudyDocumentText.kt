package org.campusos.campusos

import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.StringReader
import java.nio.ByteBuffer
import java.util.zip.ZipInputStream
import javax.xml.parsers.SAXParserFactory
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler

/** Local text only. ZIP paths select known XML parts and never become filesystem paths. */
internal object StudyDocumentText {
    const val maxFile = 12 * 1024 * 1024
    private const val maxText = 600_000
    private const val xmlLimit = 4 * 1024 * 1024
    private val slide = Regex("""ppt/slides/slide([1-9]\d{0,5})\.xml""")
    private const val word = "word/document.xml"
    private const val deck = "ppt/presentation.xml"
    private const val rels = "ppt/_rels/presentation.xml.rels"
    class TooLarge : Exception()
    class Legacy : Exception()

    fun read(stream: InputStream, ready: () -> Boolean = { true }): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(32768)
        while (true) {
            if (Thread.interrupted()) throw InterruptedException()
            if (!ready()) continue
            val n = stream.read(buf)
            if (n == -1) break
            require(n > 0)
            if (out.size() + n > maxFile) throw TooLarge()
            out.write(buf, 0, n)
        }
        require(out.size() > 0)
        return out.toByteArray()
    }

    private fun decode(bytes: ByteArray): String {
        val charset = when {
            bytes.size >= 2 && bytes[0].toInt() == -1 && bytes[1].toInt() == -2 -> Charsets.UTF_16LE
            bytes.size >= 2 && bytes[0].toInt() == -2 && bytes[1].toInt() == -1 -> Charsets.UTF_16BE
            else -> Charsets.UTF_8
        }
        return charset.newDecoder().decode(ByteBuffer.wrap(bytes)).toString().removePrefix("\uFEFF")
    }

    fun parse(bytes: ByteArray): Pair<String, List<String>> {
        if (bytes.size > maxFile) throw TooLarge()
        require(bytes.size >= 1)
        if (bytes.size > 3 && bytes[0].toInt() == -48 && bytes[1].toInt() == -49) throw Legacy()
        if (bytes.size >= 4 && bytes[0] == 80.toByte() && bytes[1] == 75.toByte() &&
            bytes[2].toInt() == 3 && bytes[3].toInt() == 4) return office(bytes)
        if (bytes.size > maxText * 4) throw TooLarge()
        val text = decode(bytes)
        require(text.none { it.isISOControl() && it !in "\r\n\t" })
        return "TXT" to pages(text)
    }

    private fun pages(raw: String): List<String> {
        if (raw.length > maxText) throw TooLarge()
        val text = raw.replace("\r\n", "\n").replace('\r','\n')
        val pages = mutableListOf<String>()
        var start = 0
        while (start < text.length) {
            var end = minOf(start + 5000, text.length)
            if (end < text.length) {
                val line = text.lastIndexOf('\n', end - 1)
                if (line >= end - 1600) end = line + 1
                if (text[end - 1].isHighSurrogate()) end--
            }
            val part = text.substring(start, end).trim()
            if (part.isNotEmpty()) pages.add(part)
            start = end
        }
        require(pages.isNotEmpty())
        return pages
    }

    private fun office(bytes: ByteArray): Pair<String, List<String>> {
        val slides = sortedMapOf<Int, String>()
        val ids = mutableListOf<String>()
        val paths = mutableMapOf<String, Int>()
        val seen = mutableSetOf<String>()
        var document: String? = null
        var expanded = 0
        var chars = 0
        val buf = ByteArray(32768)
        ZipInputStream(bytes.inputStream()).use { zip ->
            while (true) {
                val name = (zip.nextEntry ?: break).name
                if (seen.size >= 4096 || name.length > 512) throw TooLarge()
                require(seen.add(name))
                val number = slide.matchEntire(name)?.groupValues?.get(1)?.toInt()
                val part = if (number != null || name == word || name == deck || name == rels)
                    ByteArrayOutputStream() else null
                // Charge even skipped entries against the inflated-byte budget.
                while (true) {
                    if (Thread.interrupted()) throw InterruptedException()
                    val n = zip.read(buf)
                    if (n < 0) break
                    require(n > 0)
                    expanded += n
                    if (expanded > 36 * 1024 * 1024 ||
                        (part != null && part.size() + n > xmlLimit)) throw TooLarge()
                    part?.write(buf, 0, n)
                }
                if (part == null) continue
                val body = xml(decode(part.toByteArray()), name, ids, paths)
                chars += body.length
                if (chars > maxText) throw TooLarge()
                if (name == word) document = body
                if (number != null) slides[number] = body
            }
        }
        if (document != null) {
            require(slides.isEmpty())
            return "DOCX" to pages(requireNotNull(document))
        }
        require(slides.isNotEmpty() && ids.isNotEmpty() && ids.size <= 1000)
        val order = ids.map { paths.getValue(it) }
        require(order.distinct().size == order.size)
        return "PPTX" to order.map { slides.getValue(it) }
    }

    private fun xml(
        xml: String, part: String, ids: MutableList<String>, paths: MutableMap<String, Int>
    ): String {
        // The parser receives the very same decoded string checked here (no encoding re-sniff).
        require(!xml.contains("<!DOCTYPE", true) && !xml.contains("<!ENTITY", true))
        val out = StringBuilder()
        val parser = SAXParserFactory.newInstance().newSAXParser()
        parser.parse(InputSource(StringReader(xml)), object : DefaultHandler() {
            var depth = 0
            var hidden = 0
            var writing = false
            override fun resolveEntity(publicId: String?, systemId: String?): InputSource =
                throw IllegalArgumentException()
            override fun startElement(uri: String?, local: String?, q: String, a: Attributes) {
                if (++depth > 100 || a.length > 128) throw TooLarge()
                if (Thread.currentThread().isInterrupted) throw InterruptedException()
                val tag = q.substringAfter(':')
                if (part == deck && tag == "sldId") {
                    require(ids.size < 1000)
                    ids.add(requireNotNull(a.getValue("r:id")))
                }
                if (part == rels && tag == "Relationship" && a.getValue("TargetMode") != "External") {
                    val target = a.getValue("Target").orEmpty()
                    val path = if (target.startsWith('/')) target.drop(1) else "ppt/$target"
                    val number = slide.matchEntire(path)?.groupValues?.get(1)?.toInt()
                    if (number != null) paths[requireNotNull(a.getValue("Id"))] = number
                }
                if (tag in listOf("del", "moveFrom", "AlternateContent")) hidden++
                if (hidden != 0) return
                if (tag == "t") writing = true
                if (tag == "tab") out.append('\t')
                if (tag == "br") out.append('\n')
            }
            override fun characters(ch: CharArray, start: Int, length: Int) {
                if (writing && hidden == 0) out.append(ch, start, length)
                if (out.length > maxText) throw TooLarge()
            }
            override fun endElement(uri: String?, local: String?, q: String) {
                val tag = q.substringAfter(':')
                if (tag == "t") writing = false
                if (tag == "p" && hidden == 0) out.append('\n')
                if (tag in listOf("del", "moveFrom", "AlternateContent")) hidden--
                depth--
            }
        })
        return out.toString().trim()
    }
}
