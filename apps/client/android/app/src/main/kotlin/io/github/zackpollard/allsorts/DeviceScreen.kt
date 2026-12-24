package io.github.zackpollard.allsorts

import android.app.Activity
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.view.Surface

/** The rate of the screen that the app is on. All of this is for the main thread. */
class DeviceScreen(private val activity: Activity) : RateControl {
    private val main = Handler(Looper.getMainLooper())
    private val displays = activity.getSystemService(DisplayManager::class.java)
    private val changes = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = Unit

        override fun onDisplayRemoved(id: Int) = Unit

        override fun onDisplayChanged(id: Int) {
            onChange?.invoke()
        }
    }
    private var pictures: Float? = null

    /** What the pictures are shown on, which tells newer versions of Android how many there are. */
    var surface: Surface? = null
        set(value) {
            field = value
            tellSurface()
        }

    override val mode get() = activity.screen.mode.toScreenMode()
    override val modes get() = activity.screen.supportedModes.map { it.toScreenMode() }
    override val isLedByPicture = Build.VERSION.SDK_INT >= 31

    override val mayGoBlack
        get() = Build.VERSION.SDK_INT < 31 ||
            displays.matchContentFrameRateUserPreference == DisplayManager.MATCH_CONTENT_FRAMERATE_ALWAYS

    override var onChange: (() -> Unit)? = null
        set(value) {
            field = value
            if (value == null) displays.unregisterDisplayListener(changes) else displays.registerDisplayListener(changes, main)
        }

    override fun ask(pictures: Float?, mode: ScreenMode?) {
        this.pictures = pictures
        tellSurface()
        val id = mode?.id ?: 0
        val now = activity.window.attributes
        if (!isLedByPicture && now.preferredDisplayModeId != id) {
            activity.window.attributes = now.apply { preferredDisplayModeId = id }
        }
    }

    private fun tellSurface() {
        val target = surface?.takeIf(Surface::isValid) ?: return
        val rate = pictures ?: 0f
        val how = if (pictures == null) Surface.FRAME_RATE_COMPATIBILITY_DEFAULT else Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE
        when {
            Build.VERSION.SDK_INT >= 31 -> target.setFrameRate(rate, how, Surface.CHANGE_FRAME_RATE_ALWAYS)
            Build.VERSION.SDK_INT == 30 -> target.setFrameRate(rate, how)
        }
    }

    override fun later(ms: Long, run: Runnable) {
        main.postDelayed(run, ms)
    }

    override fun cancel(run: Runnable) = main.removeCallbacks(run)

    private fun Display.Mode.toScreenMode() = ScreenMode(modeId, physicalWidth, physicalHeight, refreshRate)
}
