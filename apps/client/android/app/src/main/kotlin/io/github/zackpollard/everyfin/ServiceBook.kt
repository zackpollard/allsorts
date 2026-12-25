package io.github.zackpollard.everyfin

/** How often each service is asked about again. Android says nothing by itself when one moves to another address. */
private const val RENEW_MS = 10_000L

/** What has not been answered by then does not hold up the others. */
private const val PATIENCE_MS = 2_000L

/** No home has more. Somebody who makes them up must not fill the memory. */
private const val MOST_SERVICES = 200

/** What is known about a service at home. */
data class ServiceNotice(val addresses: List<String>, val port: Int, val texts: Map<String, String>)

/**
 * Asks about each service that was found, one after the other, and [tell]s what is known about all of them whenever that
 * changes. No answer comes any more once it [takeBack]s a question.
 */
class ServiceBook<S>(
    private val ask: (name: String, service: S) -> Unit,
    private val takeBack: (name: String) -> Unit,
    private val later: (delay: Long, work: () -> Unit) -> Unit,
    private val tell: (Collection<ServiceNotice>) -> Unit,
) {
    private val there = LinkedHashMap<String, S>()
    private val notices = LinkedHashMap<String, ServiceNotice>()
    private val waiting = LinkedHashSet<String>()

    /** An answer about these may still come, and also counts when it is late. */
    private val open = HashSet<String>()

    /** The last question about these led to nothing. */
    private val silent = HashSet<String>()
    private var asked: String? = null
    private var questions = 0

    init {
        later(RENEW_MS, ::renew)
    }

    fun report() = tell(notices.values)

    fun find(name: String, service: S) {
        if (there.size == MOST_SERVICES && name !in there) {
            return
        }

        there[name] = service
        waiting += name
        askNext()
    }

    fun lose(name: String) {
        there -= name
        waiting -= name
        if (notices.remove(name) != null) {
            report()
        }
    }

    /** Without a [notice] when Android does not know. */
    fun answer(name: String, notice: ServiceNotice?) {
        open -= name
        if (notice == null) {
            silent += name
        } else {
            silent -= name
            if (name in there && notices.put(name, notice) != notice) {
                report()
            }
        }
        if (name == asked) {
            asked = null
            askNext()
        }
    }

    /** Whoever could not be reached the last time is gone. Questions that are open since then are asked anew. */
    private fun renew() {
        if (notices.keys.removeAll(silent)) {
            report()
        }
        (open - setOfNotNull(asked)).forEach(::giveUp)
        waiting += there.keys - open
        askNext()
        later(RENEW_MS, ::renew)
    }

    /** Whoever did not answer the last time has to wait for all others. */
    private fun askNext() {
        val name = waiting.firstOrNull { it !in silent } ?: waiting.firstOrNull()
        if (asked != null || name == null) {
            return
        }

        waiting -= name
        if (name in open) {
            giveUp(name)
        }
        asked = name
        open += name
        val question = ++questions
        later(PATIENCE_MS) {
            if (question == questions && asked != null) {
                asked = null
                silent += name
                askNext()
            }
        }
        ask(name, there.getValue(name))
    }

    private fun giveUp(name: String) {
        open -= name
        takeBack(name)
    }
}
