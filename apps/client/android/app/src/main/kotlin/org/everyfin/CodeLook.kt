package org.everyfin

import com.google.zxing.BinaryBitmap
import com.google.zxing.LuminanceSource
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import kotlin.math.abs

/**
 * Whoever sits beside a TV sees a code that is less wide than high. The reader gives up from 45 degrees on. In a picture that is
 * stretched to make up for that it goes on to 55. Which way depends on how the phone is held, so the pictures take turns.
 */
private val STRETCHES = doubleArrayOf(1.0, 1.5, 1 / 1.5)

/** More would only take longer to look through: this is what a code on a TV across the room needs. */
private const val MOST_PIXELS = 1920 * 1080

/** Codes on a TV are small from the couch. Nobody holds a phone so close to one that twice as large is too large. */
private const val ZOOM = 2f

/** How much of the picture the camera goes by for its light, and how much that counts. Around a TV it is often dark. */
private const val LIT_PART = 0.4f

/** Finds a code in pictures of a camera. */
class CodeLook {
    private val reader = QRCodeReader()
    private var looks = 0

    /**
     * What a code says in a picture that is [width] by [height], or null. [light] has one byte for each point, and lines of
     * [lineLength] of them.
     */
    fun read(light: ByteArray, lineLength: Int, width: Int, height: Int): String? {
        val picture = PlanarYUVLuminanceSource(light, lineLength, height, 0, 0, width, height, false)
        val stretch = STRETCHES[looks++ % STRETCHES.size]
        return try {
            reader.decode(BinaryBitmap(HybridBinarizer(if (stretch == 1.0) picture else Stretched(picture, stretch)))).text
        } catch (_: ReaderException) {
            null
        }
    }
}

/** A [picture] that is higher or lower than it was, by having some of its lines twice or not at all. */
private class Stretched(private val picture: LuminanceSource, private val by: Double) :
    LuminanceSource(picture.width, (picture.height * by).toInt()) {
    override fun getRow(y: Int, row: ByteArray?): ByteArray =
        picture.getRow((y / by).toInt().coerceAtMost(picture.height - 1), row)

    override fun getMatrix() = ByteArray(width * height).also { all ->
        val row = ByteArray(width)
        for (y in 0 until height) {
            getRow(y, row).copyInto(all, y * width, 0, width)
        }
    }
}

/** The largest of [sizes], each with its width and height, that does not take too long to look through. Or else the smallest. */
fun sizeToRead(sizes: List<Pair<Int, Int>>): Pair<Int, Int> {
    fun pixels(size: Pair<Int, Int>) = size.first * size.second
    return sizes.filter { pixels(it) <= MOST_PIXELS }.maxByOrNull(::pixels) ?: sizes.minBy(::pixels)
}

/** The one of [sizes] with a shape as close as can be to that of [read], and not larger than it. Both show the same then. */
fun sizeToShow(sizes: List<Pair<Int, Int>>, read: Pair<Int, Int>): Pair<Int, Int> {
    fun shape(size: Pair<Int, Int>) = size.first.toDouble() / size.second
    val small = sizes.filter { it.first <= read.first && it.second <= read.second }.ifEmpty { sizes }
    return small.minWith(compareBy({ abs(shape(it) - shape(read)) }, { -it.first }))
}

/** The part in the middle of [width] by [height] that is seen when the camera comes closer: left, top, right and bottom. */
fun middleOf(width: Int, height: Int, zoom: Float): List<Int> {
    val (partWidth, partHeight) = (width / zoom).toInt() to (height / zoom).toInt()
    val (left, top) = (width - partWidth) / 2 to (height - partHeight) / 2
    return listOf(left, top, left + partWidth, top + partHeight)
}

/** How close it comes, where the device goes up to [most]. */
fun zoomFor(most: Float) = ZOOM.coerceAtMost(most)

/** The part of what is seen that the light goes by. */
fun litPartOf(seen: List<Int>): List<Int> {
    val (left, top, right, bottom) = seen
    val (lit, up) = middleOf(right - left, bottom - top, 1 / LIT_PART).let { it to it[1] }
    return listOf(left + lit[0], top + up, left + lit[2], top + lit[3])
}

/**
 * How many quarters a picture has to be turned to the right, to stand as people see it: it needs [angle] degrees while the phone
 * is upright, and the screen is turned by [screen] quarters.
 */
fun quartersFor(angle: Int, screen: Int) = (angle / 90 - screen + 4) % 4
