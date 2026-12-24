package io.github.zackpollard.allsorts

/** A chip can need some seconds to let go of a video that is closed. One from Realtek takes three. */
private const val LETTING_GO_MS = 5_000L

/** How long to wait before each further try. */
private val WAITS_MS = listOf(1_000L, 3_000L)

/** Tells how long to wait for a decoder that is taken, which may be by the video before. That was [findClosed]. */
class DecoderWait(private val findClosed: () -> Long?) {
    private var tries = 0

    /** Null when waiting is of no use: no video has just closed, or it was tried often enough. */
    fun findNext(now: Long): Long? {
        val closed = findClosed()
        val isLettingGo = closed != null && now - closed <= LETTING_GO_MS
        return if (tries > 0 || isLettingGo) WAITS_MS.getOrNull(tries++) else null
    }
}
