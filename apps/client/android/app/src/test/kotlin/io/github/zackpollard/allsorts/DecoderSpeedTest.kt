package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Test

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
}
