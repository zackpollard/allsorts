package org.everyfin

import android.content.SharedPreferences
import android.os.Build
import androidx.annotation.OptIn
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import java.util.concurrent.ConcurrentHashMap

/** Whether it was asked for because of Dolby Vision. The chip itself can call that something else. */
@get:OptIn(UnstableApi::class)
val MediaCodecInfo.isForDolbyVision get() = mimeType == MimeTypes.VIDEO_DOLBY_VISION

/**
 * Decoders of this device that take a film in Dolby Vision, show nothing of it and do not complain. Whoever watches has to
 * wait until that is noticed, so it is found out once, and again when the device has got another version of its system.
 */
@OptIn(UnstableApi::class)
class BlindDecoders(private val kept: SharedPreferences) {
    var onFound: () -> Unit = {}

    private val names get() = kept.getStringSet(Build.FINGERPRINT, null).orEmpty()

    /** Some chips have one decoder for everything, and it is only blind for this. */
    operator fun contains(decoder: MediaCodecInfo) = decoder.isForDolbyVision && decoder.name in names

    /** Any other video can also be at fault itself. But for this one, devices are known to name decoders that never work. */
    fun add(decoder: MediaCodecInfo) {
        if (decoder.isForDolbyVision) {
            kept.edit().clear().putStringSet(Build.FINGERPRINT, names + decoder.name).apply()
            onFound()
        }
    }
}

/** One of the decoders of this device, asked for one video. It [claims] to play that in time when Android says so. */
@OptIn(UnstableApi::class)
class Asked(val decoder: MediaCodecInfo, claims: () -> Boolean) {
    val claims by lazy(claims)
}

/**
 * When a decoder cannot be opened, Media3 goes on to the next at once. That is right for as long as it helps. But a program that
 * takes over from the chip has to keep up with the film, or somebody waits for a picture that never comes. And as long as
 * [mayWait] says that the chip is worth another try, none takes over at all. Once one does, it is noted that the [chip] has failed.
 */
@OptIn(UnstableApi::class)
class ChipFirst(private val chip: Chip, private val mayWait: (chip: Asked, fault: Exception) -> Boolean) {
    /** The first of the chip to fail and why, which is also what Media3 says in the end. */
    @Volatile
    private var failed: Pair<Asked, Exception>? = null

    @Volatile
    private var last: Asked? = null

    /** Whether a decoder has been asked and did not answer yet. Media3 stands still for that time. */
    @Volatile
    var isOpening = false
        private set

    /** How many decoders have been opened or have refused. */
    @Volatile
    var answers = 0
        private set

    /** Who is at fault when there is no picture: the one that does not answer, or else the first that failed. */
    val failing get() = last.takeIf { isOpening } ?: failed?.first ?: last

    fun <T> open(next: Asked, make: () -> T): T {
        failed?.let { (first, fault) ->
            // Asked first, because what is worth waiting for now has to be that a moment later as well.
            if (!next.decoder.hardwareAccelerated && (mayWait(first, fault) || !next.claims)) {
                throw fault
            }
        }

        last = next
        isOpening = true
        try {
            return make().also {
                failed?.let { (first, fault) ->
                    if (!next.decoder.hardwareAccelerated && !isTaken(fault)) {
                        chip.onFailed(first.decoder)
                    }
                }
                failed = null
            }
        } catch (error: Exception) {
            giveUp(error)
            throw error
        } finally {
            // Counted first, so that whoever sees that none opens any more knows of the answer.
            answers++
            isOpening = false
        }
    }

    /** Also for what Media3 knows nothing of, such as that no picture came. */
    fun giveUp(error: Exception) {
        last?.takeIf { it.decoder.hardwareAccelerated }?.let { failed = failed ?: (it to error) }
    }
}

/** The decoders of this device for one video, without those that have failed. */
@OptIn(UnstableApi::class)
class DecoderChoice(
    private val blind: BlindDecoders,
    private val all: MediaCodecSelector = MediaCodecSelector.DEFAULT,
) : MediaCodecSelector {
    private val failed: MutableSet<Pair<String, String>> = ConcurrentHashMap.newKeySet()

    /** Whether any decoder is left out because it failed with this video. */
    val isReduced get() = failed.isNotEmpty()

    /** Returns false when it was left out already. */
    fun exclude(decoder: MediaCodecInfo) = failed.add(decoder.name to decoder.mimeType)

    override fun getDecoderInfos(type: String, isSecure: Boolean, isTunneled: Boolean) =
        all.getDecoderInfos(type, isSecure, isTunneled).filter { it.name to it.mimeType !in failed && it !in blind }
}
