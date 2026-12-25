package io.github.zackpollard.everyfin

import android.app.Activity
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout

/**
 * How long the picture and the rate of the screen stay once nothing follows. When someone begins another video within that, a
 * TV that shows HDR or has changed its rate does not go black in between.
 */
const val LINGER_MS = 1500L

/**
 * Where videos are shown: a layer of its own below the app, which leaves a hole for it. Only that way the chip for the screen
 * gets the pictures as they come out of the decoder, in HDR and in 4K while the app is drawn in less. All of this is for the
 * main thread.
 */
class Picture {
    private val main = Handler(Looper.getMainLooper())
    private val hide = Runnable { isWanted = false }
    private var view: SurfaceView? = null
    private var hole: FrameLayout.LayoutParams? = null
    private var isWanted = false
        set(value) {
            field = value
            change()
        }

    /** Whether anybody may see one. It is gone at once when nobody may. */
    var isAllowed = true
        set(value) {
            field = value
            change()
        }

    /** Where it is in the window, which can be beyond its edges. */
    val bounds get() = hole?.run { Rect(leftMargin, topMargin, leftMargin + width, topMargin + height) }

    /** Hears whenever that is somewhere else. */
    var onPlace: () -> Unit = {}

    /** Hears of each new surface, and with null before it goes. Nothing may draw on that one once this returns. */
    var onSurface: (Surface?) -> Unit = {}

    /** A page that comes later has the picture where the one before had it. That one is not heard any more. */
    fun putBelow(page: Activity) {
        val before = view
        val next = SurfaceView(page)
        view = next
        change()
        next.holder.addCallback(object : SurfaceHolder.Callback {
            override fun surfaceCreated(holder: SurfaceHolder) = tell(holder.surface)

            override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit

            override fun surfaceDestroyed(holder: SurfaceHolder) = tell(null)

            private fun tell(surface: Surface?) {
                if (view === next) {
                    onSurface(surface)
                }
            }
        })
        if (before != null) {
            onSurface(null)
        }
        hole?.let(next::setLayoutParams)
        page.findViewById<ViewGroup>(android.R.id.content).addView(next, 0)
    }

    /** Until another page brings a view, there is nowhere to show anything. */
    fun takeAway() {
        isWanted = false
        view = null
        onSurface(null)
    }

    fun show() {
        main.removeCallbacks(hide)
        isWanted = true
    }

    private fun change() {
        view?.visibility = if (isWanted && isAllowed) View.VISIBLE else View.GONE
    }

    fun leave() {
        main.removeCallbacks(hide)
        main.postDelayed(hide, LINGER_MS)
    }

    /** The picture fills this, whatever its own shape is. It may reach past the edges of the screen. */
    fun place(left: Int, top: Int, width: Int, height: Int) {
        hole = FrameLayout.LayoutParams(width, height).apply {
            leftMargin = left
            topMargin = top
        }
        view?.layoutParams = hole
        onPlace()
    }
}
