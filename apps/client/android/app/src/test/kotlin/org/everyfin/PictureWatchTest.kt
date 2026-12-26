package org.everyfin

import org.junit.Assert.assertEquals
import org.junit.Test

class PictureWatchTest {
    private var patienceMs = 6_000L
    private val sut = PictureWatch { patienceMs }

    /** What it says every second, for as many pictures as there were by then. */
    private fun watch(vararg pictures: Int, isDue: (Int) -> Boolean = { true }) =
        pictures.mapIndexed { second, count -> sut.isStuck(second * 1_000L, count, isDue(second)) }.indexOf(true)

    @Test
    fun `nothing is wrong while pictures come`() = assertEquals(-1, watch(0, 0, 24, 48, 72, 96, 120, 144, 168, 192))

    @Test
    fun `no picture for long is wrong, at the start as well as later`() {
        assertEquals(6, watch(0, 0, 0, 0, 0, 0, 0))
        sut.reset()
        assertEquals(8, watch(0, 24, 48, 48, 48, 48, 48, 48, 48))
    }

    @Test
    fun `the patience can end sooner while it waits`() {
        assertEquals(-1, watch(0, 0, 0, 0))

        patienceMs = 3_000

        assertEquals(true, sut.isStuck(3_000, 0, isDue = true))
    }

    @Test
    fun `none is missed while none should come`() {
        assertEquals(-1, watch(0, 0, 0, 0, 0, 0, 0, 0) { false })
        sut.reset()
        assertEquals(10, watch(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) { it > 3 })
    }

    @Test
    fun `waits longer for slides than for films`() {
        assertEquals(6_000, choosePatienceMs(23.976))
        assertEquals(6_000, choosePatienceMs(null))
        assertEquals(30_000, choosePatienceMs(0.1))
        assertEquals("whoever waits has waited before", 3_000, choosePatienceMs(23.976, isSecondTry = true))
        assertEquals("the first picture of slides comes at once too", 3_000, choosePatienceMs(0.1, isSecondTry = true))
    }
}
