package io.github.zackpollard.allsorts

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import java.util.concurrent.ConcurrentHashMap

/** The decoders of this device for one video, without those that have failed. */
@OptIn(UnstableApi::class)
class DecoderChoice : MediaCodecSelector {
    private val offered = ConcurrentHashMap<String, MediaCodecInfo>()
    private val failed: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /** Of those that the player was offered. */
    fun find(name: String?) = name?.let(offered::get)

    /** Returns false when it was left out already. */
    fun exclude(name: String) = failed.add(name)

    override fun getDecoderInfos(type: String, isSecure: Boolean, isTunneled: Boolean) =
        MediaCodecSelector.DEFAULT.getDecoderInfos(type, isSecure, isTunneled)
            .filter { it.name !in failed }
            .onEach { offered[it.name] = it }
}
