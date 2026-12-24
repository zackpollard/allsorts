package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Test

private const val NO_NAME = "android.media.session.MediaController"

class PlayServiceTest {
    @Test
    fun `lets in who Android trusts, whoever they say they are`() {
        for (version in listOf(25, 36)) {
            assertEquals(true, mayComeIn(isTrusted = true, "com.example.car", version))
            assertEquals(false, mayComeIn(isTrusted = false, "com.example.other", version))
            assertEquals(false, mayComeIn(isTrusted = false, "com.android.systemui", version))
        }
    }

    @Test
    fun `lets in who has no name only where Android gives none`() {
        assertEquals(listOf(true, true, false, false), listOf(25, 27, 28, 36).map { mayComeIn(isTrusted = false, NO_NAME, it) })
    }
}
