package io.github.zackpollard.allsorts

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

    private fun refuse(fault: Exception) = assertThrows(fault.javaClass) { sut.open(chip) { throw fault } }

    @Test
    fun `no program takes over from a chip that is worth waiting for`() {
        refuse(taken)

        assertSame(taken, assertThrows(IOException::class.java) { sut.open(program) { "far too slow" } })
    }

    @Test
    fun `a program takes over when there is nothing to wait for`() {
        mayWait = false
        refuse(taken)

        assertEquals("slow", sut.open(program) { "slow" })
    }

    @Test
    fun `a program takes over at once from a chip that is broken`() {
        refuse(IllegalArgumentException("No such size"))
        refuse(taken)

        assertEquals("slow", sut.open(program) { "slow" })
    }

    @Test
    fun `another decoder of the chip gets its turn at once`() {
        refuse(taken)

        assertEquals("the other one", sut.open(chip) { "the other one" })
        assertEquals("later, for another kind of video", sut.open(program) { "later, for another kind of video" })
    }
}
