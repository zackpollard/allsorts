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
    private fun speedOf(width: Int = 1920, isChip: Boolean = false, fastest: Int = 60, manages: () -> Double? = { 1_000.0 }) =
        DecoderSpeed(width, isChip, takes = { it <= fastest }, manages)

    @Test
    fun `a chip decodes as many pictures as it says`() {
        assertEquals(60, speedOf(isChip = true, manages = { error("Nobody asks it") }).best)
        assertEquals(0, speedOf(isChip = true, fastest = 0).best)
    }

    @Test
    fun `a program decodes as many as the processor manages`() {
        assertEquals("less than it says", 30, speedOf(manages = { 41.5 }).best)
        assertEquals("more than it says", 60, speedOf(manages = { 300.0 }).best)
        assertEquals("too few for a film", 0, speedOf(manages = { 20.0 }).best)
        assertEquals("nobody has measured it", 0, speedOf(manages = { null }).best)
    }

    @Test
    fun `every processor manages a DVD`() = assertEquals(60, speedOf(width = 720, manages = { error("Nobody asks it") }).best)

    @Test
    fun `a size that a decoder contradicts itself about counts as none`() {
        fun fail(): Nothing = throw IllegalArgumentException("unsupported size")

        assertEquals(0, speedOf(manages = { fail() }).best)
        assertEquals(0, DecoderSpeed(1920, isChip = true, takes = { fail() }, { null }).best)
    }

    private fun film(rate: Float = Format.NO_VALUE.toFloat(), width: Int = 1920, height: Int = 1080) =
        Format.Builder().setWidth(width).setHeight(height).setFrameRate(rate).build()

    /** Whether a program that manages so many pictures a second keeps up. */
    private fun keepsUp(film: Format, rate: Double? = null, managed: (width: Int) -> Double) =
        keepsUp(film, rate) { width, _ -> speedOf(width) { managed(width) } }

    @Test
    fun `a program keeps up with a film as far as anybody can tell`() {
        assertTrue(keepsUp(film(24f)) { 24.0 })
        assertFalse(keepsUp(film(25f)) { 24.0 })
        assertFalse("the server knows better", keepsUp(film(24f), rate = 50.0) { 30.0 })
        assertFalse("not at this size", keepsUp(film(width = 3840, height = 2160), rate = 23.976) { if (it > 1920) 0.0 else 60.0 })
        assertFalse("nobody knows how many there are", keepsUp(film()) { 0.0 })
        assertTrue("nobody knows how large it is", keepsUp(film(width = Format.NO_VALUE, height = Format.NO_VALUE), rate = 24.0) { 0.0 })
        assertFalse("more than it takes", keepsUp(film(100f)) { 300.0 })
    }

    @Test
    fun `a program only has to be as fast as the film, whatever the usual rates are`() {
        assertTrue(keepsUp(film(25f)) { 28.0 })
        assertFalse(keepsUp(film(25f)) { 24.5 })
    }

    @Test
    fun `a rate of 0 says nothing`() {
        assertFalse("Media3 knows better", keepsUp(film(24f), rate = 0.0) { 0.0 })
        assertFalse("nobody knows how many there are", keepsUp(film(), rate = 0.0) { 0.0 })
    }

    @Test
    fun `a video may stand on its side where the largest is decoded as fast that way`() {
        val sizes = listOf(Triple(3840, 2160, 0), Triple(1920, 1080, 60), Triple(1280, 720, 120))

        assertTrue(isUprightShown(sizes) { width, height -> if (width == 1080 && height == 1920) 60 else 0 })
        assertFalse("too slow", isUprightShown(sizes) { _, _ -> 30 })
        assertFalse("it decodes nothing", isUprightShown(listOf(Triple(1920, 1080, 0))) { _, _ -> 60 })
    }
}
