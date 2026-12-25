package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Test

class CarWatchTest {
    @Test
    fun `is parked only where the car says so`() {
        assertEquals(listOf("parked", "driving", "unknown"), listOf(false, true, null).map(::readCar))
    }
}
