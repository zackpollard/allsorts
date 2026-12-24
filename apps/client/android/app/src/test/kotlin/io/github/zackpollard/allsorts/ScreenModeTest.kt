package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenModeTest {
    private val sixty = ScreenMode(id = 1, width = 3840, height = 2160, rate = 60f)
    private val fifty = sixty.copy(id = 2, rate = 50f)
    private val cinema = sixty.copy(id = 3, rate = 24f)
    private val film = sixty.copy(id = 4, rate = 23.976f)
    private val small = ScreenMode(id = 5, width = 1920, height = 1080, rate = 25f)
    private val all = listOf(sixty, fifty, cinema, film, small)

    @Test
    fun `a film moves evenly where each of its pictures stays as long as the next`() {
        assertEquals(1, cinema.findTurns(24f))
        assertEquals("one picture in 40 seconds is not seen", 1, cinema.findTurns(23.976f))
        assertEquals(2, sixty.findTurns(29.97f))
        assertEquals(2, fifty.findTurns(25f))
        assertNull(sixty.findTurns(24f))
        assertNull(sixty.findTurns(50f))
    }

    @Test
    fun `a film gets the rate that is its own`() {
        assertEquals(film, chooseMode(all, sixty, 23.976f))
        assertEquals(cinema, chooseMode(all, sixty, 24f))
    }

    @Test
    fun `a broadcast gets the fastest one, of the same size`() = assertEquals(fifty, chooseMode(all, sixty, 25f))

    @Test
    fun `more than 60 pictures a second are only for want of fewer`() {
        val fast = sixty.copy(id = 6, rate = 120f)

        assertEquals(cinema, chooseMode(listOf(sixty, fast, cinema), sixty, 24f))
        assertEquals(fast, chooseMode(listOf(sixty, fast), sixty, 24f))
    }

    @Test
    fun `a screen has others when they are just as large, and not the same but for a thousandth`() {
        val almost = sixty.copy(id = 7, rate = 59.94f)

        assertTrue(sixty.hasOthers(all))
        assertTrue("also while a film has it at another one", film.hasOthers(listOf(film, sixty)))
        assertFalse(sixty.hasOthers(listOf(sixty)))
        assertFalse(sixty.hasOthers(listOf(sixty, small, almost)))
    }

    @Test
    fun `nothing changes where nothing suits`() {
        assertNull(chooseMode(listOf(sixty, small), sixty, 25f))
        assertNotNull(sixty.findTurns(1f))
    }

    @Test
    fun `under a finger the screen is as quick as it can be, and as large as it was`() {
        val quick = small.copy(id = 7, rate = 120f)

        assertEquals(sixty, chooseQuickest(all + quick, fifty))
        assertEquals("the only one", small, chooseQuickest(listOf(sixty, small), small))
    }
}
