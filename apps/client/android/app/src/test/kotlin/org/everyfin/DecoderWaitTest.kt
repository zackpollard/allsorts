package org.everyfin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DecoderWaitTest {
    private val chip = Chip()
    private val sut = DecoderWait(chip, openedAt = 0)

    @Test
    fun `a decoder that the last video still has is asked for twice more`() {
        chip.onReleased(newDecoder(), 10_000)

        assertEquals("longer than Android takes to free one that failed", 4_000L, sut.findNext(12_000))
        assertEquals("longer than any that is known to be too short", 6_000L, sut.findNext(17_000))
        assertNull("nobody has it any more", sut.findNext(24_000))
    }

    @Test
    fun `the second time comes also when the first try took long to fail`() {
        chip.onReleased(newDecoder(), 10_000)

        assertEquals(4_000L, sut.findNext(18_000))
        assertEquals(6_000L, sut.findNext(28_000))
    }

    @Test
    fun `once it is said that there will be another wait, there is one`() {
        chip.onReleased(newDecoder(), 10_000)

        assertTrue(sut.mayWait(18_000))
        assertEquals(4_000L, sut.findNext(18_001))
        assertTrue(sut.mayWait(24_000))
        assertEquals(6_000L, sut.findNext(24_001))
        assertFalse(sut.mayWait(31_000))
    }

    @Test
    fun `nobody waits when no video was closed just before`() {
        assertNull(sut.findNext(11_000))

        chip.onReleased(newDecoder(), 10_000)

        assertNull(sut.findNext(18_001))
    }

    @Test
    fun `a video in between counts when it had the chip, whatever was to be seen of it`() {
        chip.onReleased(newDecoder(), 0)
        chip.onReleased(newDecoder(), 5_500)

        assertEquals(4_000L, sut.findNext(9_000))
    }

    @Test
    fun `a video is right after another for as long as a chip can need to let go`() {
        assertFalse(sut.isRightAfter)

        chip.onReleased(newDecoder(), 10_000)

        assertTrue(DecoderWait(chip, openedAt = 15_000).isRightAfter)
        assertFalse(DecoderWait(chip, openedAt = 18_001).isRightAfter)
    }

    @Test
    fun `a video without the chip leaves it alone`() {
        chip.onReleased(null, 10_000)
        chip.onReleased(newDecoder(isChip = false), 10_000)

        assertNull(sut.findNext(11_000))
    }
}
