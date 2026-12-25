package org.campusos.campusos

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.os.SystemClock
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.WebView
import android.widget.Button
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.UUID

/** Confined to the non-exported Chaoxing process. The caller never supplies a
 * destination, script, credential or document identifier. */
internal class CxStudy(
    private val activity: Activity,
    private val web: WebView,
    private val loaded: () -> Boolean,
    private val recognize: (WebView, JSONObject, () -> Boolean, () -> Unit) -> Unit
) {
    private val mode = activity.intent.getStringExtra("cx")
    private val task = activity.intent.getStringExtra("cxTask")
    private val plan = activity.intent.getStringExtra("cxPlan")
    private var generation = 0
    private var working = false
    private var dialog: AlertDialog? = null
    private var checking = false
    private val draft = mode == "draft"
    private var begun = false
    private var readyAt = 0L

    private data class Sheet(val id: String, val address: String, val owner: String,
        val raw: String, val whenRead: Long)

    companion object {
        private var last: Sheet? = null
        private var owner: String? = null
        private var group = ""
        private val hosts = setOf("i.chaoxing.com","i.mooc.chaoxing.com","mooc1.chaoxing.com",
            "mooc1-1.chaoxing.com","mooc2-ans.chaoxing.com")
        private fun now() = SystemClock.elapsedRealtime()

        // Never pass these values to a script, Flutter, a log or storage.
        // A login hint cannot replace a fresh per-origin session check.
        private fun identity(address: String): String? = runCatching {
            val uri = Uri.parse(address)
            require(uri.scheme == "https" && uri.encodedAuthority in hosts)
            val pairs = CookieManager.getInstance().getCookie(address).orEmpty()
                .split(';').map { it.trim() }.groupBy { it.substringBefore('=') }
            fun one(key: String) = pairs[key]?.singleOrNull()?.substringAfter('=',"")?.takeIf { it.isNotBlank() }
            val user = one("_uid") ?: one("UID") ?: return null
            require(user.matches(Regex("[1-9][0-9]{0,18}")))
            val session = one("uf") ?: one("_d") ?: one("JSESSIONID") ?: return null
            require(session.length in 8..4096)
            val bytes = MessageDigest.getInstance("SHA-256").digest("$user\n$session".toByteArray())
            android.util.Base64.encodeToString(bytes,android.util.Base64.NO_WRAP)
        }.getOrNull()

        fun forget() { last = null; owner = null; group = "" }

        // Only revisit a captured, unexpired GET work view, never a submission endpoint.
        private fun reusable(address: String): Boolean = runCatching {
            val u = Uri.parse(address)
            val names = u.queryParameterNames.map { it.lowercase() }
            require(u.encodedPath.orEmpty().matches(Regex(
                "/(?:mooc-ans/)?work/(?:doHomeWorkNew|doHomeWork|answer|workAnswer|studentWork|workDetail|doWork)",
                RegexOption.IGNORE_CASE)))
            require(address.length <= 4096 && u.fragment == null &&
                names.none { it in setOf("action","submit","callback","redirect","url","returnurl","method") })
            names.any { it in setOf("workid","workanswerid","workrelationid","homeworkid") } &&
                names.any { it in setOf("courseid","classid","clazzid") }
        }.getOrDefault(false)

        fun start(intent: Intent): String? = when (intent.getStringExtra("cx")) {
            "courses" -> "https://i.mooc.chaoxing.com/space/index.shtml"
            "tasks", "sheet" -> "https://mooc1.chaoxing.com/mooc-ans/work/stu-work?ut=s"
            "draft" -> last?.takeIf {
                it.id == intent.getStringExtra("cxTask") && now()-it.whenRead in 0..900000L &&
                    reusable(it.address) && identity(it.address) == it.owner
            }?.address
            else -> null
        }
    }

    val action = Button(activity).apply {
        text = when(mode) {
            "draft" -> "核对草稿"
            "sheet" -> "读取题目"
            else -> "收录本页"
        }
        filterTouchesWhenObscured = true
        setOnClickListener { begin() }
    }

    fun cancel() {
        generation++
        dialog?.dismiss()
        dialog = null
        working = false
        if (begun) action.isEnabled = false
    }

    private fun note(text: String) = Toast.makeText(activity,text,Toast.LENGTH_LONG).show()
    private fun stop() {
        cancel()
        note(if (begun) "操作已停止。页面可能已部分更新，请在原网页逐题核对。"
            else "未能核对页面或登录状态，请在原网页检查后重试。")
    }

    private fun result(data: JSONObject) {
        if(data.toString().length > 96000) return stop()
        activity.setResult(Activity.RESULT_OK,Intent().putExtra("cxData",data.toString()))
        activity.finish()
    }

    private fun front() = !activity.isFinishing && !activity.isDestroyed && activity.hasWindowFocus() &&
        web.isAttachedToWindow && web.isShown && loaded() && web.url!=null
    private fun script(name: String) = activity.assets.open("cx-$name.js").bufferedReader().use { it.readText() }

    private fun begin() {
        if(working || !front()) return note("请等待网页加载完成")
        val address = web.url ?: return stop()
        val account = identity(address) ?: return stop()
        if(owner != account) {
            forget()
            owner = account
            group = UUID.randomUUID().toString()
        }
        val id = ++generation
        working = true
        val started = now()
        fun valid() = id==generation && front() && web.url==address &&
            identity(address)==account && now()-started in 0..120000L
        web.postDelayed({if (generation==id && working) stop()},120000)
        if(draft) {
            val saved = last?.takeIf { it.id==task && it.address==address &&
                it.owner==account && now()-it.whenRead in 0..900000L } ?: return stop()
            val choices = runCatching { JSONArray(plan ?: "") }.getOrNull() ?: return stop()
            return confirm(saved,choices,::valid)
        }
        val sheet = mode=="sheet"
        runCatching {
            web.evaluateJavascript(script(if(sheet) "sheet" else "catalog")) { raw ->
                if(id!=generation)return@evaluateJavascript
                if(!valid() || raw==null || raw.length>80000)return@evaluateJavascript stop()
                val data=runCatching { JSONObject(raw) }.getOrNull() ?: return@evaluateJavascript stop()
                if(data.optString("kind")!=(if(sheet)"sheet" else "catalog"))return@evaluateJavascript stop()
                data.put("scope",group)
                if(!sheet)return@evaluateJavascript result(data)
                last=null
                val ticket=Sheet(UUID.randomUUID().toString(),address,account,raw,now())
                recognize(web,data,::valid) {
                    if(id!=generation)return@recognize
                    if(!valid())return@recognize stop()
                    if(reusable(address) && !data.optBoolean("partial",true)) {
                        last=ticket
                        data.put("ticket",ticket.id)
                    }
                    result(data)
                }
            }
        }.onFailure { stop() }
    }

    private fun confirm(saved: Sheet, choices: JSONArray, valid: () -> Boolean) {
        val marks = linkedMapOf<Int,String>()
        val preview=runCatching {
            val page=JSONObject(saved.raw)
            val questions=page.getJSONArray("questions")
            require(choices.length() in 1..100 && !page.getBoolean("partial"))
            buildString {
                appendLine(page.getString("title"))
                for(i in 0 until choices.length()) {
                    val pair=choices.getJSONArray(i)
                    val n=pair.getInt(0)
                    val answer=pair.getString(1)
                    val q=questions.getJSONObject(n-1)
                    require(pair.length()==2 && q.getInt("number")==n && q.getBoolean("writable") &&
                        !q.getBoolean("answered") && answer.matches(Regex("[A-H]{1,8}")) &&
                        marks.put(n,answer)==null)
                    appendLine(q.getString("stem"))
                    for(c in answer)appendLine("$c  "+q.getJSONArray("options").getString(c-'A'))
                }
                append("\n请对照当前登录账号和作业。仅填写空白选项，网页可能自动保存。不会提交。")
            }
        }.getOrNull() ?: return stop()
        if(!valid())return stop()
        val prompt=AlertDialog.Builder(activity).setTitle("学习通 · 再次核对")
            .setMessage(preview).setNegativeButton("取消"){_,_->cancel()}
            .setPositiveButton("确认填写"){_,_->
                val id=generation
                web.postDelayed({
                    if(generation!=id)return@postDelayed
                    if(!valid()||last!==saved||now()-saved.whenRead !in 0..900000L)return@postDelayed stop()
                    last=null
                    begun=true
                    action.isEnabled=false
                    readyAt=now()
                    val encoded=JSONArray()
                    marks.forEach { (i,s)->encoded.put(JSONArray().put(i).put(s)) }
                    apply(saved,encoded,0,marks.values.sumOf { it.length },valid)
                },220)
            }.setOnCancelListener{cancel()}.create()
        dialog=prompt
        prompt.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        prompt.show()
        prompt.getButton(AlertDialog.BUTTON_POSITIVE).filterTouchesWhenObscured=true
    }

    private fun apply(saved: Sheet, plan: JSONArray, index: Int, total: Int, valid: () -> Boolean) {
        val id=generation
        if(!valid()||now()-readyAt !in 0..60000L)return stop()
        runCatching {
            val baseline=JSONObject.quote(saved.raw)
            val read=script("sheet")
            val step=script("draft")
            val expression="($step)(()=>($read),JSON.parse($baseline),$plan,$index,$checking)"
            web.evaluateJavascript(expression) { raw ->
                if(id!=generation)return@evaluateJavascript
                if(!valid())return@evaluateJavascript stop()
                val status=runCatching { JSONObject(raw).getString("state") }.getOrNull()
                when {
                    status=="next" && index<total && !checking -> web.postDelayed({
                        if(id==generation)apply(saved,plan,index+1,total,valid)
                    },180)
                    status=="verified" && index==total -> {
                        working=false
                        if(checking)result(JSONObject().put("kind","checked").put("count",plan.length()))
                        else {
                            note("已回读选项。请在原网页暂存，完成后点「复核选项」。")
                            action.text="复核选项"
                            action.isEnabled=true
                            action.setOnClickListener {
                                if(id!=generation||!valid())stop() else {
                                    action.isEnabled=false
                                    checking=true
                                    apply(saved,plan,total,total,valid)
                                }
                            }
                        }
                    }
                    else -> stop()
                }
            }
        }.onFailure { stop() }
    }
}
