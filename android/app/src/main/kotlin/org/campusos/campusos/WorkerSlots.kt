package org.campusos.campusos

/** Only ordinary approved text requests in this lane may overlap. A cancelled
 * worker cannot release a replacement's slot after returning from the network. */
internal class RequestSlots {
    private val live = mutableSetOf<Any>()
    private var shared = false

    @Synchronized fun take(worker: Boolean): Any? {
        if (live.size >= 3 || live.isNotEmpty() && !(shared && worker)) return null
        shared = worker
        return Any().also { live.add(it) }
    }

    @Synchronized fun release(slot: Any) { live.remove(slot) }
}

/** UI thread only. One short-lived pending grant, up to three independently
 * dispatched requests. Stopping a receipt cannot affect any sibling. */
internal class WorkerSlots(now: () -> Long) {
    private val grant = ModelGrant(now)
    private var pending: Pair<String, ModelGrant.Request>? = null
    private val active = mutableMapOf<String, AgentTransfer>()
    val pendingGrant get() = pending != null
    val busy get() = active.isNotEmpty()

    private fun sameModel(a: ModelGrant.Request, b: ModelGrant.Request) =
        a.provider == b.provider && a.model == b.model &&
            a.account == b.account && a.effort == b.effort
    private var owner: ModelGrant.Request? = null

    fun accepts(r: ModelGrant.Request) =
        !r.stream && active.size < 3 && owner?.let { sameModel(it, r) } != false

    fun approve(r: ModelGrant.Request, secret: String): String? {
        revoke()
        if (!accepts(r)) return null
        return grant.approve(r, secret)?.also { pending = it to r }
    }

    fun revoke() {
        pending = null
        grant.revoke()
    }

    fun stop(id: Any?) {
        if (id !is String) return
        if (pending?.first == id) revoke()
        active[id]?.stop(id)
    }

    fun cancel() {
        revoke()
        active.values.toList().forEach { it.cancel() }
    }

    fun send(
        fields: Map<*, *>,
        reply: (Any?, String?) -> Unit,
        start: (Map<*, *>, String, (Any?, String?) -> Unit) -> (() -> Unit)
    ) {
        val ticket = pending
        if (ticket == null || fields["key"] != ticket.first) return reply(null, "denied")
        pending = null
        val (id, r) = ticket
        val expected = mutableMapOf("provider" to r.provider, "model" to r.model,
            "account" to r.account, "question" to r.question, "key" to id)
        r.effort?.let { expected["effort"] = it }
        if (!accepts(r) || fields != expected) {
            revoke()
            return reply(null, "denied")
        }
        expected.remove("question")
        expected["body"] = r.body
        val issued = grant.dispatch(expected) { verified, secret ->
            val transfer = AgentTransfer()
            owner = r
            active[id] = transfer
            transfer.start(id, { value, error ->
                active.remove(id)
                if (!busy) owner = null
                reply(value, error)
            }) { finish -> start(verified, secret, finish) }
        }
        if (!issued) reply(null, "denied")
    }
}
