package org.campusos.campusos

import android.webkit.CookieManager
import okhttp3.FormBody
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

// Runs only in the isolated Chaoxing process. No redirects or persistent cookie jar.
internal object Lessons {
    const val page = "https://kb.chaoxing.com/res/pc/curriculum/schedule.html"
    private const val api = "https://kb.chaoxing.com/pc/curriculum/getMyLessons"
    private val client = OkHttpClient.Builder().followRedirects(false)
        .retryOnConnectionFailure(false).callTimeout(10, TimeUnit.SECONDS).build()

    fun read(active: () -> Boolean): String {
        val jar = CookieManager.getInstance()
        val session = requireNotNull(jar.getCookie(api))
        require(Regex("""(?:^|;\s*)_uid=[1-9]\d*(?:;|$)""").containsMatchIn(session))
        val rows = JSONArray()
        var total = 1
        var first = 0L
        var week = 1
        while (week <= total) {
            check(active() && jar.getCookie(api) == session)
            val request = Request.Builder().url(api).header("Referer", page)
                .header("Cookie", session).post(FormBody.Builder().add("week", week.toString()).build()).build()
            val data = client.newCall(request).execute().use { response ->
                require(response.isSuccessful)
                val stream = response.body!!.source()
                require(!stream.request(1000001))
                val json = JSONObject(stream.readUtf8())
                require(json.getInt("result") == 1)
                json.getJSONObject("data")
            }
            val term = data.getJSONObject("curriculum")
            val date = term.optLong("firstWeekDate", term.optLong("firstWeekDateReal"))
            if (week == 1) {
                total = term.getInt("maxWeek")
                require(total in 1..32 && date > 0)
                first = date
            }
            require(first == date && term.getInt("maxWeek") == total)
            val lessons = data.getJSONArray("lessonArray")
            for (i in 0 until lessons.length()) {
                val lesson = lessons.getJSONObject(i)
                val start = lesson.getInt("beginNumber")
                fun field(key: String) = if (lesson.isNull(key)) "" else lesson.getString(key).trim()
                val row = JSONArray(listOf(field("name"), field("teacherName"), field("location"),
                    lesson.getInt("dayOfWeek"), start, start + lesson.getInt("length") - 1, week))
                require(row.toString().length <= 360 && rows.length() < 1200)
                rows.put(row)
            }
            week++
            if (week <= total) Thread.sleep(350)
        }
        check(active() && jar.getCookie(api) == session)
        return JSONArray(listOf(first, rows)).toString().also { require(it.length < 180000) }
    }
}
