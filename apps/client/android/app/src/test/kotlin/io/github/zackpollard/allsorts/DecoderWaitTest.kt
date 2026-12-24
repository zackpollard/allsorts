package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DecoderWaitTest {
    private val chip = Chip()
    private val sut = DecoderWait(chip)

    @Test
    fun `a decoder that the last video still has is asked for twice more`() {
        chip.onReleased(newDecoder(), 10_000)

        assertEquals("a second after it was closed", 1_000L, sut.findNext(11_000))
        assertEquals(3_000L, sut.findNext(13_000))
        assertNull("nobody has it any more", sut.findNext(17_000))
    }

    @Test
    fun `the second time comes also when the first try took long to fail`() {
        chip.onReleased(newDecoder(), 10_000)

        assertEquals(1_000L, sut.findNext(15_000))
        assertEquals(3_000L, sut.findNext(18_000))
    }

    @Test
    fun `nobody waits when no video was closed just before`() {
        assertNull(sut.findNext(11_000))

        chip.onReleased(newDecoder(), 10_000)

        assertNull(sut.findNext(15_001))
    }

    @Test
    fun `a video in between counts when it had the chip, whatever was to be seen of it`() {
        chip.onReleased(newDecoder(), 0)
        chip.onReleased(newDecoder(), 5_500)

        assertEquals(1_000L, sut.findNext(6_500))
    }

    @Test
    fun `a video without the chip leaves it alone`() {
        chip.onReleased(null, 10_000)
        chip.onReleased(newDecoder(isChip = false), 10_000)

        assertNull(sut.findNext(11_000))
    }
}
