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

            assertEquals(null, nextOrder(known, mayCost = false, isRunning = true, canBeByHand = isByHand, isLate = false))
            assertEquals(null, nextOrder(known, mayCost = false, isRunning = false, canBeByHand = isByHand, isLate = false))
        }
    }

    @Test
    fun `asks for a job of somebody's own only while they look`() {
        for (canBeByHand in listOf(true, false)) {
            val first = TitlesOrder(mayCost = true, isByHand = canBeByHand)

            assertEquals(first, nextOrder(null, mayCost = true, isRunning = false, canBeByHand = canBeByHand, isLate = false))
        }
    }

    @Test
    fun `does not wait for Android's next try when Dart fetches already`() {
        val own = TitlesOrder(mayCost = false, isByHand = true)
        val ordinary = own.copy(isByHand = false)

        assertEquals(own, nextOrder(own, mayCost = false, isRunning = false, canBeByHand = true, isLate = true))
        assertEquals(ordinary, nextOrder(ordinary, mayCost = false, isRunning = false, canBeByHand = false, isLate = true))
        // A better one that waits is not given up for an ordinary one.
        assertEquals(null, nextOrder(own, mayCost = false, isRunning = false, canBeByHand = false, isLate = true))
    }

    @Test
    fun `asks again for another network, also while it runs`() {
        val known = TitlesOrder(mayCost = false, isByHand = true)

        assertEquals(TitlesOrder(mayCost = true, isByHand = true), nextOrder(known, mayCost = true, isRunning = true, canBeByHand = true, isLate = false))
    }

    @Test
    fun `has a job of its own that waits become one of theirs, and leaves alone what runs`() {
        val known = TitlesOrder(mayCost = false, isByHand = false)

        assertEquals(known.copy(isByHand = true), nextOrder(known, mayCost = false, isRunning = false, canBeByHand = true, isLate = false))
        assertEquals(null, nextOrder(known, mayCost = false, isRunning = true, canBeByHand = true, isLate = false))
    }
}
