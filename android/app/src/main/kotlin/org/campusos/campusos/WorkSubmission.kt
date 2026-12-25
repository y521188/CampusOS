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

    // The verified target must come from a trusted platform-specific session check,
    // never from DOM fields, a model proposal or a page-list identifier.
    data class Target(val account: String, val course: String, val work: String, val action: String)

    // No production port is registered until that platform has a verified
    // write contract. A port must atomically check identity, expiry and
    // assignment state, and dispatch only the immutable approved answers.
    interface VerifiedPort {
        fun current(): Target?
        fun sendIfCurrent(target: Target, approved: Preview, expiresAtElapsedMs: Long): Result
    }

    private class Pending(val view: WebView, val url: String, val preview: Preview,
                          val proof: String, val deadline: Long, val target: Target, val port: VerifiedPort)
    private var pending: Pending? = null
    private var generation = 0L
    // A new preview or a refreshed URL must not replay a request whose outcome
    // is unknown. One gate belongs to one platform browser instance.
    private data class WorkKey(val account: String, val course: String, val work: String)
    private val attempted = mutableSetOf<WorkKey>()
    private fun Target.key() = WorkKey(account, course, work)
    private val main = Handler(Looper.getMainLooper())

    fun invalidate() {
        generation++
        pending = null
    }

    private fun ready(view: WebView, url: String): Boolean =
        view === active() && view.isAttachedToWindow && view.isShown &&
            view.hasWindowFocus() && view.url == url && allowed(url)

    fun prepare(port: VerifiedPort?, done: (Preview?) -> Unit) {
        check(Looper.myLooper() == Looper.getMainLooper())
        invalidate()
        val view = active()
        val url = view?.url
        if (port == null || view == null || url == null || !ready(view, url)) return done(null)
        val revision = generation
        val target = runCatching { port.current() }.getOrNull() ?: return done(null)
        if (target.key() in attempted || !allowed(target.action)) return done(null)
        evaluate(view) { response ->
            val ticket = try {
                require(response?.optString("state") == "preview")
                val proof = response!!.getString("snapshot")
                val record = JSONObject(proof)
                require(record.getString("campus") == profile && revision == generation && ready(view, url) &&
                    record.getString("action") == target.action)
                val ids = record.getJSONArray("ids")
                val rows = record.getJSONArray("answers")
                val answers = (0 until rows.length()).map {
                    val pair = rows.getJSONArray(it)
                    pair.getString(0) to pair.getString(1)
                }
                require(answers.size in 1..25)
                val preview = Preview(profile, record.getString("title"), ids.getString(0),
                    ids.getString(1), ids.getString(2), java.util.Collections.unmodifiableList(answers))
                require(target.account == preview.account && target.course == preview.course &&
                    target.work == preview.work)
                Pending(view, url, preview, proof, SystemClock.elapsedRealtime() + 60000, target, port)
            } catch (_: Exception) { null }
            if (revision == generation) pending = ticket
            done(ticket?.preview)
        }
    }

    fun confirm(approved: Preview, done: (Result) -> Unit) {
        check(Looper.myLooper() == Looper.getMainLooper())
        val ticket = pending
        // A duplicate tap must not invalidate another in-flight check or a newer preview.
        if (ticket == null || ticket.preview !== approved) return done(Result.BLOCKED)
        invalidate()
        if (ticket.target.key() in attempted ||
            SystemClock.elapsedRealtime() >= ticket.deadline || !ready(ticket.view, ticket.url)) {
            return done(Result.BLOCKED)
        }
        val revision = generation
        evaluate(ticket.view) { current ->
            if (current?.optString("state") != "preview" ||
                current.optString("snapshot") != ticket.proof ||
                runCatching { ticket.port.current() }.getOrNull() != ticket.target ||
                generation != revision || !ready(ticket.view, ticket.url) ||
                SystemClock.elapsedRealtime() >= ticket.deadline || !attempted.add(ticket.target.key())) {
                done(Result.BLOCKED)
            } else {
                val status = try {
                    ticket.port.sendIfCurrent(ticket.target, approved, ticket.deadline)
                } catch (_: Exception) { Result.UNKNOWN }
                done(status)
            }
        }
    }

    private fun evaluate(view: WebView, done: (JSONObject?) -> Unit) {
        var finished = false
        val timeout = Runnable { finished = true; done(null) }
        main.postDelayed(timeout, 3000)
        try {
            val js = view.context.assets.open("confirm-work.js").bufferedReader().use { it.readText() }
            view.evaluateJavascript(js) { raw ->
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
