package org.campusos.campusos

import java.util.concurrent.Executor
import java.util.concurrent.RejectedExecutionException

/** Each bind owns its callbacks. Only the worker reads the volatile flag off the main thread. */
internal class ChatArchiveSession(private val worker: Executor, private val main: Executor) {
    @Volatile private var closed = false
    private val pending = mutableSetOf<(Map<String, Any>?) -> Unit>()

    fun checkOpen() = check(!closed)

    fun submit(task: () -> Map<String, Any>, reply: (Map<String, Any>?) -> Unit) {
        if (closed) return reply(null)
        pending.add(reply)
        try {
            worker.execute {
                val result = try {
                    checkOpen()
                    task()
                } catch (_: Exception) { null }
                main.execute { if (pending.remove(reply)) reply(result) }
            }
        } catch (e: RejectedExecutionException) {
            pending.remove(reply)
            throw e
        }
    }

    fun close() {
        closed = true
        val cancelled = pending.toList()
        pending.clear()
        cancelled.forEach { it(null) }
    }
}
