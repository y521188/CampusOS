package org.campusos.campusos

import java.util.zip.ZipInputStream
import javax.xml.parsers.SAXParserFactory
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler

// One worksheet with a header row. Never follow workbook links or evaluate formulas.
internal object WeekSheet {
    fun parse(bytes: ByteArray): List<List<String>> {
        val strings = "xl/sharedStrings.xml"
        val sheet = "xl/worksheets/sheet1.xml"
        val files = mutableMapOf<String, String>()
        ZipInputStream(bytes.inputStream()).use { zip ->
            var budget = 12000000
            var count = 0
            while (true) {
                val entry = zip.nextEntry ?: break
                require(++count <= 256)
                if (entry.isDirectory) continue
                val data = StudyDocumentText.read(zip)
                budget -= data.size
                require(budget >= 0)
                if (entry.name in listOf(strings, sheet)) {
                    require(data.size <= 2000000 && entry.name !in files)
                    val xml = data.decodeToString(throwOnInvalidSequence = true)
                    require("<!" !in xml && '\u0000' !in xml)
                    files[entry.name] = xml
                }
            }
        }
        val shared = mutableListOf<String>()
        val rows = mutableListOf<List<String>>()
        val factory = SAXParserFactory.newInstance().apply { isNamespaceAware = true }
        for (name in listOf(strings, sheet)) {
            val xml = files[name] ?: continue
            factory.newSAXParser().parse(InputSource(xml.reader()), object : DefaultHandler() {
                var row = mutableListOf<String>()
                var col = -1
                var type = ""
                val value = StringBuilder()
                var capture = false
                var depth = 0
                override fun startElement(uri: String, local: String, q: String, a: Attributes) {
                    require(++depth <= 40)
                    when (local) {
                        "si" -> value.clear()
                        "row" -> row = mutableListOf()
                        "c" -> {
                            val ref = a.getValue("r").takeWhile { it in 'A'..'Z' }
                            require(ref.length == 1)
                            col = ref[0] - 'A'
                            require(col >= row.size)
                            type = a.getValue("t").orEmpty()
                            value.clear()
                        }
                        "f" -> error("formula")
                        "t", "v" -> capture = true
                    }
                }
                override fun characters(ch: CharArray, start: Int, length: Int) {
                    if (capture) {
                        require(value.length + length <= 256)
                        value.append(ch, start, length)
                    }
                }
                override fun endElement(uri: String, local: String, q: String) {
                    depth--
                    when (local) {
                        "t", "v" -> capture = false
                        "si" -> {
                            require(shared.size < 10000)
                            shared.add(value.toString())
                        }
                        "c" -> {
                            while (row.size < col) row.add("")
                            row.add(if (type == "s") shared[value.toString().toInt()] else value.toString())
                        }
                        "row" -> if (row.any { it.isNotBlank() }) {
                            require(rows.size < 501)
                            rows.add(row)
                        }
                    }
                }
            })
        }
        require(sheet in files && rows.size >= 2)
        return rows
    }
}
