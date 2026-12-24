package io.github.zackpollard.allsorts

import android.app.Activity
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
class Picture(activity: Activity) {
    private val view = SurfaceView(activity).apply { visibility = View.GONE }
    private val main = Handler(Looper.getMainLooper())
    private val hide = Runnable { view.visibility = View.GONE }

    /** Hears of each new surface, and with null before it goes. Nothing may draw on that one once this returns. */
    var onSurface: (Surface?) -> Unit = {}

    init {
        view.holder.addCallback(object : SurfaceHolder.Callback {
            override fun surfaceCreated(holder: SurfaceHolder) = onSurface(holder.surface)

            override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit

            override fun surfaceDestroyed(holder: SurfaceHolder) = onSurface(null)
        })
    }

    fun putBelow(app: ViewGroup) = app.addView(view, 0)

    fun show() {
        main.removeCallbacks(hide)
        view.visibility = View.VISIBLE
    }

    fun leave() {
        main.removeCallbacks(hide)
        main.postDelayed(hide, LINGER_MS)
    }

    /** The picture fills this, whatever its own shape is. It may reach past the edges of the screen. */
    fun place(left: Int, top: Int, width: Int, height: Int) {
        view.layoutParams = FrameLayout.LayoutParams(width, height).apply {
            leftMargin = left
            topMargin = top
        }
    }
}
