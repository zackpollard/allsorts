package io.github.zackpollard.everyfin

import android.view.OrientationEventListener.ORIENTATION_UNKNOWN
import org.junit.Assert.assertEquals
import org.junit.Test

class TurnTest {
    @Test
    fun `a phone lies on either of its long sides`() {
        val held = listOf(0, 20, 70, 90, 110, 180, 250, 270, 290, 340, 359)
        assertEquals(
            listOf(false, false, true, true, true, false, true, true, true, false, false),
            held.map { isHeldLying(it, isMadeLying = false) },
        )
    }

    @Test
    fun `a tablet that is made to lie counts the other way`() {
        assertEquals(listOf(true, false, true), listOf(0, 90, 180).map { isHeldLying(it, isMadeLying = true) })
    }

    @Test
    fun `on the way between two sides, and on a table, nobody can tell`() {
        assertEquals(listOf(null, null, null, null), listOf(45, 135, 315, ORIENTATION_UNKNOWN).map { isHeldLying(it, false) })
    }
}
