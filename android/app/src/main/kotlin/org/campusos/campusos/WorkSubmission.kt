package org.campusos.campusos

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.webkit.WebView
import org.json.JSONObject

/**
 * Native backend for one active, isolated browser. Never attach to Javascript
 * or model tools. Only a trusted user confirmation handler may call confirm.
 */
internal class WorkSubmission(
    private val profile: String,
    private val active: () -> WebView?,
    private val allowed: (String) -> Boolean
) {
    class Preview internal constructor(
        val campus: String, val title: String, val account: String, val course: String,
        val work: String, val answers: List<Pair<String, String>>
    )
    enum class Result { BLOCKED, REQUESTED, UNKNOWN }

    private class Pending(val view: WebView, val url: String, val preview: Preview,
                          val proof: String, val deadline: Long)
    private var pending: Pending? = null
    private var generation = 0L
    private var dispatched = false
    private val main = Handler(Looper.getMainLooper())

    fun invalidate() {
        generation++
        pending = null
    }

    private fun ready(view: WebView, url: String): Boolean =
        view === active() && view.isAttachedToWindow && view.isShown &&
            view.hasWindowFocus() && view.url == url && allowed(url)

    fun prepare(done: (Preview?) -> Unit) {
        check(Looper.myLooper() == Looper.getMainLooper())
        invalidate()
        val view = active()
        val url = view?.url
        if (dispatched || view == null || url == null || !ready(view, url)) return done(null)
        val revision = generation
        evaluate(view, "null") { response ->
            val ticket = try {
                require(response?.optString("state") == "preview")
                val proof = response!!.getString("snapshot")
                val record = JSONObject(proof)
                require(record.getString("campus") == profile && revision == generation && ready(view, url))
                val ids = record.getJSONArray("ids")
                val rows = record.getJSONArray("answers")
                val answers = (0 until rows.length()).map {
                    val pair = rows.getJSONArray(it)
                    pair.getString(0) to pair.getString(1)
                }
                require(answers.size in 1..25)
                val preview = Preview(profile, record.getString("title"), ids.getString(0),
                    ids.getString(1), ids.getString(2), java.util.Collections.unmodifiableList(answers))
                Pending(view, url, preview, proof, SystemClock.elapsedRealtime() + 60000)
            } catch (_: Exception) { null }
            if (revision == generation) pending = ticket
            done(ticket?.preview)
        }
    }

    fun confirm(approved: Preview, done: (Result) -> Unit) {
        check(Looper.myLooper() == Looper.getMainLooper())
        val ticket = pending
        invalidate() // consume even when validation fails
        if (ticket == null || dispatched || ticket.preview !== approved ||
            SystemClock.elapsedRealtime() >= ticket.deadline || !ready(ticket.view, ticket.url)) {
            return done(Result.BLOCKED)
        }
        dispatched = true // no retry in this session, even on timeout
        evaluate(ticket.view, JSONObject.quote(ticket.proof)) { result ->
            done(when (result?.optString("state")) {
                "requested" -> Result.REQUESTED
                "unsupported" -> Result.BLOCKED
                else -> Result.UNKNOWN
            })
        }
    }

    private fun evaluate(view: WebView, argument: String, done: (JSONObject?) -> Unit) {
        var finished = false
        val timeout = Runnable { finished = true; done(null) }
        main.postDelayed(timeout, 3000)
        try {
            val js = view.context.assets.open("confirm-work.js").bufferedReader().use { it.readText() }
            view.evaluateJavascript("$js\n($argument)") { raw ->
                if (!finished) {
                    finished = true
                    main.removeCallbacks(timeout)
                    val parsed = try {
                        if (raw == null || raw.length > 32768) null else JSONObject(raw)
                    } catch (_: Exception) { null }
                    done(parsed)
                }
            }
        } catch (_: Exception) {
            main.removeCallbacks(timeout)
            if (!finished) { finished = true; done(null) }
        }
    }
}
