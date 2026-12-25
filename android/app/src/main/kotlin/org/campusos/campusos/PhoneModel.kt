package org.campusos.campusos

import io.flutter.plugin.common.MethodChannel

/** No Flutter channel owns the task credential or receives model output. */
internal class PhoneModel(private val task: PhoneTask, private var secret: String?) {
    private var abort: (() -> Unit)? = null

    fun close() {
        task.stop()
        secret = null
        abort?.invoke()
        abort = null
    }

    fun ask(turn: PhoneTask.Turn, complete: (String?) -> Unit) {
        val key = secret ?: return
        if (abort != null || !task.dispatch(turn)) return complete(null)
        val input = turn.model
        val args = mapOf("provider" to input.provider, "model" to input.model,
            "account" to input.account, "body" to input.body)
        var finished = false
        val reply = object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (finished) return
                finished = true
                abort = null
                if (secret != null) complete(if (task.live) result as? String else null)
            }
            override fun error(code: String, message: String?, details: Any?) = success(null)
            override fun notImplemented() = success(null)
        }
        val cancel = ModelTransport.cancellable(args, key, reply)
        if (!finished) abort = cancel
    }
}
