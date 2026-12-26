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

/**
 * When a decoder cannot be opened, Media3 goes on to the next at once. That is right for as long as it helps. But a program that
 * takes over from the chip has to keep up with the film, or somebody waits for a picture that never comes. And while the chip is
 * only busy and [mayWait] says that it is worth waiting for, none takes over at all.
 */
@OptIn(UnstableApi::class)
class ChipFirst(private val mayWait: () -> Boolean) {
    /** Why the chip does not do it, which is also what Media3 says in the end. */
    private var failure: Exception? = null

    fun <T> open(decoder: MediaCodecInfo, keepsUp: () -> Boolean, make: () -> T): T {
        failure?.let {
            // Asked first, because what is worth waiting for now has to be that a moment later as well.
            if (!decoder.hardwareAccelerated && (isTaken(it) && mayWait() || !keepsUp())) {
                throw it
            }
        }

        try {
            return make().also { failure = null }
        } catch (error: Exception) {
            noteFailure(decoder, error)
            throw error
        }
    }

    /** Also one that Media3 knows nothing of, such as that no picture came. */
    fun noteFailure(decoder: MediaCodecInfo, error: Exception) {
        if (decoder.hardwareAccelerated) {
            failure = failure ?: error
        }
    }
}

/** The decoders of this device for one video, without those that have failed. */
@OptIn(UnstableApi::class)
class DecoderChoice(
    private val blind: BlindDecoders,
    private val all: MediaCodecSelector = MediaCodecSelector.DEFAULT,
) : MediaCodecSelector {
    private val failed: MutableSet<Pair<String, String>> = ConcurrentHashMap.newKeySet()

    /** Returns false when it was left out already. */
    fun exclude(decoder: MediaCodecInfo) = failed.add(decoder.name to decoder.mimeType)

    override fun getDecoderInfos(type: String, isSecure: Boolean, isTunneled: Boolean) =
        all.getDecoderInfos(type, isSecure, isTunneled).filter { it.name to it.mimeType !in failed && it !in blind }
}
