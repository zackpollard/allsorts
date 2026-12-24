package io.github.zackpollard.allsorts

import kotlin.math.abs
import kotlin.math.roundToInt

/** How far a rate may be off, so that 24 pictures a second do for a film with 23.976. One in 40 seconds stays a little longer. */
private const val TOLERANCE = 0.002f

/** Beyond this, a menu does not get any smoother, and cables get worse. */
private const val FAST_ENOUGH = 61f

/** By then a screen that was told to change its rate has begun to. */
private const val BEGIN_MS = 1_500L

/** How long it is black after that, as TVs do not say so. */
private const val SETTLE_MS = 2_000L

/** One of the ways in which the screen can be driven. */
data class ScreenMode(val id: Int, val width: Int, val height: Int, val rate: Float) {
    fun isAsLargeAs(other: ScreenMode) = width == other.width && height == other.height

    /** How often it shows each picture. Null when some would stay longer than others. */
    fun findTurns(pictures: Float): Int? {
        val turns = (rate / pictures).roundToInt()
        return turns.takeIf { it > 0 && abs(rate / pictures / it - 1) <= TOLERANCE }
    }

    /** Whether the screen can show more or fewer pictures a second than in this one, just as large. */
    fun hasOthers(all: List<ScreenMode>) = all.any { it.isAsLargeAs(this) && findTurns(it.rate) != 1 }
}

/** The one in which a film moves evenly. Null when it does so in none of them. */
fun chooseMode(all: List<ScreenMode>, now: ScreenMode, pictures: Float): ScreenMode? {
    val even = all.filter { it.isAsLargeAs(now) && it.findTurns(pictures) != null }
    val calm = even.filter { it.rate <= FAST_ENOUGH }
    val turns = (calm.ifEmpty { even }).mapNotNull { it.findTurns(pictures) }
    val best = if (calm.isEmpty()) turns.minOrNull() else turns.maxOrNull()
    return even.filter { it.findTurns(pictures) == best }.minByOrNull { abs(it.rate / pictures / best!! - 1) }
}

/** Just as large as [now], so that nothing on it changes its size. */
fun chooseQuickest(all: List<ScreenMode>, now: ScreenMode) = all.filter { it.isAsLargeAs(now) }.maxByOrNull { it.rate } ?: now

/** What [ScreenRate] needs of the device. */
interface RateControl {
    val mode: ScreenMode
    val modes: List<ScreenMode>

    /** Whether the device finds the mode by itself, once there is a picture to show in it. */
    val isLedByPicture: Boolean

    /** Whether the person lets the screen go black for this. */
    val mayGoBlack: Boolean

    /** Asks for a screen that suits so many [pictures] a second, and for the [mode] of it where the device finds none. */
    fun ask(pictures: Float?, mode: ScreenMode?)

    /** Hears of every change of the screen, until it is null again. */
    var onChange: (() -> Unit)?

    fun later(ms: Long, run: Runnable)

    fun cancel(run: Runnable)
}

/**
 * Has the screen show as many pictures a second as the film has. Many TVs are black for a moment then, so whoever plays the
 * film waits until [onSettled].
 */
class ScreenRate(private val screen: RateControl, private val onSettled: () -> Unit) {
    private val settle = Runnable {
        stopWaiting()
        onSettled()
    }
    private val goBack = Runnable {
        pictures = null
        screen.ask(null, null)
    }
    private var pictures: Float? = null

    /** Whether the screen stays as a film needed it, also when that one is over. */
    var isHeld = false
        private set

    /** Whether the screen was told to change and has not yet. */
    private var isAwaited = false

    /** Returns whether the screen changes for it. */
    fun follow(rate: Float): Boolean {
        screen.cancel(goBack)
        isHeld = true
        pictures = rate
        val now = screen.mode
        val mode = if (now.findTurns(rate) == null) chooseMode(screen.modes, now, rate) else now
        screen.ask(rate, mode)
        if (mode == null || mode == now || !screen.mayGoBlack) {
            return false
        }

        isAwaited = true
        screen.onChange = ::onChange
        if (!screen.isLedByPicture) {
            settleIn(BEGIN_MS)
        }
        return true
    }

    private fun onChange() {
        val rate = pictures ?: return
        if (isAwaited && screen.mode.findTurns(rate) != null) {
            isAwaited = false
            settleIn(SETTLE_MS)
        }
    }

    fun onFirstPicture() {
        if (isAwaited && screen.isLedByPicture) {
            settleIn(BEGIN_MS)
        }
    }

    /** The next film may be as fast, so nothing changes before [rest]. */
    fun onClosed() = stopWaiting()

    /** No film follows for now. */
    fun rest() {
        isHeld = false
        screen.cancel(goBack)
        screen.later(LINGER_MS, goBack)
    }

    /** The app is over. */
    fun close() {
        stopWaiting()
        screen.cancel(goBack)
    }

    private fun stopWaiting() {
        isAwaited = false
        screen.onChange = null
        screen.cancel(settle)
    }

    private fun settleIn(ms: Long) {
        screen.cancel(settle)
        screen.later(ms, settle)
    }
}
