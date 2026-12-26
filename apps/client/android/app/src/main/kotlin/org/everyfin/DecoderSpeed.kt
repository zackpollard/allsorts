package org.everyfin

import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo

private val RATES = listOf(120, 60, 50, 30, 24)

/** Every processor keeps up with a DVD. For anything larger Android has to say so. */
private const val SMALL_WIDTH = 720

/** A rate that is written down as 24 can be a little more. */
private const val NEARLY = 0.1

/**
 * How fast a decoder is with pictures of one size, by what Android says of it. A processor [takes] everything, and says apart
 * from that how many a second it manages.
 *
 * Makers write down speeds for sizes that the same decoder does not take, and Android throws when it is asked about one of
 * those. Then it is this one size that cannot be decoded, and nothing is said of any other.
 */
class DecoderSpeed(width: Int, isChip: Boolean, private val takes: (rate: Double) -> Boolean, findManaged: () -> Double?) {
    private val managed by lazy { if (isChip || width <= SMALL_WIDTH) Double.POSITIVE_INFINITY else findManaged() ?: 0.0 }

    /** The fastest of the usual rates that it reaches. 0 for none. */
    val best get() = RATES.firstOrNull { reaches(it.toDouble()) } ?: 0

    fun reaches(rate: Double) = runCatching { takes(rate) && managed >= rate }.getOrDefault(false)
}

@OptIn(UnstableApi::class)
fun MediaCodecInfo.findSpeed(width: Int, height: Int) = DecoderSpeed(
    maxOf(width, height),
    isChip = hardwareAccelerated,
    takes = { isVideoSizeAndRateSupportedV21(width, height, it) },
    findManaged = { capabilities?.videoCapabilities?.getAchievableFrameRatesFor(width, height)?.lower },
)

/** Whether it decodes this video in time, as far as anybody can tell. The server may know its [rate] where Media3 does not. */
@OptIn(UnstableApi::class)
fun keepsUp(video: Format, rate: Double?, findSpeed: (width: Int, height: Int) -> DecoderSpeed): Boolean {
    if (video.width <= 0 || video.height <= 0) {
        return true
    }

    val pictures = listOfNotNull(rate, video.frameRate.toDouble()).firstOrNull { it > 0 } ?: RATES.last().toDouble()
    return findSpeed(video.width, video.height).reaches(pictures - NEARLY)
}

/** Whether a decoder has the largest of its [sizes], which are width, height and rate, just as fast with its sides swapped. */
fun isUprightShown(sizes: List<Triple<Int, Int, Int>>, rateOf: (width: Int, height: Int) -> Int): Boolean {
    val (width, height, rate) = sizes.firstOrNull { it.third > 0 } ?: return false
    return rateOf(height, width) >= rate
}
