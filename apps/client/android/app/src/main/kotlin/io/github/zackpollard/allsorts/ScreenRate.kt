package io.github.zackpollard.allsorts

import android.app.Activity
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.view.Surface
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
}

/** The one in which a film moves evenly. Null when it does so in none of them. */
fun chooseMode(all: List<ScreenMode>, now: ScreenMode, pictures: Float): ScreenMode? {
    val even = all.filter { it.isAsLargeAs(now) && it.findTurns(pictures) != null }
    val calm = even.filter { it.rate <= FAST_ENOUGH }
    val turns = (calm.ifEmpty { even }).mapNotNull { it.findTurns(pictures) }
    val best = if (calm.isEmpty()) turns.minOrNull() else turns.maxOrNull()
    return even.filter { it.findTurns(pictures) == best }.minByOrNull { abs(it.rate / pictures / best!! - 1) }
}

/**
 * Has the screen show as many pictures a second as the film has. Many TVs are black for a moment then, so whoever plays the
 * film waits until [onSettled]. All of this is for the main thread.
 */
class ScreenRate(private val activity: Activity, private val onSettled: () -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private val displays = activity.getSystemService(DisplayManager::class.java)
    private val settle = Runnable {
        isAwaited = false
        displays.unregisterDisplayListener(changes)
        onSettled()
    }
    private val goBack = Runnable {
        pictures = null
        applyToSurface()
        prefer(null)
    }
    private val changes = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = Unit

        override fun onDisplayRemoved(id: Int) = Unit

        override fun onDisplayChanged(id: Int) {
            val rate = pictures ?: return
            if (isAwaited && activity.screen.mode.toScreenMode().findTurns(rate) != null) {
                isAwaited = false
                settleIn(SETTLE_MS)
            }
        }
    }
    private var pictures: Float? = null
    private var surface: Surface? = null

    /** Whether the screen was told to change and has not yet. */
    private var isAwaited = false

    /** Returns whether the screen changes for it. */
    fun follow(rate: Float): Boolean {
        main.removeCallbacks(goBack)
        pictures = rate
        applyToSurface()
        val now = activity.screen.mode.toScreenMode()
        if (now.findTurns(rate) != null) {
            return false
        }

        val mode = chooseMode(activity.screen.supportedModes.map { it.toScreenMode() }, now, rate)
        prefer(mode)
        if (mode == null || !mayGoBlack) {
            return false
        }

        isAwaited = true
        displays.registerDisplayListener(changes, main)
        if (!isLedByPicture) {
            settleIn(BEGIN_MS)
        }
        return true
    }

    fun onFirstPicture() {
        if (isAwaited && isLedByPicture) {
            settleIn(BEGIN_MS)
        }
    }

    /** The next film may be as fast. */
    fun leave() {
        main.removeCallbacks(goBack)
        main.postDelayed(goBack, LINGER_MS)
    }

    fun setSurface(next: Surface?) {
        surface = next
        applyToSurface()
    }

    private fun settleIn(ms: Long) {
        main.removeCallbacks(settle)
        main.postDelayed(settle, ms)
    }

    /** Newer versions find the right mode by themselves, once there is a picture to show in it. And people can forbid it. */
    private val isLedByPicture = Build.VERSION.SDK_INT >= 31
    private val mayGoBlack
        get() = Build.VERSION.SDK_INT < 31 ||
            displays.matchContentFrameRateUserPreference == DisplayManager.MATCH_CONTENT_FRAMERATE_ALWAYS

    private fun prefer(mode: ScreenMode?) {
        val id = mode?.id ?: 0
        val now = activity.window.attributes
        if (!isLedByPicture && now.preferredDisplayModeId != id) {
            activity.window.attributes = now.apply { preferredDisplayModeId = id }
        }
    }

    private fun applyToSurface() {
        val target = surface?.takeIf(Surface::isValid) ?: return
        val rate = pictures ?: 0f
        val how = if (pictures == null) Surface.FRAME_RATE_COMPATIBILITY_DEFAULT else Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE
        when {
            Build.VERSION.SDK_INT >= 31 -> target.setFrameRate(rate, how, Surface.CHANGE_FRAME_RATE_ALWAYS)
            Build.VERSION.SDK_INT == 30 -> target.setFrameRate(rate, how)
        }
    }

    private fun Display.Mode.toScreenMode() = ScreenMode(modeId, physicalWidth, physicalHeight, refreshRate)
}
