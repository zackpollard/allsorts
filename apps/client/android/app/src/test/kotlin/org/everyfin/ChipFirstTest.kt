package org.everyfin

import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test

class ChipFirstTest {
    private val chip = newDecoder()
    private val program = newDecoder("c2.android.hevc.decoder", isChip = false)
    private val taken = IOException("None to be had")
    private var mayWait = true
    private val sut = ChipFirst { mayWait }

    private fun refuse(fault: Exception) = assertThrows(fault.javaClass) { sut.open(chip, { true }) { throw fault } }

    private fun openTooSlow() = sut.open(program, keepsUp = { false }) { "far too slow" }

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
        sut.open(chip, { true }) { "at work" }
        sut.noteFailure(chip, IllegalStateException("No picture came"))

        assertThrows(IllegalStateException::class.java) { openTooSlow() }
    }

    @Test
    fun `a chip that was refused just in time is waited for, also when no program is fast enough`() {
        val decoderWait = DecoderWait(Chip().apply { onReleased(chip, 0) }, openedAt = 0)
        val sut = ChipFirst { decoderWait.mayWait(8_000) }
        assertThrows(IOException::class.java) { sut.open(chip, { true }) { throw taken } }

        assertThrows(IOException::class.java) { sut.open(program, keepsUp = { false }) { "far too slow" } }

        assertEquals("the player says so a moment later", 4_000L, decoderWait.findNext(8_001))
    }

    @Test
    fun `where the chip does not know the film at all, a program tries what it can`() {
        assertEquals("far too slow", openTooSlow())

        sut.noteFailure(program, IllegalStateException("No picture came"))

        assertEquals("far too slow", openTooSlow())
    }

    @Test
    fun `no program takes over from a chip that is worth waiting for`() {
        refuse(taken)

        assertSame(taken, assertThrows(IOException::class.java) { sut.open(program, { true }) { "slow" } })
    }

    @Test
    fun `a program takes over when there is nothing to wait for`() {
        mayWait = false
        refuse(taken)

        assertEquals("slow", sut.open(program, { true }) { "slow" })
    }

    @Test
    fun `a program takes over at once from a chip that is broken`() {
        refuse(IllegalArgumentException("No such size"))
        refuse(taken)

        assertEquals("slow", sut.open(program, { true }) { "slow" })
    }

    @Test
    fun `another decoder of the chip gets its turn at once`() {
        refuse(taken)

        assertEquals("the other one", sut.open(chip, { true }) { "the other one" })
        assertEquals("later, for another kind of video", sut.open(program, { true }) { "later, for another kind of video" })
    }
}
