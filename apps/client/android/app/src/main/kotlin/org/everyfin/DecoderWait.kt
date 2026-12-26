package org.everyfin

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import java.util.concurrent.ConcurrentHashMap

/**
 * How long a chip can need to let go of a video. One from Realtek still refused after 6.4 seconds, and was ready after 8.4:
 * https://github.com/jellyfin/jellyfin-androidtv/issues/5908
 */
private const val LETTING_GO_MS = 8_000L

/**
 * A decoder that does not let go is held until Android takes it away, after 3 seconds, or 3.3 for the newer kind (`ACodec.cpp`,
 * `CCodec.cpp`). So whoever tries earlier only makes that begin again.
 */
private const val TAKEN_AWAY_MS = 4_000L

/** How long to wait before each further try with a chip that is taken. */
private val WAITS_MS = listOf(TAKEN_AWAY_MS, 6_000L)

/** What a chip gets that has let go. It has just failed although it was free, so not at once, and nobody knows of a longer need. */
private const val REST_MS = 1_000L

/** What decodes the pictures of one video after the other. */
@OptIn(UnstableApi::class)
class Chip {
    @Volatile
    private var releasedAt: Long? = null

    @Volatile
    private var heldUntil = 0L

    /** With what it has failed and shown no video of the same kind since. */
    private val failed: MutableSet<Pair<String, String>> = ConcurrentHashMap.newKeySet()

    private val MediaCodecInfo.kind get() = name to mimeType

    /**
     * The [decoder] is the one that a video had until now. A program leaves the chip alone. When it [did not let go][isDone] in the
     * time that there was for it, it still has the chip.
     */
    fun onReleased(decoder: MediaCodecInfo?, now: Long, isDone: Boolean = true) {
        if (decoder?.hardwareAccelerated == true) {
            releasedAt = now
            heldUntil = if (isDone) now else now + TAKEN_AWAY_MS
        }
    }

    fun onShown(decoder: MediaCodecInfo) {
        failed -= decoder.kind
    }

    fun onFailed(decoder: MediaCodecInfo) {
        if (decoder.hardwareAccelerated) {
            failed += decoder.kind
        }
    }

    /** Whether it has shown a video of this kind since it last failed with one, or never failed. */
    fun isTrusted(decoder: MediaCodecInfo) = decoder.kind !in failed

    fun mayBeTaken(now: Long) = releasedAt?.let { now - it <= LETTING_GO_MS } == true

    /** How long to leave it alone before it is tried again. */
    fun findRest(now: Long) = maxOf(REST_MS, heldUntil - now)
}

/**
 * Tells whether a chip that fails with a video is worth another try, which is so when it may not be done with the video before.
 * This one was opened at [openedAt].
 */
@OptIn(UnstableApi::class)
class DecoderWait(private val chip: Chip, openedAt: Long, private val isGrowing: Boolean) {
    /** Whether the chip still had to let go of the video before when this one was opened. */
    val isRightAfter = chip.mayBeTaken(openedAt)

    private var tries = 0
    private var isWorthIt = false

    /** Whether there will be another wait. Once a video has had one, or could have, that holds until they are used up. */
    @Synchronized
    fun mayWait(now: Long): Boolean {
        isWorthIt = isWorthIt || chip.mayBeTaken(now)
        return isWorthIt && tries < WAITS_MS.size
    }

    /**
     * How long to wait for a decoder that is taken. Null when that is of no use: no video has just let go of the chip, or it was
     * tried often enough.
     */
    @Synchronized
    fun findNext(now: Long) = if (mayWait(now)) WAITS_MS[tries++] else null

    /**
     * Whether one more try is worth it after the chip has failed in any other way. It has to say of itself that it plays this. And the
     * app does not remember what of a video [that is still being made][isGrowing] cannot be played, so a channel would take
     * longer every time.
     */
    @Synchronized
    fun mayTryOnce(failing: Asked) = isRightAfter && !isGrowing && tries == 0 && failing.decoder.hardwareAccelerated &&
        chip.isTrusted(failing.decoder) && failing.claims

    /** Uses that try up, and all the others, so that nobody waits any longer than for one. */
    @Synchronized
    fun tryOnce(failing: Asked) = mayTryOnce(failing).also {
        chip.onFailed(failing.decoder)
        if (it) {
            tries = WAITS_MS.size
        }
    }
}
