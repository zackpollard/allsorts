package io.github.zackpollard.everyfin

import org.junit.Assert.assertEquals
import org.junit.Test

class KindTest {
    @Test
    fun `a television is one, whatever else it has`() {
        assertEquals(Kind.TV, choose(isTelevision = true, width = 540))
        assertEquals(Kind.TV, choose(isTelevision = true, isComputer = true, width = 1080))
    }

    @Test
    fun `without a touchscreen it is a box at a television`() = assertEquals(Kind.TV, choose(hasTouch = false, width = 720))

    @Test
    fun `a laptop without a touchscreen is none`() =
        assertEquals(Kind.TABLET, choose(hasTouch = false, isComputer = true, width = 800))

    @Test
    fun `phones and tablets part where Android does`() {
        assertEquals(Kind.PHONE, choose(width = 411))
        assertEquals(Kind.PHONE, choose(width = 599))
        assertEquals(Kind.TABLET, choose(width = 600))
    }

    @Test
    fun `what folds is a phone, also while it is unfolded`() = assertEquals(Kind.PHONE, choose(hasHinge = true, width = 673))

    private fun choose(
        isTelevision: Boolean = false,
        hasTouch: Boolean = true,
        isComputer: Boolean = false,
        hasHinge: Boolean = false,
        width: Int,
    ) = chooseKind(isTelevision, hasTouch, isComputer, hasHinge, width)
}
