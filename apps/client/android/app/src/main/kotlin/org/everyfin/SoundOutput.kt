package org.everyfin

import android.content.Context
import android.os.Build
import android.os.Handler
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector

/**
 * These say that they pass DTS-HD on, and then nothing is to be heard, which no app can notice. So far it is the Fire TV Stick
 * 4K Max of 2023: https://github.com/NuvioMedia/NuvioTV/issues/2786
 */
private val SILENT_WITH_DTS_HD = setOf("AFTKRT")

/** The most that plain DTS has. */
private const val DTS_CHANNELS = 6

/** As what sound is passed on. Plain DTS is inside of DTS-HD, and whoever decodes it leaves the rest alone. */
@OptIn(UnstableApi::class)
fun findPassedOn(format: Format, model: String): Format =
    if (format.sampleMimeType == MimeTypes.AUDIO_DTS_HD && model in SILENT_WITH_DTS_HD) {
        format.buildUpon()
            .setSampleMimeType(MimeTypes.AUDIO_DTS)
            .setChannelCount(minOf(format.channelCount, DTS_CHANNELS))
            .build()
    } else {
        format
    }

/** Where the sound goes: as it is to whatever takes it, such as a receiver, and else decoded. */
@OptIn(UnstableApi::class)
class SoundOutput(private val sink: AudioSink) : ForwardingAudioSink(sink) {
    /** Sound that is passed on goes at the speed and as loud as whoever gets it wants, so for anything else it is decoded. */
    @Volatile
    var isAlwaysDecoded = false

    override fun supportsFormat(format: Format) = getFormatSupport(format) != AudioSink.SINK_FORMAT_UNSUPPORTED

    override fun getFormatSupport(format: Format) =
        if (isAlwaysDecoded && format.sampleMimeType != MimeTypes.AUDIO_RAW) {
            AudioSink.SINK_FORMAT_UNSUPPORTED
        } else {
            sink.getFormatSupport(findPassedOn(format, Build.MODEL))
        }

    override fun configure(config: AudioSink.AudioSinkConfig) {
        val format = findPassedOn(config.format, Build.MODEL)
        if (format == config.format) {
            return sink.configure(config)
        }

        sink.configure(
            AudioSink.AudioSinkConfig.Builder(format)
                .setOutputChannelMapping(config.outputChannelMapping)
                .setTimeline(config.timeline)
                .setMediaPeriodId(config.mediaPeriodId)
                .build(),
        )
    }
}

/** What turns a video into pictures and sound. */
@OptIn(UnstableApi::class)
class Renderers(
    private val context: Context,
    decoders: MediaCodecSelector,
    private val frameRate: Double?,
    chip: Chip,
    mayWait: (chip: Asked, fault: Exception) -> Boolean,
) : DefaultRenderersFactory(context) {
    val sound = SoundOutput(DefaultAudioSink.Builder(context).build())
    private val chipFirst = ChipFirst(chip, mayWait)

    /** What makes the pictures. Media3 itself only tells its name, and some chips have the same one for every kind of video. */
    @Volatile
    var pictureDecoder: MediaCodecInfo? = null
        private set

    /** Who is at fault when there is no picture, also when it was never at work. */
    val failing get() = chipFirst.failing
    val isOpening get() = chipFirst.isOpening
    val answers get() = chipFirst.answers

    init {
        setMediaCodecSelector(decoders)
        setEnableDecoderFallback(true)
    }

    /** No picture came out of it, although it says that it is at work. */
    fun giveUp() = chipFirst.giveUp(IllegalStateException("No picture came out of ${failing?.decoder}"))

    override fun getCodecAdapterFactory() = MediaCodecAdapter.Factory { wanted ->
        val decoder = wanted.codecInfo
        val open = { super.getCodecAdapterFactory().createAdapter(wanted) }
        if (MimeTypes.isVideo(decoder.mimeType)) {
            chipFirst.open(Asked(decoder) { plays(decoder, wanted.format) }, open).also { pictureDecoder = decoder }
        } else {
            open()
        }
    }

    /** A program may try what it can, as long as it is fast enough. */
    private fun plays(decoder: MediaCodecInfo, video: Format) = keepsUp(video, frameRate, decoder::findSpeed) &&
        (!decoder.hardwareAccelerated || decoder.isFormatSupported(context, video))

    override fun buildAudioRenderers(
        context: Context,
        extensionRendererMode: Int,
        mediaCodecSelector: MediaCodecSelector,
        enableDecoderFallback: Boolean,
        audioSink: AudioSink,
        eventHandler: Handler,
        eventListener: AudioRendererEventListener,
        out: ArrayList<Renderer>,
    ) {
        out += object : MediaCodecAudioRenderer(
            context,
            getCodecAdapterFactory(),
            mediaCodecSelector,
            enableDecoderFallback,
            eventHandler,
            eventListener,
            sound,
        ) {
            /**
             * A receiver may take the sound again, as after the screen has changed its rate. Media3 would keep the decoder
             * and give it plain sound: https://github.com/androidx/media/issues/2258
             */
            override fun shouldReleaseCodecInsteadOfFlushing() =
                super.shouldReleaseCodecInsteadOfFlushing() || codecInputFormat?.let(sound::supportsFormat) == true
        }
    }
}

/** Whether this is sound that has to be decoded before a loudspeaker makes anything of it. */
@OptIn(UnstableApi::class)
fun isEncoded(encoding: @C.Encoding Int) = !androidx.media3.common.util.Util.isEncodingLinearPcm(encoding)
