package io.github.zackpollard.allsorts

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo

/** A chip can need some seconds to let go of a video that is closed. One from Realtek takes three. */
private const val LETTING_GO_MS = 5_000L

/** How long to wait before each further try. */
private val WAITS_MS = listOf(1_000L, 3_000L)

/** What decodes the pictures of one video after the other. */
class Chip {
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

/** Tells how long to wait for a decoder that is taken, which may be by the video before. */
class DecoderWait(private val chip: Chip) {
    private var tries = 0

    /** Null when waiting is of no use: no video has just let go of the chip, or it was tried often enough. */
    fun findNext(now: Long) = if (tries > 0 || chip.mayBeTaken(now)) WAITS_MS.getOrNull(tries++) else null
}
