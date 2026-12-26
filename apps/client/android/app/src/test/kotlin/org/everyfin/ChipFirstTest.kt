package org.everyfin

import androidx.media3.common.MimeTypes
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ChipFirstTest {
    private val chip = newDecoder()
    private val program = newDecoder("c2.android.hevc.decoder", isChip = false)
    private val taken = IOException("None to be had")
    private val notes = Chip()
    private var mayWait = true
    private val sut = ChipFirst(notes) { _, _ -> mayWait }

    private fun refuse(fault: Exception) = assertThrows(fault.javaClass) { sut.open(asked(chip)) { throw fault } }

    private fun openTooSlow() = sut.open(asked(program, claims = false)) { "far too slow" }

    private fun openSlow() = sut.open(asked(program)) { "slow" }

    @Test
    fun `no program takes over that is too slow for the film, whatever is the matter with the chip`() {
        val broken = IllegalStateException("Failed to begin")
        mayWait = false
        refuse(broken)

        assertSame(broken, assertThrows(IllegalStateException::class.java) { openTooSlow() })
        assertSame("nor later", broken, assertThrows(IllegalStateException::class.java) { openTooSlow() })
    }

    @Test
    fun `nor from a chip that showed nothing`() {
        sut.open(asked(chip)) { "at work" }
        sut.giveUp(IllegalStateException("No picture came"))

        assertThrows(IllegalStateException::class.java) { openTooSlow() }
    }

    @Test
    fun `a chip that was refused just in time is waited for, also when no program is fast enough`() {
        val decoderWait = DecoderWait(Chip().apply { onReleased(chip, 0) }, openedAt = 0, isGrowing = false)
        val sut = ChipFirst(notes) { _, _ -> decoderWait.mayWait(8_000) }
        assertThrows(IOException::class.java) { sut.open(asked(chip)) { throw taken } }

        assertThrows(IOException::class.java) { sut.open(asked(program, claims = false)) { "far too slow" } }

        assertEquals("the player says so a moment later", 4_000L, decoderWait.findNext(8_001))
    }

    @Test
    fun `where the chip does not know the film at all, a program tries what it can`() {
        assertEquals("far too slow", openTooSlow())

        sut.giveUp(IllegalStateException("No picture came"))

        assertEquals("far too slow", openTooSlow())
    }

    @Test
    fun `no program takes over from a chip that is worth waiting for, whatever it said`() {
        refuse(taken)

        assertSame(taken, assertThrows(IOException::class.java) { openSlow() })
    }

    @Test
    fun `it is the first failure of the chip that decides whether it is waited for`() {
        val other = newDecoder(type = MimeTypes.VIDEO_DOLBY_VISION)
        val broken = IllegalStateException("Failed to begin")
        val told = mutableListOf<Pair<MediaCodecInfo, Exception>>()
        val sut = ChipFirst(notes) { failed, fault -> true.also { told += failed.decoder to fault } }
        assertThrows(IllegalStateException::class.java) { sut.open(asked(other)) { throw broken } }
        assertThrows(IOException::class.java) { sut.open(asked(chip)) { throw taken } }

        assertThrows(IllegalStateException::class.java) { sut.open(asked(program)) { "slow" } }

        assertEquals(listOf(other to broken), told)
        assertSame(other, sut.failing?.decoder)
    }

    @Test
    fun `a decoder that does not answer is at fault, and not one that refused before`() {
        val other = asked(newDecoder(type = MimeTypes.VIDEO_DOLBY_VISION), claims = false)
        assertThrows(IllegalStateException::class.java) { sut.open(other) { throw IllegalStateException("No use for it") } }

        val atFault = sut.open(asked(chip)) { sut.failing }

        assertSame(chip, atFault?.decoder)
        assertEquals("and it says itself what it plays", true, atFault?.claims)
    }

    @Test
    fun `what gives up later is what was opened last`() {
        assertNull(sut.failing)
        mayWait = false
        refuse(taken)
        assertSame(chip, sut.failing?.decoder)

        openSlow()

        assertSame(program, sut.failing?.decoder)
    }

    @Test
    fun `a program takes over when there is nothing to wait for`() {
        mayWait = false
        refuse(taken)

        assertEquals("slow", openSlow())
    }

    @Test
    fun `the chip has failed when a program takes over from it`() {
        mayWait = false
        refuse(IllegalStateException("Failed to begin"))
        assertThrows(IOException::class.java) { sut.open(asked(program)) { throw taken } }
        assertTrue("nothing has taken over yet", notes.isTrusted(chip))

        openSlow()

        assertFalse(notes.isTrusted(chip))
    }

    @Test
    fun `it has not when it was only taken, or when it has another decoder that does it`() {
        val other = newDecoder(type = MimeTypes.VIDEO_DOLBY_VISION)
        mayWait = false
        refuse(taken)
        openSlow()
        assertThrows(IllegalStateException::class.java) { sut.open(asked(other)) { throw IllegalStateException("No use for it") } }
        sut.open(asked(chip)) { "at work" }

        assertTrue(notes.isTrusted(chip))
        assertTrue(notes.isTrusted(other))
    }

    @Test
    fun `every answer counts, also a refusal`() {
        assertEquals("none yet", 0, sut.open(asked(chip)) { sut.answers })
        assertEquals(1, sut.answers)

        refuse(taken)
        assertEquals(2, sut.answers)

        assertThrows(IOException::class.java) { openSlow() }
        assertEquals("nobody was asked", 2, sut.answers)
    }

    @Test
    fun `whoever looks from outside sees that a decoder still opens`() {
        assertEquals(true, sut.open(asked(chip)) { sut.isOpening })
        assertEquals(false, sut.isOpening)

        refuse(taken)

        assertEquals(false, sut.isOpening)
    }

    @Test
    fun `another decoder of the chip gets its turn at once`() {
        refuse(taken)

        assertEquals("the other one", sut.open(asked(chip)) { "the other one" })
        assertEquals("later, for another kind of video", "slow", openSlow())
    }
}
