package org.everyfin

import androidx.media3.common.MimeTypes
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DecoderWaitTest {
    private val chip = Chip()
    private val sut = newWait()

    private fun newWait(openedAt: Long = 0, isGrowing: Boolean = false) = DecoderWait(chip, openedAt, isGrowing)

    private fun newRightAfter(isGrowing: Boolean = false): DecoderWait {
        chip.onReleased(newDecoder(), 0)
        return newWait(openedAt = 5_000, isGrowing)
    }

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

        assertTrue(newWait(openedAt = 15_000).isRightAfter)
        assertFalse(newWait(openedAt = 18_001).isRightAfter)
    }

    @Test
    fun `what a video lets go of itself was no other video`() {
        val sut = newWait(openedAt = 18_001)

        chip.onReleased(newDecoder(), 20_000)

        assertFalse(sut.isRightAfter)
    }

    @Test
    fun `a chip that fails in any other way right after another video is tried once more`() {
        val sut = newRightAfter()

        assertTrue(sut.mayTryOnce(asked()))
        assertTrue("asking changes nothing", sut.mayTryOnce(asked()))
        assertTrue(sut.tryOnce(asked()))

        assertFalse(sut.mayTryOnce(asked()))
        assertFalse(sut.tryOnce(asked()))
        assertNull("not even when it is taken then", sut.findNext(6_000))
    }

    @Test
    fun `it is not where another try would be of no use`() {
        fun isTried(sut: DecoderWait = newRightAfter(), asked: Asked = asked()) = sut.mayTryOnce(asked)

        assertFalse("no video was closed just before", isTried(newWait(openedAt = 18_001)))
        assertFalse("a channel, which nobody remembers", isTried(newRightAfter(isGrowing = true)))
        assertFalse("it does not say that it can", isTried(asked = asked(claims = false)))
        assertFalse("a program", isTried(asked = asked(newDecoder(isChip = false))))
        assertTrue(isTried())
    }

    @Test
    fun `nor after it was waited for`() {
        val sut = newRightAfter()
        sut.findNext(5_000)

        assertFalse(sut.tryOnce(asked()))
    }

    @Test
    fun `nor for a kind of video that it has failed with and shown none of since`() {
        val avc = newDecoder(type = MimeTypes.VIDEO_H264)
        chip.onFailed(newDecoder())

        assertFalse("it goes on where the chip gave up", newRightAfter().mayTryOnce(asked()))
        assertTrue("another kind", newRightAfter().mayTryOnce(asked(avc)))
        chip.onShown(avc)
        assertFalse(newRightAfter().mayTryOnce(asked()))
        chip.onShown(newDecoder())
        assertTrue(newRightAfter().mayTryOnce(asked()))
    }

    @Test
    fun `a try that was of no use is not repeated with what the server makes of the film`() {
        assertTrue(newRightAfter().tryOnce(asked()))
        assertFalse(newRightAfter().tryOnce(asked()))

        chip.onShown(newDecoder())
        assertFalse("nobody had the chip before", newWait(openedAt = 60_000).tryOnce(asked()))
        assertFalse("a failure counts there as well", newRightAfter().tryOnce(asked()))
    }

    @Test
    fun `a chip rests until it is certainly free, and a second at least`() {
        assertEquals(1_000L, chip.findRest(10_000))

        chip.onReleased(newDecoder(), 10_000)
        assertEquals(1_000L, chip.findRest(10_000))

        chip.onReleased(newDecoder(), 10_000, isDone = false)
        assertEquals("until Android has taken it away", 4_000L, chip.findRest(10_000))
        assertEquals(1_500L, chip.findRest(12_500))
        assertEquals(1_000L, chip.findRest(13_500))
    }

    @Test
    fun `a program that does not let go holds no chip`() {
        chip.onReleased(newDecoder(isChip = false), 10_000, isDone = false)

        assertEquals(1_000L, chip.findRest(10_000))
    }

    @Test
    fun `a video without the chip leaves it alone`() {
        chip.onReleased(null, 10_000)
        chip.onReleased(newDecoder(isChip = false), 10_000)

        assertNull(sut.findNext(11_000))
    }
}
