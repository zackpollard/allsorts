package org.everyfin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CarWatchTest {
    @Test
    fun `is parked only where the car says so`() {
        assertEquals(listOf(CarState.PARKED, CarState.DRIVING, CarState.UNKNOWN), listOf(false, true, null).map(::readCar))
    }

    /** `getCarManager` with a class came with Android 14, and in older cars the app would end at its start. */
    @Test
    fun `asks a car in the way that all of them know`() {
        val code = CarWatch::class.java.getResourceAsStream("CarWatch.class")!!.readBytes().toString(Charsets.ISO_8859_1)

        assertTrue("getCarManager" in code)
        assertFalse("(Ljava/lang/Class;)Ljava/lang/Object;" in code)
    }
}
