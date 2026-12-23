package io.github.zackpollard.allsorts

import android.content.SharedPreferences
import android.os.Build
import androidx.annotation.OptIn
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import java.util.concurrent.ConcurrentHashMap

/**
 * Decoders of this device that take a film, show nothing of it and do not complain. Whoever watches has to wait until that is
 * noticed, so it is found out once, and again when the device has got another version of its system.
 */
class BlindDecoders(private val kept: SharedPreferences) {
    var onFound: () -> Unit = {}

    val names: Set<String> get() = kept.getStringSet(Build.FINGERPRINT, null).orEmpty()

    fun add(name: String) {
        kept.edit().clear().putStringSet(Build.FINGERPRINT, names + name).apply()
        onFound()
    }
}

/** The decoders of this device for one video, without those that have failed. */
@OptIn(UnstableApi::class)
class DecoderChoice(private val blind: BlindDecoders) : MediaCodecSelector {
    private val offered = ConcurrentHashMap<String, MediaCodecInfo>()
    private val failed: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /** Of those that the player was offered. */
    fun find(name: String?) = name?.let(offered::get)

    /** Returns false when it was left out already. */
    fun exclude(name: String) = failed.add(name)

    /** A video can also be at fault itself. But for Dolby Vision, devices are known to name decoders that never work. */
    fun remember(name: String) {
        if (find(name)?.codecMimeType == MimeTypes.VIDEO_DOLBY_VISION) {
            blind.add(name)
        }
    }

    override fun getDecoderInfos(type: String, isSecure: Boolean, isTunneled: Boolean) =
        MediaCodecSelector.DEFAULT.getDecoderInfos(type, isSecure, isTunneled)
            .filter { it.name !in failed && it.name !in blind.names }
            .onEach { offered[it.name] = it }
}
