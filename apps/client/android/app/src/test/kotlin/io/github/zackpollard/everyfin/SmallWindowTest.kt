package io.github.zackpollard.everyfin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Android throws for a shape beyond these. */
private val ALLOWED = 1 / 2.39..2.39

class SmallWindowTest {
    @Test
    fun `has the shape of the picture`() {
        assertEquals(16.0 / 9, shapeOf(1920.0, 1080.0).ratio, 0.001)
        assertEquals(9.0 / 16, shapeOf(1080.0, 1920.0).ratio, 0.001)
    }

    @Test
    fun `is as wide or as high as Android lets it be for the others`() {
        for ((width, height) in listOf(2560.0 to 1070.0, 1920.0 to 696.0, 400.0 to 1200.0, 100.0 to 1.0)) {
            assertTrue("$width x $height", shapeOf(width, height).ratio in ALLOWED)
        }
    }

    private val Pair<Int, Int>.ratio get() = first.toDouble() / second
}
