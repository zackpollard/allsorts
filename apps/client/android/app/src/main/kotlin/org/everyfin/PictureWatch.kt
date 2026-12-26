package org.everyfin

/** Longer than any decoder takes to get from one place that it can start at to the next. */
private const val NO_PICTURE_MS = 6_000L

/**
 * How long a chip has when it is tried again. What it needs is there before this begins, and one that works has a picture within a
 * second. Whoever watches has waited for the first try already.
 */
private const val SECOND_TRY_MS = 3_000L

/** Slides that somebody made a video of stay for long. */
private const val SLIDES = 3

/** How long to wait for the next picture of a video with so many a second. */
fun choosePatienceMs(rate: Double?, isSecondTry: Boolean = false) = when {
    isSecondTry -> SECOND_TRY_MS
    rate == null || rate <= 0 -> NO_PICTURE_MS
    else -> maxOf(NO_PICTURE_MS, (SLIDES * 1_000 / rate).toLong())
}

/** Notices when no picture comes although it should. Some decoders stay silent about what they cannot decode. */
class PictureWatch(private val findPatienceMs: () -> Long) {
    private var last = 0 to 0
    private var since: Long? = null

    /**
     * [pictures] is how many have come so far, and [isDue] whether another one should. Media3 opens one decoder after the other until
     * one works, and each can take seconds. So the wait begins anew with every one of their [answers].
     */
    fun isStuck(now: Long, pictures: Int, answers: Int, isDue: Boolean): Boolean {
        val from = since
        val next = pictures to answers
        if (!isDue || next != last || from == null) {
            last = next
            since = if (isDue) now else null
            return false
        }

        return now - from >= findPatienceMs()
    }

    fun reset() {
        since = null
    }
}
