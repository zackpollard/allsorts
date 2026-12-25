package org.everyfin

import org.junit.Assert.assertEquals
import org.junit.Test

class CarStayTest {
    private val sut = CarStay()

    /** The app is on the screen of a car, and somebody sees it. */
    private fun arrive() {
        sut.arrive()
        sut.see(true)
    }

    private fun move() = sut.feel(isStill = false, hasMoved = true)

    private fun rest() = sut.feel(isStill = true, hasMoved = true)

    /** It has not moved since somebody sees the app there. */
    private fun restFromTheStart() = sut.feel(isStill = true, hasMoved = false)

    @Test
    fun `is on the phone until the page is on the screen of a car, and after that`() {
        sut.see(true)
        assertEquals(CarState.AWAY, sut.state)

        arrive()
        restFromTheStart()
        sut.leave()
        assertEquals(CarState.AWAY, sut.state)
    }

    @Test
    fun `is parked by itself where the phone lies still from the start`() {
        arrive()
        assertEquals(CarState.MOVING, sut.state)

        restFromTheStart()
        assertEquals(CarState.PARKED, sut.state)
    }

    @Test
    fun `may wait at a light after a road, whether it was there from the start or not`() {
        arrive()
        rest()
        assertEquals(CarState.STILL, sut.state)

        sut.ask()
        assertEquals(CarState.PARKED, sut.state)
        move()
        assertEquals(CarState.MOVING, sut.state)
        rest()
        assertEquals(CarState.STILL, sut.state)
    }

    @Test
    fun `may be anywhere once something has covered the page`() {
        arrive()
        restFromTheStart()

        sut.see(false)
        assertEquals(CarState.UNKNOWN, sut.state)
        sut.see(true)
        assertEquals(CarState.MOVING, sut.state)
        restFromTheStart()
        assertEquals(CarState.STILL, sut.state)

        sut.ask()
        assertEquals(CarState.PARKED, sut.state)
    }

    @Test
    fun `believes nobody who asks while the phone moves or the page is covered`() {
        arrive()
        move()
        sut.ask()
        rest()
        assertEquals(CarState.STILL, sut.state)

        sut.see(false)
        sut.ask()
        sut.see(true)
        restFromTheStart()
        assertEquals(CarState.STILL, sut.state)
    }

    @Test
    fun `begins anew with each screen`() {
        arrive()
        rest()
        sut.arrive()
        assertEquals(CarState.MOVING, sut.state)

        restFromTheStart()
        assertEquals(CarState.PARKED, sut.state)
    }

    @Test
    fun `feels for the phone only while somebody sees the page in a car`() {
        sut.see(true)
        assertEquals(false, sut.isWatched)

        sut.arrive()
        assertEquals(true, sut.isWatched)
        sut.see(false)
        assertEquals(false, sut.isWatched)
    }

    @Test
    fun `lets nobody see a picture unless it is known to be parked, or not in a car at all`() {
        assertEquals(listOf(CarState.AWAY, CarState.PARKED), CarState.entries.filter(CarState::maySee))
    }
}
