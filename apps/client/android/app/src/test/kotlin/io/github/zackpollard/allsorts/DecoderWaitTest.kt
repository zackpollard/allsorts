package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DecoderWaitTest {
    @Test
    fun `a decoder that the last video still has is asked for twice more`() {
        val sut = DecoderWait { 10_000 }

        assertEquals("a second after it was closed", 1_000L, sut.findNext(11_000))
        assertEquals(3_000L, sut.findNext(13_000))
        assertNull("nobody has it any more", sut.findNext(17_000))
    }

    @Test
    fun `the second time comes also when the first try took long to fail`() {
        val sut = DecoderWait { 10_000 }

        assertEquals(1_000L, sut.findNext(15_000))
        assertEquals(3_000L, sut.findNext(18_000))
    }

    @Test
    fun `nobody waits when no video was closed just before`() {
        assertNull(DecoderWait { null }.findNext(11_000))
        assertNull(DecoderWait { 10_000 }.findNext(15_001))
    }
}
