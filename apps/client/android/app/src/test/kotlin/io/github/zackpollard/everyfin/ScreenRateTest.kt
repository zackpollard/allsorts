package io.github.zackpollard.everyfin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private val sixty = ScreenMode(id = 1, width = 3840, height = 2160, rate = 60f)
private val fifty = sixty.copy(id = 2, rate = 50f)
private val cinema = sixty.copy(id = 3, rate = 24f)

/** A screen whose time only goes on with [pass]. It changes when a test says so. */
private class FakeScreen(override val isLedByPicture: Boolean, override val mayGoBlack: Boolean) : RateControl {
    override var mode = sixty
        set(value) {
            field = value
            onChange?.invoke()
        }
    override val modes = listOf(sixty, fifty, cinema)
    override var onChange: (() -> Unit)? = null
    var asked: Pair<Float?, ScreenMode?> = null to null
    private var now = 0L
    private val waiting = mutableListOf<Pair<Long, Runnable>>()

    override fun ask(pictures: Float?, mode: ScreenMode?) {
        asked = pictures to mode
    }

    override fun later(ms: Long, run: Runnable) {
        waiting += now + ms to run
    }

    override fun cancel(run: Runnable) {
        waiting.removeAll { it.second == run }
    }

    fun pass(ms: Long) {
        now += ms
        waiting.filter { it.first <= now }.also(waiting::removeAll).forEach { it.second.run() }
    }
}

class ScreenRateTest {
    private var settled = 0

    private fun newScreen(isLedByPicture: Boolean = false, mayGoBlack: Boolean = true) = FakeScreen(isLedByPicture, mayGoBlack)

    private fun newRate(screen: FakeScreen) = ScreenRate(screen) { settled++ }

    @Test
    fun `a film waits until the screen has changed for it, and is no longer black`() {
        val screen = newScreen()

        assertTrue(newRate(screen).follow(24f))
        assertEquals(24f to cinema, screen.asked)
        screen.pass(1_000)
        screen.mode = cinema
        screen.pass(1_900)
        assertEquals(0, settled)
        screen.pass(100)

        assertEquals(1, settled)
        assertNull(screen.onChange)
    }

    @Test
    fun `a film does not wait for a screen that does not change after all`() {
        val screen = newScreen()
        newRate(screen).follow(24f)

        screen.pass(1_500)

        assertEquals(1, settled)
    }

    @Test
    fun `newer versions only begin to change once there is a picture`() {
        val screen = newScreen(isLedByPicture = true)
        val sut = newRate(screen)
        assertTrue(sut.follow(24f))
        screen.pass(10_000)
        assertEquals(0, settled)

        sut.onFirstPicture()
        screen.pass(1_500)

        assertEquals(1, settled)
    }

    @Test
    fun `between two films nothing changes, however long that takes`() {
        val screen = newScreen()
        val sut = newRate(screen)
        sut.follow(24f)
        screen.mode = cinema
        screen.pass(2_000)

        sut.onClosed()
        screen.pass(60_000)

        assertEquals(24f to cinema, screen.asked)
        assertFalse(sut.follow(24f))
    }

    @Test
    fun `the screen goes back a moment after the last film, unless there is another one`() {
        val screen = newScreen()
        val sut = newRate(screen)
        sut.follow(24f)
        sut.onClosed()
        assertTrue(sut.isHeld)

        sut.rest()
        screen.pass(1_400)
        sut.follow(50f)
        screen.pass(10_000)
        assertEquals(50f to fifty, screen.asked)

        sut.onClosed()
        sut.rest()
        screen.pass(1_500)
        assertEquals(null to null, screen.asked)
        assertFalse(sut.isHeld)
    }

    @Test
    fun `nobody waits any more for a film that was closed before its first picture`() {
        val screen = newScreen(isLedByPicture = true)
        val sut = newRate(screen)
        sut.follow(24f)

        sut.onClosed()

        assertNull(screen.onChange)
        sut.onFirstPicture()
        screen.pass(10_000)
        assertEquals("a theme video has a first picture, too", 0, settled)
    }

    @Test
    fun `nothing is left waiting once the app is over`() {
        val screen = newScreen()
        val sut = newRate(screen)
        sut.follow(24f)
        sut.close()

        assertNull(screen.onChange)
        screen.pass(10_000)
        assertEquals(0, settled)
    }

    @Test
    fun `a film begins at once where nothing changes`() {
        assertFalse("it suits already", newRate(newScreen()).follow(30f))
        assertFalse("nothing suits", newRate(newScreen()).follow(17f))
        assertFalse("the person does not want it", newRate(newScreen(mayGoBlack = false)).follow(24f))
    }
}
