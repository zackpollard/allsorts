package io.github.zackpollard.allsorts

import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Surface
import android.view.Window

/** The rate of the screen that the app is on. All of this is for the main thread. */
class DeviceScreen(app: Context, private val front: Front) : RateControl {
    private val main = Handler(Looper.getMainLooper())
    private val displays = app.getSystemService(DisplayManager::class.java)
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

    override val mode get() = front.screen.mode.toScreenMode()
    override val modes get() = front.screen.findModes()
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
        if (!isLedByPicture) {
            front.want("mode") { it.window.preferMode(mode?.id ?: 0) }
        }
    }

    private fun Window.preferMode(id: Int) {
        val now = attributes
        if (now.preferredDisplayModeId != id) {
            attributes = now.apply { preferredDisplayModeId = id }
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
}
