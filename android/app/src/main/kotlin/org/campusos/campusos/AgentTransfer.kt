package org.campusos.campusos

/** UI-thread ownership of a single approved tool request. Retire the exact
 * slot before aborting: a delayed callback must not finish its successor. */
internal class AgentTransfer {
    private class Slot(val id: String, val reply: (Any?, String?) -> Unit) {
        var abort: (() -> Unit)? = null
        var stopped = false
    }

    private var current: Slot? = null
    val busy: Boolean get() = current != null

    fun start(
        id: String,
        reply: (Any?, String?) -> Unit,
        send: ((Any?, String?) -> Unit) -> (() -> Unit)
    ) {
        if (busy) return reply(null, "busy")
        val slot = Slot(id, reply)
        current = slot
        fun finish(value: Any?, error: String?) {
            if (current !== slot) return
            current = null
            reply(value, error)
        }
        try {
            val abort = send(::finish)
            if (slot.stopped) abort() else slot.abort = abort
        } catch (_: Exception) {
            finish(null, "unavailable")
        }
    }

    fun stop(id: Any?) {
        if (id is String && id == current?.id) cancel()
    }

    fun cancel() {
        val slot = current ?: return
        current = null
        slot.stopped = true
        try {
            slot.abort?.invoke()
        } finally {
            slot.reply(null, "stopped")
        }
    }
}
