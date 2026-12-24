package io.github.zackpollard.allsorts

import android.app.Activity
import android.content.Context
import android.hardware.display.DisplayManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioCapabilities
import androidx.media3.exoplayer.audio.AudioCapabilitiesReceiver
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** The kinds of picture that a server may have, and that some device decodes. */
private val VIDEO = listOf(
    MimeTypes.VIDEO_H264,
    MimeTypes.VIDEO_H265,
    MimeTypes.VIDEO_AV1,
    MimeTypes.VIDEO_VP9,
    MimeTypes.VIDEO_VP8,
    MimeTypes.VIDEO_MPEG2,
    MimeTypes.VIDEO_MPEG,
    MimeTypes.VIDEO_MP4V,
    MimeTypes.VIDEO_H263,
    MimeTypes.VIDEO_VC1,
    MimeTypes.VIDEO_DOLBY_VISION,
)

/** Where sound goes that someone else decodes: a TV, a soundbar or a receiver on a cable. */
private val CABLES = setOf(
    AudioDeviceInfo.TYPE_HDMI,
    AudioDeviceInfo.TYPE_HDMI_ARC,
    AudioDeviceInfo.TYPE_HDMI_EARC,
    AudioDeviceInfo.TYPE_LINE_DIGITAL,
)

private val movieSound = AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build()

/** What the receiver takes right now, and nothing where there is none. */
@OptIn(UnstableApi::class)
fun findReceiver(context: Context) = Receiver {
    val taken = AudioCapabilities.getCapabilities(context.applicationContext, movieSound, null)
    return@Receiver { sound -> taken.isPassthroughPlaybackSupported(sound, movieSound) }
}

/** The largest first. */
private val SIZES = listOf(7680 to 4320, 4096 to 2160, 3840 to 2160, 1920 to 1080, 1280 to 720, 720 to 576)
private val RATES = listOf(120, 60, 50, 30, 24)

/** Every processor keeps up with a DVD. For anything larger Android has to say so. */
private const val SMALL_WIDTH = 720

/**
 * Asks Android what this device decodes, what it hands on to a receiver and what its screen shows, and says so again when any
 * of it changes. What it means for the app is up to `android_capabilities.dart`. Asking takes a moment, so it begins before
 * the app does, on a thread of its own.
 */
@OptIn(UnstableApi::class)
class Abilities(
    private val activity: Activity,
    messenger: BinaryMessenger,
    private val blind: BlindDecoders,
    private val receiver: Receiver,
) {
    private val channel = MethodChannel(messenger, "client/abilities")
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("abilities").also(HandlerThread::start)
    private val worker = Handler(thread.looper)
    private val displays = activity.getSystemService(DisplayManager::class.java)
    private val outputs = AudioCapabilitiesReceiver(activity.applicationContext, { askAgain() }, movieSound, null)
    private val screens = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = askAgain()

        override fun onDisplayRemoved(id: Int) = askAgain()

        override fun onDisplayChanged(id: Int) = askAgain()
    }
    private var facts = Result.failure<Map<String, Any?>>(IllegalStateException("Nothing was asked yet"))

    init {
        worker.post { facts = runCatching(::describe) }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "describe" -> worker.post { facts.fold(result::success) { result.error("failed", "$it", null) } }
                else -> result.notImplemented()
            }
        }
        outputs.register()
        displays.registerDisplayListener(screens, main)
        blind.onFound = ::askAgain
    }

    fun close() {
        channel.setMethodCallHandler(null)
        outputs.unregister()
        displays.unregisterDisplayListener(screens)
        blind.onFound = {}
        thread.quitSafely()
    }

    private fun askAgain() {
        worker.post {
            val now = runCatching(::describe)
            if (now.isSuccess && now != facts) {
                facts = now
                main.post { channel.invokeMethod("change", now.getOrThrow()) }
            }
        }
    }

    private fun describe(): Map<String, Any?> {
        val outputs = activity.getSystemService(AudioManager::class.java).getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        return mapOf(
            "video" to VIDEO.flatMap { type -> decodersOf(type).map(::describe) },
            "sound" to SOUND.filter { decodersOf(it).isNotEmpty() },
            "passedOn" to receiver.findTaken(),
            "hasCable" to outputs.any { it.type in CABLES },
            "hdr" to activity.screen.findHdr(),
        )
    }

    private fun decodersOf(type: String) =
        MediaCodecUtil.getDecoderInfos(type, false, false).filter { it !in blind }

    private fun describe(decoder: MediaCodecInfo) = mapOf(
        "type" to decoder.mimeType,
        "name" to decoder.name,
        "isChip" to decoder.hardwareAccelerated,
        "profiles" to decoder.profileLevels.map { listOf(it.profile, it.level) },
        "sizes" to SIZES.map { (width, height) -> listOf(width, height, findRate(decoder, width, height)) },
    )

    /** How many pictures of this size it decodes a second. 0 for none. */
    private fun findRate(decoder: MediaCodecInfo, width: Int, height: Int): Int {
        fun can(rate: Int) = decoder.isVideoSizeAndRateSupportedV21(width, height, rate.toDouble())
        val fastest = RATES.firstOrNull(::can) ?: return 0
        if (decoder.hardwareAccelerated || width <= SMALL_WIDTH) {
            return fastest
        }

        // A processor takes everything, and says apart from that how far it keeps up.
        val measured = decoder.capabilities?.videoCapabilities?.getAchievableFrameRatesFor(width, height)?.lower ?: return 0
        return RATES.firstOrNull { it <= minOf(measured, fastest.toDouble()) } ?: 0
    }
}
