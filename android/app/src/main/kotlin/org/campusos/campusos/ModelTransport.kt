package org.campusos.campusos

import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.URL
import javax.net.ssl.HttpsURLConnection
import android.os.Handler
import android.os.Looper
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

// Only callable from the trusted Flutter engine. No JavaScript interface.
internal object ModelTransport : ModelConsent.Sender {
    // Each worker owns one slot. Cancelling retires only that worker, so its
    // finally block cannot unlock a newer request.
    private val slots = RequestSlots()
    private val chat = mapOf(
        "deepseek" to "api.deepseek.com",
        "qwen" to "dashscope.aliyuncs.com/compatible-mode/v1",
        "bailianPlan" to "token-plan.cn-beijing.maas.aliyuncs.com/compatible-mode/v1",
        "kimi" to "api.moonshot.cn/v1",
        "zhipu" to "open.bigmodel.cn/api/paas/v4",
        "zhipuCoding" to "open.bigmodel.cn/api/coding/paas/v4",
        "siliconFlow" to "api.siliconflow.cn/v1",
        "ark" to "ark.cn-beijing.volces.com/api/v3",
        "arkCoding" to "ark.cn-beijing.volces.com/api/coding/v3",
        "arkAgent" to "ark.cn-beijing.volces.com/api/plan/v3",
        "minimax" to "api.minimax.cn/v1",
        "stepFun" to "api.stepfun.com/v1",
        "hunyuan" to "tokenhub.tencentmaas.com/v1",
        "qianfan" to "qianfan.baidubce.com/v2",
        "openRouter" to "openrouter.ai/api/v1",
        "openCodeGo" to "opencode.ai/zen/go/v1",
        "xai" to "api.x.ai/v1",
        "mistral" to "api.mistral.ai/v1",
        "groq" to "api.groq.com/openai/v1"
    )

    override fun post(args: Map<*, *>, credential: String, reply: MethodChannel.Result) {
        cancellable(args, credential, reply)
    }

    fun cancellable(
        args: Map<*, *>, credential: String, reply: MethodChannel.Result,
        worker: Boolean = false, visibleText: ((String) -> Unit)? = null
    ): () -> Unit {
        require(!worker || visibleText == null && args["mode"] == null && args["stream"] == null)
        val slot = slots.take(worker)
        if (slot == null) {
            reply.error("busy", null, null)
            return {}
        }
        val main = Handler(Looper.getMainLooper())
        val active = AtomicReference<HttpsURLConnection?>()
        val done = AtomicBoolean()
        fun complete(text: Any?) {
            if (!done.compareAndSet(false, true)) return
            if (text == null) reply.error("unavailable", null, null) else reply.success(text)
        }
        val timeout = Runnable {
            slots.release(slot)
            complete(null)
            Thread { active.get()?.disconnect() }.start()
        }
        main.postDelayed(timeout, if (visibleText != null) 180000L else 60000L)
        Thread {
            val answer = try {
                val progress: ((String) -> Unit)? = if (visibleText == null) null else { part ->
                    main.post { if (!done.get()) visibleText(part) }
                }
                request(args, credential, active, done, progress)
            } catch (_: Exception) { null }
                finally { slots.release(slot) }
            main.post {
                main.removeCallbacks(timeout)
                complete(answer)
            }
        }.start()
        return {
            main.removeCallbacks(timeout)
            if (done.compareAndSet(false, true)) {
                slots.release(slot)
                Thread { active.get()?.disconnect() }.start()
            }
        }
    }

    private fun request(
        args: Map<*, *>, credential: String, active: AtomicReference<HttpsURLConnection?>,
        done: AtomicBoolean, progress: ((String) -> Unit)?
    ): Any {
        val provider = args["provider"] as String
        require(credential.matches(Regex("[!-~]{8,1024}")))
        val body = (args["body"] as String).toByteArray()
        require(body.size in 1..65536)
        val mode = args["mode"] as? String
        require((args["stream"] == true) == (progress != null))
        if (progress != null) require(mode == null &&
            ModelGrant.Request.supportsStream(provider, args["model"] as String))
        val endpoint = when (provider) {
            "anthropic" -> "api.anthropic.com/v1/messages"
            "openai" -> if (mode == null || mode == "agent" || mode == "agentFinal")
                "api.openai.com/v1/responses" else "api.openai.com/v1/chat/completions"
            "gemini" -> {
                val model = args["model"] as String
                require(model.matches(Regex("[A-Za-z0-9][A-Za-z0-9_.-]{0,127}")))
                "generativelanguage.googleapis.com/v1beta/models/$model:generateContent"
            }
            "cloudflare" -> {
                val account = args["account"] as String
                require(account.matches(Regex("[a-fA-F0-9]{32}")))
                "api.cloudflare.com/client/v4/accounts/$account/ai/v1/chat/completions"
            }
            else -> chat.getValue(provider) + "/chat/completions"
        }
        require(!endpoint.contains(credential) && !(args["body"] as String).contains(credential))
        val conn = URL("https://$endpoint").openConnection() as HttpsURLConnection
        try {
            active.set(conn)
            require(!done.get())
            conn.instanceFollowRedirects = false
            conn.useCaches = false
            conn.connectTimeout = 10000
            conn.readTimeout = 45000
            conn.requestMethod = "POST"
            conn.doOutput = true
            conn.setFixedLengthStreamingMode(body.size)
            conn.setRequestProperty("Content-Type", "application/json")
            when (provider) {
                "anthropic" -> {
                    conn.setRequestProperty("x-api-key", credential)
                    conn.setRequestProperty("anthropic-version", "2023-06-01")
                }
                "gemini" -> conn.setRequestProperty("x-goog-api-key", credential)
                else -> conn.setRequestProperty("Authorization", "Bearer $credential")
            }
            conn.outputStream.use { require(!done.get()); it.write(body) }
            require(conn.responseCode == 200)
            if (progress != null) {
                require(conn.contentType?.substringBefore(';')?.trim()
                    .equals("text/event-stream", ignoreCase = true))
                return conn.inputStream.use {
                    readDeepSeek(it, credential, done::get, progress)
                }
            }
            val out = ByteArrayOutputStream()
            conn.inputStream.use { input ->
                val buffer = ByteArray(8192)
                while (true) {
                    require(!done.get())
                    val n = input.read(buffer)
                    if (n < 0) break
                    require(out.size() + n <= 1048576)
                    out.write(buffer, 0, n)
                }
            }
            val raw = out.toString("UTF-8")
            return when (mode) {
                null -> modelText(provider, raw, credential)
                "agent", "agentFinal" -> AgentPacket.response(provider, raw, credential, mode == "agent",
                    args["allowed"] as String)
                else -> StudyTools.response(raw, credential, mode == "plan")
            }
        } finally {
            conn.disconnect()
        }
    }
}
