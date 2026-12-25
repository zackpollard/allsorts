package org.everyfin

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo

/**
 * How long a chip can need to let go of a video. One from Realtek still refused after 6.4 seconds, and was ready after 8.4:
 * https://github.com/jellyfin/jellyfin-androidtv/issues/5908
 */
private const val LETTING_GO_MS = 8_000L

/**
 * How long to wait before each further try. There a decoder that has failed is held as well, until Android takes it away
 * after 3 seconds. So whoever tries earlier only makes that begin again.
 */
private val WAITS_MS = listOf(4_000L, 6_000L)

/** What decodes the pictures of one video after the other. */
class Chip {
    @Volatile
    private var releasedAt: Long? = null

    /** The [decoder] is the one that a video had until now. A program leaves the chip alone. */
    @OptIn(UnstableApi::class)
    fun onReleased(decoder: MediaCodecInfo?, now: Long) {
        if (decoder?.hardwareAccelerated == true) {
            releasedAt = now
        }
    }

    fun mayBeTaken(now: Long) = releasedAt?.let { now - it <= LETTING_GO_MS } == true
}

/** Tells how long to wait for a decoder that is taken, which may be by the video before. This one was opened at [openedAt]. */
class DecoderWait(private val chip: Chip, private val openedAt: Long) {
    /** Whether the chip still had to let go of the video before when this one was opened. */
    val isRightAfter get() = chip.mayBeTaken(openedAt)

    private var tries = 0
    private var isWorthIt = false

    /** Whether there will be another wait. Once a video has had one, or could have, that holds until they are used up. */
    @Synchronized
    fun mayWait(now: Long): Boolean {
        isWorthIt = isWorthIt || chip.mayBeTaken(now)
        return isWorthIt && tries < WAITS_MS.size
    }

    /** Null when waiting is of no use: no video has just let go of the chip, or it was tried often enough. */
    @Synchronized
    fun findNext(now: Long) = if (mayWait(now)) WAITS_MS[tries++] else null
}
