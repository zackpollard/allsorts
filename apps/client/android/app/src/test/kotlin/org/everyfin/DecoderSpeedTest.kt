package org.everyfin

import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.util.UnstableApi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(UnstableApi::class)
class DecoderSpeedTest {
    private fun rateOf(width: Int = 1920, isChip: Boolean = false, fastest: Int = 60, manages: () -> Double? = { 1_000.0 }) =
        findRate(width, isChip, takes = { it <= fastest }, manages)

    @Test
    fun `a chip decodes as many pictures as it says`() {
        assertEquals(60, rateOf(isChip = true, manages = { error("Nobody asks it") }))
        assertEquals(0, rateOf(isChip = true, fastest = 0))
    }

    @Test
    fun `a program decodes as many as the processor manages`() {
        assertEquals("less than it says", 30, rateOf(manages = { 41.5 }))
        assertEquals("more than it says", 60, rateOf(manages = { 300.0 }))
        assertEquals("too few for a film", 0, rateOf(manages = { 20.0 }))
        assertEquals("nobody has measured it", 0, rateOf(manages = { null }))
    }

    @Test
    fun `every processor manages a DVD`() = assertEquals(60, rateOf(width = 720, manages = { error("Nobody asks it") }))

    @Test
    fun `a size that a decoder contradicts itself about counts as none`() {
        fun fail(): Nothing = throw IllegalArgumentException("unsupported size")

        assertEquals(0, rateOf(manages = { fail() }))
        assertEquals(0, findRate(1920, isChip = true, takes = { fail() }, manages = { null }))
    }

    private fun film(rate: Float = Format.NO_VALUE.toFloat(), width: Int = 1920, height: Int = 1080) =
        Format.Builder().setWidth(width).setHeight(height).setFrameRate(rate).build()

    @Test
    fun `a program keeps up with a film as far as anybody can tell`() {
        assertTrue(keepsUp(film(24f), rate = null) { _, _ -> 24 })
        assertFalse(keepsUp(film(25f), rate = null) { _, _ -> 24 })
        assertFalse("the server knows better", keepsUp(film(24f), rate = 50.0) { _, _ -> 30 })
        assertFalse("not at this size", keepsUp(film(width = 3840, height = 2160), rate = 23.976) { width, _ -> if (width > 1920) 0 else 60 })
        assertFalse("nobody knows how many there are", keepsUp(film(), rate = null) { _, _ -> 0 })
        assertTrue("nobody knows how large it is", keepsUp(film(width = Format.NO_VALUE, height = Format.NO_VALUE), rate = 24.0) { _, _ -> 0 })
    }

    @Test
    fun `a rate of 0 says nothing`() {
        assertFalse("Media3 knows better", keepsUp(film(24f), rate = 0.0) { _, _ -> 0 })
        assertFalse("nobody knows how many there are", keepsUp(film(), rate = 0.0) { _, _ -> 0 })
    }

    @Test
    fun `a video may stand on its side where the largest is decoded as fast that way`() {
        val sizes = listOf(Triple(3840, 2160, 0), Triple(1920, 1080, 60), Triple(1280, 720, 120))

        assertTrue(isUprightShown(sizes) { width, height -> if (width == 1080 && height == 1920) 60 else 0 })
        assertFalse("too slow", isUprightShown(sizes) { _, _ -> 30 })
        assertFalse("it decodes nothing", isUprightShown(listOf(Triple(1920, 1080, 0))) { _, _ -> 60 })
    }
}
