package org.everyfin

import org.junit.Assert.assertEquals
import org.junit.Test

class CarScreenTest {
    @Test
    fun `is only there while the page is on the screen of a car`() {
        assertEquals(CarState.AWAY, readCarScreen(isThere = false, isSeen = true, isStill = true, hasMoved = false))
        assertEquals(CarState.AWAY, readCarScreen(isThere = false, isSeen = false, isStill = false, hasMoved = true))
    }

    @Test
    fun `is parked only where the page is seen and the phone lies still`() {
        assertEquals(CarState.UNKNOWN, readCarScreen(isThere = true, isSeen = false, isStill = true, hasMoved = false))
        assertEquals(CarState.MOVING, readCarScreen(isThere = true, isSeen = true, isStill = false, hasMoved = false))
        assertEquals(CarState.PARKED, readCarScreen(isThere = true, isSeen = true, isStill = true, hasMoved = false))
    }

    @Test
    fun `may wait at a light once it has moved`() {
        assertEquals(CarState.MOVING, readCarScreen(isThere = true, isSeen = true, isStill = false, hasMoved = true))
        assertEquals(CarState.STILL, readCarScreen(isThere = true, isSeen = true, isStill = true, hasMoved = true))
    }

    @Test
    fun `lets nobody see a picture unless it is parked or still, or not in a car at all`() {
        assertEquals(listOf(CarState.AWAY, CarState.PARKED, CarState.STILL), CarState.entries.filter(CarState::maySee))
    }
}
