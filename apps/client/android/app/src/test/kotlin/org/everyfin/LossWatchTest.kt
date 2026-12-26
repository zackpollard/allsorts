package org.everyfin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LossWatchTest {
    private val sut = LossWatch()
    private val unknown = Loss("There is no decoder")
    private val away = Loss("The receiver is away", mayComeBack = true)

    /** What it says every second. */
    private fun watch(vararg losses: Loss?, isBegun: Boolean = false, isScreenBusy: (second: Int) -> Boolean = { false }) =
        losses.mapIndexed { second, loss -> sut.judge(second * 1_000L, loss, isBegun, isScreenBusy(second)) }

    @Test
    fun `what the device does not know is refused at once, before the video begins`() {
        assertEquals(listOf(Verdict.REFUSE), watch(unknown))
        assertEquals(listOf(Verdict.REFUSE), watch(unknown) { true })
        assertFalse(sut.isWaiting)
    }

    @Test
    fun `a chip that may have failed for another reason says nothing about the file`() {
        assertEquals(listOf(Verdict.FAIL), watch(unknown.copy(isAboutFile = false)))
    }

    @Test
    fun `what a receiver takes may come back, and says nothing about the file when it does not`() {
        assertEquals(listOf(Verdict.WAIT, Verdict.WAIT, Verdict.WHOLE), watch(away, away, null))
        assertEquals(listOf(Verdict.WAIT, Verdict.WAIT, Verdict.WAIT, Verdict.FAIL), watch(away, away, away, away))
    }

    @Test
    fun `nobody counts the time in which the screen changes, as the cable is dead then`() {
        val verdicts = watch(away, away, away, away, away, away, away, away) { it < 4 }

        assertEquals(7, verdicts.indexOf(Verdict.FAIL))
        assertEquals(setOf(Verdict.WAIT), verdicts.take(7).toSet())
    }

    @Test
    fun `whatever goes while the video plays may come back`() {
        assertEquals(listOf(Verdict.WAIT, Verdict.WHOLE), watch(unknown, null, isBegun = true))
        assertEquals(Verdict.WAIT, sut.judge(9_000, unknown, isBegun = true, isScreenBusy = false))
        assertTrue(sut.isWaiting)
        assertEquals(Verdict.FAIL, sut.judge(12_000, unknown, isBegun = true, isScreenBusy = false))
        assertFalse(sut.isWaiting)
    }
}
