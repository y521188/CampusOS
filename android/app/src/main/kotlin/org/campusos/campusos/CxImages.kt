package org.campusos.campusos

import android.graphics.BitmapFactory
import android.util.Base64
import android.webkit.WebView
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import org.json.JSONObject

/** Local, bounded OCR. Never follow a URL or forward original pixels. */
internal object CxImages {
    fun recognize(web: WebView, sheet: JSONObject, current: () -> Boolean, done: () -> Unit) {
        val questions=sheet.optJSONArray("questions") ?: return done()
        val work=ArrayDeque<Pair<JSONObject,Int>>()
        for (i in 0 until minOf(100,questions.length())) {
            val row=questions.optJSONObject(i) ?: continue
            repeat(row.optInt("images").coerceIn(0, 12-work.size)) { work.add(row to it) }
        }
        if(work.isEmpty())return done()
        val reader=runCatching {
            TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
        }.getOrNull() ?: return done()
        var remaining=10000
        var closed=false
        val end=Runnable {
            if(!closed){
                closed=true
                reader.close()
                done()
            }
        }
        web.postDelayed(end,30000)
        fun next() {
            if(closed)return
            if(!current() || work.isEmpty() || remaining<=0)return end.run()
            val (row,index)=work.removeFirst()
            val n=row.optInt("number")
            if(n !in 1..100)return end.run()
            val js=runCatching {
                web.context.assets.open("cx-image.js").bufferedReader().use { it.readText() }
            }.getOrNull() ?: return end.run()
            web.evaluateJavascript("($js)($n,$index)") { value ->
                if(closed || !current())return@evaluateJavascript end.run()
                val bmp=runCatching {
                    require(value!=null && value.length in 6..400002 && value.startsWith('"') && value.endsWith('"'))
                    val data=Base64.decode(value.substring(1,value.length-1).replace("\\/","/"),Base64.NO_WRAP)
                    val opt=BitmapFactory.Options().apply { inJustDecodeBounds=true }
                    BitmapFactory.decodeByteArray(data,0,data.size,opt)
                    require(opt.outWidth in 1..1080 && opt.outHeight in 1..1080 && opt.outMimeType=="image/jpeg")
                    BitmapFactory.decodeByteArray(data,0,data.size)
                }.getOrNull() ?: return@evaluateJavascript next()
                try {
                    reader.process(InputImage.fromBitmap(bmp,0)).addOnCompleteListener { result ->
                        bmp.recycle()
                        if(!closed && current() && result.isSuccessful) {
                            val text=result.result.text.trim()
                            if(text.length in 1..minOf(remaining,1200) &&
                                !Regex("""https?:|@|cookie|token|bearer|密码|验证码|密钥|学号|身份证|账号|姓名|sk-|\d{11}|\p{Cf}""",
                                    RegexOption.IGNORE_CASE).containsMatchIn(text)) {
                                row.put("ocr",row.optString("ocr","")+"图 "+(index+1)+"  "+text+"\n")
                                remaining-=text.length
                            }
                        }
                        next()
                    }
                } catch(_:Exception) {
                    bmp.recycle()
                    next()
                }
            }
        }
        next()
    }
}
