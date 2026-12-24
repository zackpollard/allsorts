package io.github.zackpollard.allsorts

import androidx.media3.session.CommandButton
import org.junit.Assert.assertEquals
import org.junit.Test

class ButtonsTest {
    @Test
    fun `has a sign of its own for each speed that can be chosen`() {
        val signs = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f).map(::findSpeedSign)

        assertEquals(7, signs.toSet().size)
        assertEquals(false, CommandButton.ICON_PLAYBACK_SPEED in signs)
        assertEquals(CommandButton.ICON_PLAYBACK_SPEED, findSpeedSign(1.1f))
    }

    @Test
    fun `has a sign for each way to repeat`() {
        assertEquals(
            listOf(CommandButton.ICON_REPEAT_OFF, CommandButton.ICON_REPEAT_ALL, CommandButton.ICON_REPEAT_ONE),
            listOf("RepeatNone", "RepeatAll", "RepeatOne").map(::findRepeatSign),
        )
    }
}
