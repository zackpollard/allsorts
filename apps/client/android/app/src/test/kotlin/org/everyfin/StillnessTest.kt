package org.everyfin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.sin

private const val EARTH = 9.81f

/** How often a phone feels something in a second. */
private const val RATE = 50

class StillnessTest {
    private val sut = Stillness()
    private var now = 1L

    /** Lies on its back for so many [seconds], and feels [pull] to its side as well. */
    private fun lie(seconds: Double, pull: (Double) -> Double = { 0.0 }) {
        repeat((seconds * RATE).toInt()) { sut.feel(Pull(pull(it.toDouble() / RATE).toFloat(), 0f, EARTH), pass()) }
    }

    private fun pass() = now.also { now += 1_000_000_000L / RATE }

    private fun swing(strength: Double, perSecond: Double): (Double) -> Double = { strength * sin(2 * PI * perSecond * it) }

    /** How long it takes until it is no longer still. */
    private fun countUntilMoved(pull: (Double) -> Double): Double {
        var seconds = 0.0
        while (sut.isStill && seconds < 60) {
            sut.feel(Pull(pull(seconds).toFloat(), 0f, EARTH), pass())
            seconds += 1.0 / RATE
        }
        return seconds
    }

    @Test
    fun `lies still after eight seconds and no sooner`() {
        lie(7.5)
        assertFalse(sut.isStill)

        lie(1.0)
        assertTrue(sut.isStill)
    }

    @Test
    fun `does not mind an engine that idles`() {
        lie(9.0, swing(1.0, perSecond = 20.0))

        assertTrue(sut.isStill)
    }

    @Test
    fun `is never still on a road`() {
        lie(60.0, swing(0.2, perSecond = 1.5))

        assertFalse(sut.isStill)
    }

    @Test
    fun `feels a car that sets off within three seconds, also a gentle one`() {
        for ((push, atMost) in listOf(2.0 to 0.5, 1.0 to 0.8, 0.3 to 2.0, 0.2 to 3.0)) {
            lie(9.0)
            assertTrue(sut.isStill)

            val seconds = countUntilMoved { push }

            assertTrue("$push m/s² after $seconds s", seconds <= atMost)
        }
    }

    @Test
    fun `feels a road also where it did not feel the start`() {
        lie(9.0)

        assertTrue(countUntilMoved(swing(0.4, perSecond = 1.5)) < 4)
    }

    @Test
    fun `does not mind somebody who turns round in their seat`() {
        lie(9.0)

        lie(1.5, swing(0.3, perSecond = 1.0))
        lie(3.0)

        assertTrue(sut.isStill)
    }

    @Test
    fun `follows a sensor that gets warm`() {
        lie(9.0)

        lie(600.0) { 0.0005 * it }

        assertTrue(sut.isStill)
    }

    @Test
    fun `is still again eight seconds after it has moved`() {
        lie(9.0)
        lie(2.0) { 1.0 }
        assertFalse(sut.isStill)

        lie(7.0)
        assertFalse(sut.isStill)

        lie(2.0)
        assertTrue(sut.isStill)
    }

    @Test
    fun `has not moved where it lies still from the start`() {
        lie(30.0)

        assertFalse(sut.hasMoved)
    }

    @Test
    fun `has moved after a road, though it was never still before`() {
        lie(10.0, swing(1.0, perSecond = 1.5))
        lie(9.0)

        assertTrue(sut.isStill)
        assertTrue(sut.hasMoved)
    }

    @Test
    fun `has moved once it set off, and for all that nobody knows after a silence`() {
        lie(9.0)
        lie(5.0) { 1.0 }
        assertTrue(sut.hasMoved)

        val other = Stillness()
        repeat(3 * RATE) { other.feel(Pull(0f, 0f, EARTH), pass()) }
        now += 5_000_000_000L
        repeat(9 * RATE) { other.feel(Pull(0f, 0f, EARTH), pass()) }
        assertTrue(other.isStill)
        assertTrue(other.hasMoved)
    }

    @Test
    fun `knows nothing after a silence`() {
        lie(9.0)
        now += 1_500_000_000L

        lie(0.1)

        assertFalse(sut.isStill)
    }

    @Test
    fun `knows nothing once it has been told to forget`() {
        lie(9.0)

        sut.forget()

        assertFalse(sut.isStill)
        lie(9.0)
        assertTrue(sut.isStill)
    }

    @Test
    fun `adds up in all directions`() {
        assertEquals(Pull(4f, 6f, 8f), (Pull(1f, 1f, 1f) + Pull(1f, 2f, 3f)) * 2f)
        assertEquals(3f, (Pull(2f, 3f, 4f) - Pull(1f, 1f, 2f)).size)
    }
}
