package org.everyfin

import org.junit.Assert.assertEquals
import org.junit.Test

class CarStayTest {
    private val sut = CarStay()

    /** The app is on the screen of a car, and somebody sees it. */
    private fun arrive() {
        sut.arrive(isHome = false)
        sut.see(true)
    }

    /** Somebody opens the app on the phone, or Android brings it there. */
    private fun comeHome() {
        sut.see(false)
        sut.arrive(isHome = true)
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
        comeHome()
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
    fun `is parked by itself again when it comes from the phone, but not from one screen of the car to the next`() {
        arrive()
        rest()
        comeHome()
        arrive()
        restFromTheStart()
        assertEquals(CarState.PARKED, sut.state)

        sut.lose()
        sut.see(false)
        arrive()
        restFromTheStart()
        assertEquals(CarState.STILL, sut.state)
    }

    @Test
    fun `is in no car where Android Auto says so at first, such as on a monitor`() {
        arrive()
        sut.hear(isConnected = false)
        assertEquals(CarState.AWAY, sut.state)

        sut.lose()
        sut.hear(isConnected = false)
        assertEquals(CarState.AWAY, sut.state)
    }

    @Test
    fun `is in a car after all where Android Auto says so late, and nobody knows what was before`() {
        arrive()
        sut.hear(isConnected = false)

        sut.hear(isConnected = true)
        assertEquals(CarState.MOVING, sut.state)
        restFromTheStart()
        assertEquals(CarState.STILL, sut.state)
    }

    @Test
    fun `is gone with the car, whether that or its screen ends first`() {
        arrive()
        sut.hear(isConnected = true)
        sut.lose()
        sut.see(false)
        assertEquals(CarState.UNKNOWN, sut.state)
        sut.hear(isConnected = false)
        assertEquals(CarState.GONE, sut.state)

        comeHome()
        assertEquals(CarState.AWAY, sut.state)
        arrive()
        sut.hear(isConnected = true)
        sut.hear(isConnected = false)
        assertEquals(CarState.GONE, sut.state)
    }

    @Test
    fun `is gone where the screen ends before Android Auto has said anything`() {
        arrive()
        sut.lose()
        sut.hear(isConnected = false)

        assertEquals(CarState.GONE, sut.state)
    }

    @Test
    fun `hears of no other car once it is gone`() {
        arrive()
        sut.hear(isConnected = true)
        assertEquals(true, sut.isOpen)
        sut.hear(isConnected = false)
        assertEquals("its screen is still there", true, sut.isOpen)

        sut.lose()
        assertEquals(false, sut.isOpen)
    }

    @Test
    fun `shows no picture on the phone by itself where only the screen has ended`() {
        arrive()
        sut.hear(isConnected = true)
        restFromTheStart()
        sut.lose()
        assertEquals(CarState.STILL, sut.state)

        comeHome()
        assertEquals(CarState.STILL, sut.state)
        assertEquals("nothing depends on how the phone lies", false, sut.isWatched)
        sut.ask()
        assertEquals(CarState.AWAY, sut.state)
        assertEquals(false, sut.isOpen)
    }

    @Test
    fun `is gone also while the page waits on the phone`() {
        arrive()
        sut.hear(isConnected = true)
        sut.lose()
        comeHome()

        sut.hear(isConnected = false)
        assertEquals(CarState.GONE, sut.state)
    }

    @Test
    fun `feels for the phone only while somebody sees the page in a car`() {
        sut.see(true)
        assertEquals(false, sut.isWatched)

        sut.arrive(isHome = false)
        assertEquals(true, sut.isWatched)
        sut.see(false)
        assertEquals(false, sut.isWatched)
    }

    @Test
    fun `lets nobody see a picture unless it is known to be parked, or not in a car at all`() {
        assertEquals(listOf(CarState.AWAY, CarState.GONE, CarState.PARKED), CarState.entries.filter(CarState::maySee))
    }
}
