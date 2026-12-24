package io.github.zackpollard.allsorts

import android.media.AudioDeviceInfo
import android.media.AudioFormat
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import java.util.concurrent.ConcurrentHashMap

/** The kinds of sound that a server may have, and that some device or receiver decodes. */
val SOUND = listOf(
    MimeTypes.AUDIO_AAC,
    MimeTypes.AUDIO_AC3,
    MimeTypes.AUDIO_E_AC3,
    MimeTypes.AUDIO_AC4,
    MimeTypes.AUDIO_DTS,
    MimeTypes.AUDIO_TRUEHD,
    MimeTypes.AUDIO_MPEG,
    MimeTypes.AUDIO_MPEG_L2,
    MimeTypes.AUDIO_FLAC,
    MimeTypes.AUDIO_ALAC,
    MimeTypes.AUDIO_OPUS,
    MimeTypes.AUDIO_VORBIS,
)

private val CHANNELS = listOf(8, 6, 2)
private const val SAMPLE_RATE = 48_000

/**
 * Whether sound goes out here to someone else who decodes it: a TV, a soundbar or a receiver. A TV may name its optical socket
 * with nothing in there, and then DTS would be heard nowhere. So that one counts only when it names DTS as well.
 */
fun isCable(output: Int, encodings: IntArray) = when (output) {
    AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC, AudioDeviceInfo.TYPE_HDMI_EARC -> true
    AudioDeviceInfo.TYPE_LINE_DIGITAL -> AudioFormat.ENCODING_DTS in encodings
    else -> false
}

/**
 * Whatever gets sound as it is and decodes it: a soundbar, a receiver, or the TV that a box is connected to. It is gone for
 * a moment whenever the screen changes its rate or begins with HDR, because that takes the same cable. [ask] finds out what
 * sound can go there right now.
 */
@OptIn(UnstableApi::class)
class Receiver(private val ask: () -> (Format) -> Boolean) {
    private val known: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /** The most channels of each kind of sound that it takes. */
    fun findTaken(): Map<String, Int> {
        val takes = ask()
        fun takes(type: String, channels: Int) =
            takes(Format.Builder().setSampleMimeType(type).setSampleRate(SAMPLE_RATE).setChannelCount(channels).build())
        return SOUND.mapNotNull { type -> CHANNELS.firstOrNull { takes(type, it) }?.let { type to it } }.toMap()
            .also { known += it.keys }
    }

    /** Whether it has ever taken such sound. Some kinds of it go by a longer name, such as audio/eac3-joc. */
    fun knows(sound: Format) = known.any(sound.sampleMimeType.orEmpty()::startsWith)
}
