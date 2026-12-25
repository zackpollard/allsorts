package io.github.zackpollard.everyfin

import android.content.Context
import android.hardware.display.DisplayManager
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

private val movieSound = AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build()

/** What the receiver takes right now, and nothing where there is none. */
@OptIn(UnstableApi::class)
fun findReceiver(app: Context) = Receiver {
    val taken = AudioCapabilities.getCapabilities(app, movieSound, null)
    return@Receiver { sound -> taken.isPassthroughPlaybackSupported(sound, movieSound) }
}

/** The largest first. */
private val SIZES = listOf(7680 to 4320, 4096 to 2160, 3840 to 2160, 1920 to 1080, 1280 to 720, 720 to 576)

/**
 * Asks Android what this device decodes, what it hands on to a receiver and what its screen shows, and says so again when any
 * of it changes. What it means for the app is up to `android_capabilities.dart`. Asking takes a moment, so it begins before
 * the app does, on a thread of its own.
 */
@OptIn(UnstableApi::class)
class Abilities(
    private val app: Context,
    private val front: Front,
    messenger: BinaryMessenger,
    private val blind: BlindDecoders,
    private val receiver: Receiver,
    private val isInHand: Boolean,
) {
    private val channel = MethodChannel(messenger, "client/abilities")
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("abilities").also(HandlerThread::start)
    private val worker = Handler(thread.looper)
    private val displays = app.getSystemService(DisplayManager::class.java)
    private val outputs = AudioCapabilitiesReceiver(app, { askAgain() }, movieSound, null)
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
        val outputs = app.getSystemService(AudioManager::class.java).getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        return mapOf(
            "video" to VIDEO.flatMap { type -> decodersOf(type).map(::describe) },
            "sound" to SOUND.filter { decodersOf(it).isNotEmpty() },
            "passedOn" to receiver.findTaken(),
            "hasCable" to outputs.any { isCable(it.type, it.encodings) },
            "hdr" to front.screen.findHdr(),
            "hasScreenRates" to (!isInHand && front.screen.run { mode.toScreenMode().hasOthers(findModes()) }),
        )
    }

    private fun decodersOf(type: String) =
        MediaCodecUtil.getDecoderInfos(type, false, false).filter { it !in blind }

    private fun describe(decoder: MediaCodecInfo): Map<String, Any?> {
        val sizes = SIZES.map { (width, height) -> Triple(width, height, findRate(decoder, width, height)) }
        return mapOf(
            "type" to decoder.mimeType,
            "name" to decoder.name,
            "isChip" to decoder.hardwareAccelerated,
            "profiles" to decoder.profileLevels.map { listOf(it.profile, it.level) },
            "sizes" to sizes.map { it.toList() },
            "isUprightShown" to (isInHand && isUprightShown(sizes) { width, height -> findRate(decoder, width, height) }),
        )
    }

    private fun findRate(decoder: MediaCodecInfo, width: Int, height: Int) = findRate(
        maxOf(width, height),
        isChip = decoder.hardwareAccelerated,
        takes = { decoder.isVideoSizeAndRateSupportedV21(width, height, it.toDouble()) },
        manages = { decoder.capabilities?.videoCapabilities?.getAchievableFrameRatesFor(width, height)?.lower },
    )
}
