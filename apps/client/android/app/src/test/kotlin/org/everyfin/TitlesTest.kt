package org.everyfin

import org.junit.Assert.assertEquals
import org.junit.Test

class TitlesTest {
    private val said = mapOf(
        "title" to "Velvet Signal",
        "detail" to "2.5 of 4.1 GB",
        "kind" to "Downloads",
        "pause" to "Pause",
        "share" to 0.609,
        "isRunning" to true,
        "mayCost" to false,
    )

    @Test
    fun `reads what Dart says`() {
        val news = TitlesNews("Velvet Signal", "2.5 of 4.1 GB", "Downloads", "Pause", percent = 60, isRunning = true, mayCost = false)

        assertEquals(news, TitlesNews.read(said))
        assertEquals(news.copy(percent = null), TitlesNews.read(said + ("share" to null)))
        assertEquals(news.copy(percent = 100), TitlesNews.read(said + ("share" to 1.2)))
    }

    @Test
    fun `tells Android nothing twice`() {
        for (isByHand in listOf(true, false)) {
            val known = TitlesOrder(mayCost = false, isByHand = isByHand)

            assertEquals(null, nextOrder(known, mayCost = false, isRunning = true, canBeByHand = isByHand))
            assertEquals(null, nextOrder(known, mayCost = false, isRunning = false, canBeByHand = isByHand))
        }
    }

    @Test
    fun `asks for a job of somebody's own only while they look`() {
        assertEquals(TitlesOrder(mayCost = true, isByHand = true), nextOrder(null, mayCost = true, isRunning = false, canBeByHand = true))
        assertEquals(TitlesOrder(mayCost = true, isByHand = false), nextOrder(null, mayCost = true, isRunning = false, canBeByHand = false))
    }

    @Test
    fun `asks again for another network, also while it runs`() {
        val known = TitlesOrder(mayCost = false, isByHand = true)

        assertEquals(TitlesOrder(mayCost = true, isByHand = true), nextOrder(known, mayCost = true, isRunning = true, canBeByHand = true))
    }

    @Test
    fun `has a job of its own that waits become one of theirs, and leaves alone what runs`() {
        val known = TitlesOrder(mayCost = false, isByHand = false)

        assertEquals(known.copy(isByHand = true), nextOrder(known, mayCost = false, isRunning = false, canBeByHand = true))
        assertEquals(null, nextOrder(known, mayCost = false, isRunning = true, canBeByHand = true))
    }
}
