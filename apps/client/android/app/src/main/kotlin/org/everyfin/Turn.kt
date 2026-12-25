package org.everyfin

import android.content.Context
import android.content.pm.ActivityInfo
import android.provider.Settings
import android.view.OrientationEventListener

/** From so many degrees beside a side on, somebody is on the way to the next one. */
private const val LEANING = 25

/**
 * Whether somebody holds a device lying that is turned by so many [degrees] from how it was made. Null on the way between the two,
 * and on a table.
 */
fun isHeldLying(degrees: Int, isMadeLying: Boolean): Boolean? {
    val side = (degrees + LEANING) % 90 <= 2 * LEANING
    return if (degrees == OrientationEventListener.ORIENTATION_UNKNOWN || !side) null
    else ((degrees + LEANING) / 90 % 2 == 1) != isMadeLying
}

/**
 * Turns the app for whoever asks for it with a button. Once they hold the device like that it goes by their hand again, where they
 * have that switched on: so a video that was turned by the button comes back with the phone.
 */
class Turn(private val app: Context, private val front: Front) {
    private var isLying = false

    private val hand = object : OrientationEventListener(app) {
        override fun onOrientationChanged(degrees: Int) {
            if (isHeldLying(degrees, isMadeLying()) == isLying) {
                letGo()
            }
        }
    }

    /** Lying is either way round, as it is held. */
    fun to(isLying: Boolean) {
        this.isLying = isLying
        want(if (isLying) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT)
        if (Settings.System.getInt(app.contentResolver, Settings.System.ACCELEROMETER_ROTATION, 0) == 1) {
            hand.enable()
        }
    }

    fun letGo() {
        hand.disable()
        want(ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED)
    }

    fun close() = hand.disable()

    /** The screen of a car does not turn, and would leave half of itself black. */
    private fun want(orientation: Int) = front.want("turn") {
        it.requestedOrientation = if (front.isInCar) ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED else orientation
    }

    /** Some tablets are, and count from there. */
    private fun isMadeLying() = front.screen.mode.run { physicalWidth > physicalHeight }
}
