package org.everyfin

import android.content.Context
import android.hardware.display.DisplayManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Display
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Where Android Auto tells every app whether it shows something in a car, and what it says then. */
private const val CONNECTION = "androidx.car.app.connection"
private const val CONNECTION_STATE = "CarConnectionState"
private const val NOT_CONNECTED = 0

/**
 * What a phone knows of the car on whose screen it shows the app. Android Auto does so while that is parked and takes the app out of
 * sight once it is not, but never says why. So the [isSeen] page is one half, and that the phone [isStill] is the other. After it
 * [hasMoved] in front of everybody's eyes the car may as well wait at a light.
 */
fun readCarScreen(isThere: Boolean, isSeen: Boolean, isStill: Boolean, hasMoved: Boolean) = when {
    !isThere -> CarState.AWAY
    !isSeen -> CarState.UNKNOWN
    !isStill -> CarState.MOVING
    hasMoved -> CarState.STILL
    else -> CarState.PARKED
}

/**
 * The screen of a car that a phone brings this app to, with Android Auto. On a phone without one this only looks which screen the page
 * is on, and [onPlace] hears whenever that is in a car or no longer. [onPicture] hears before Dart does whether anybody may see a
 * picture. The names are those of `android_car.dart`.
 */
class CarScreen(
    private val app: Context,
    private val front: Front,
    messenger: BinaryMessenger,
    private val onPlace: () -> Unit,
    private val onPicture: (maySee: Boolean) -> Unit,
) : CarNews {
    private val channel = MethodChannel(messenger, "client/car")
    private val main = Handler(Looper.getMainLooper())
    private val stillness = StillnessWatch(app, ::onStillness)
    private val displays = app.getSystemService(DisplayManager::class.java)
    private val goings = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = Unit

        override fun onDisplayChanged(id: Int) = Unit

        override fun onDisplayRemoved(id: Int) {
            if (id == place) {
                isGone = true
                renew()
            }
        }
    }

    /** The screen that the page was on when somebody last saw it. */
    private var place = Display.DEFAULT_DISPLAY
    private var isSeen = false

    /** Whether that screen is no more. The page may be over by then, or lie on the phone where nobody sees it. */
    private var isGone = false
    private var hasMoved = false

    override var state = CarState.AWAY
        private set
    override val takesPage get() = front.isInCar

    override fun onChange() {
        if (isSeen) {
            onSight(isSeen = true)
        }
    }

    override fun onSight(isSeen: Boolean) {
        this.isSeen = isSeen
        if (isSeen && (isGone || front.screen.displayId != place)) {
            move(front.screen.displayId)
        }
        renew()
    }

    private fun move(to: Int) {
        displays.unregisterDisplayListener(goings)
        place = to
        isGone = false
        // Any other screen counts as that of a car until Android Auto has said that it has none.
        settle(isInCar = to != Display.DEFAULT_DISPLAY)
        if (front.isInCar) {
            displays.registerDisplayListener(goings, main)
            Thread {
                if (!mayBeInCar()) {
                    main.post {
                        if (place == to) {
                            settle(isInCar = false)
                            renew()
                        }
                    }
                }
            }.start()
        }
    }

    private fun settle(isInCar: Boolean) {
        if (isInCar != front.isInCar) {
            front.isInCar = isInCar
            onPlace()
        }
    }

    /** Only a clear answer that there is no car counts as one, and that Android Auto is not on this phone. */
    private fun mayBeInCar(): Boolean {
        app.packageManager.resolveContentProvider(CONNECTION, 0) ?: return false

        return try {
            app.contentResolver.query(Uri.parse("content://$CONNECTION"), arrayOf(CONNECTION_STATE), null, null, null)
                ?.use { if (it.moveToFirst()) it.getInt(0) else null } != NOT_CONNECTED
        } catch (_: RuntimeException) {
            true
        }
    }

    private fun onStillness() {
        hasMoved = hasMoved || !stillness.isStill
        renew()
    }

    private fun renew() {
        val isThere = front.isInCar && !isGone
        if (!isThere || !isSeen) {
            hasMoved = false
        }
        stillness.isOn = isThere && isSeen
        val next = readCarScreen(isThere, isSeen, stillness.isStill, hasMoved)
        if (next == state) {
            return
        }

        state = next
        onPicture(next.maySee)
        channel.invokeMethod("change", next.word)
    }

    override fun close() {
        stillness.isOn = false
        displays.unregisterDisplayListener(goings)
    }
}
