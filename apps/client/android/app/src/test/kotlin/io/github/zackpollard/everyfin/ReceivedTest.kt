package io.github.zackpollard.everyfin

import org.junit.Assert.assertEquals
import org.junit.Test

class ReceivedTest {
    private var now = 0L
    private val sut = Received { now }

    @Test
    fun `it knows for how long something came in, and not only how much`() {
        sut.begin()
        now += 300
        sut.add(5_000)
        sut.add(4_000)
        sut.end()
        now += 2_000

        assertEquals(9_000, sut.bytes)
        assertEquals(300, sut.busyMs)
    }

    @Test
    fun `what is under way counts already, and two at once count once`() {
        sut.begin()
        now += 100
        sut.begin()
        now += 100
        assertEquals(200, sut.busyMs)

        sut.end()
        now += 50
        sut.end()
        now += 1_000

        assertEquals(250, sut.busyMs)
    }
}
