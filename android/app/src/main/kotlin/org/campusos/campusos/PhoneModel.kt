package org.campusos.campusos

import io.flutter.plugin.common.MethodChannel

/** No Flutter channel owns the task credential or receives model output. */
internal class PhoneModel(private var secret: String?) {
    private var abort: (() -> Unit)? = null

    fun close() {
        secret = null
        abort?.invoke()
        abort = null
    }

    fun ask(turn: PhoneTask.Turn, complete: (String?) -> Unit) {
        val key = secret ?: return
        check(abort == null)
        val input = turn.model
        val args = mapOf("provider" to input.provider, "model" to input.model,
            "account" to input.account, "body" to input.body)
        val reply = object : MethodChannel.Result {
            override fun success(result: Any?) {
                abort = null
                if (secret != null) complete(result as? String)
            }
            override fun error(code: String, message: String?, details: Any?) = success(null)
            override fun notImplemented() = success(null)
        }
        abort = ModelTransport.cancellable(args, key, reply)
    }
}
