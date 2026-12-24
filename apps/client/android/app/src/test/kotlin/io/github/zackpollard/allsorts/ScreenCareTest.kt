package io.github.zackpollard.allsorts

import android.view.WindowManager.LayoutParams
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenCareTest {
    @Test
    fun `half as bright for the eye is a quarter of the light`() = assertEquals(0.25f, lightOf(0.5), 0.001f)

    @Test
    fun `what was asked for is what it says afterwards`() {
        for (seen in listOf(0.1, 0.5, 0.75, 1.0)) {
            assertEquals(seen, seenOf(lightOf(seen)), 0.001)
        }
    }

    @Test
    fun `the screen is never off`() = assertTrue(lightOf(0.0) > 0)

    @Test
    fun `what lies beyond full is full`() = assertEquals(1f, lightOf(1.2))

    @Test
    fun `the window wants the light that somebody has set, and none otherwise`() {
        assertEquals(0.25f, lightFor(0.5, isSmall = false), 0.001f)
        assertEquals(LayoutParams.BRIGHTNESS_OVERRIDE_NONE, lightFor(null, isSmall = false))
    }

    @Test
    fun `in the small window it leaves the light to the app behind it`() =
        assertEquals(LayoutParams.BRIGHTNESS_OVERRIDE_NONE, lightFor(0.1, isSmall = true))

    @Test
    fun `phones turn when they are told to`() {
        assertTrue(canTurn(isInWindow = false, width = 411, android = 25))
        assertTrue(canTurn(isInWindow = false, width = 411, android = 36))
    }

    @Test
    fun `tablets do not from Android 16 on`() {
        assertTrue(canTurn(isInWindow = false, width = 600, android = 35))
        assertFalse(canTurn(isInWindow = false, width = 600, android = 36))
    }

    @Test
    fun `beside another app nothing turns`() = assertFalse(canTurn(isInWindow = true, width = 411, android = 30))

    private fun assertEquals(expected: Float, actual: Float) = assertEquals(expected, actual, 0f)
}
