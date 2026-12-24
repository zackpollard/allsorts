package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Test

class NetworkTest {
    @Test
    fun `what is counted costs something`() = assertEquals("costly", networkKindOf(isMetered = true, isMeteredForNow = true))

    @Test
    fun `what is not counted is free`() = assertEquals("free", networkKindOf(isMetered = false, isMeteredForNow = true))

    @Test
    fun `so is what is not counted for a while`() =
        assertEquals("free", networkKindOf(isMetered = true, isMeteredForNow = false))
}
