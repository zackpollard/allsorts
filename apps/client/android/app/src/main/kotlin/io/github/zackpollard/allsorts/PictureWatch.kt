package io.github.zackpollard.allsorts

/** Notices when no picture comes although it should. Some decoders stay silent about what they cannot decode. */
class PictureWatch(private val patienceMs: Long) {
    private var last = 0
    private var since: Long? = null

    /** [pictures] is how many have come so far, and [isDue] whether another one should. */
    fun isStuck(now: Long, pictures: Int, isDue: Boolean): Boolean {
        val from = since
        if (!isDue || pictures != last || from == null) {
            last = pictures
            since = if (isDue) now else null
            return false
        }

        return now - from >= patienceMs
    }

    fun reset() {
        since = null
    }
}
