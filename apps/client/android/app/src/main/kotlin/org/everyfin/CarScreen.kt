package org.everyfin

import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Handler
import android.os.Looper
import android.view.Display
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The screen of a car that a phone brings this app to, with Android Auto. On a phone without one this only looks which screen the page
 * is on, and [onPlace] hears whenever that is in a car or no longer. [onPicture] hears before Dart does whether anybody may see a
 * picture. The names are those of `android_car.dart`.
 */
class CarScreen(
    app: Context,
    private val front: Front,
    messenger: BinaryMessenger,
    private val onPlace: () -> Unit,
    private val onPicture: (maySee: Boolean) -> Unit,
) : CarNews {
    private val channel = MethodChannel(messenger, "client/car")
    private val main = Handler(Looper.getMainLooper())
    private val stay = CarStay()
    private val stillness = StillnessWatch(app, ::onStillness)
    private val connection = CarConnection(app) {
        stay.hear(it)
        renew()
    }
    private val displays = app.getSystemService(DisplayManager::class.java)
    private val goings = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = Unit

        override fun onDisplayChanged(id: Int) = Unit

        override fun onDisplayRemoved(id: Int) {
            if (id == place) {
                stay.lose()
                connection.ask()
                renew()
            }
        }
    }

    /** The screen that the page was on when somebody last saw it. */
    private var place = Display.DEFAULT_DISPLAY

    /** Whether Android says nothing of that screen to apps that are not on it. It never brings a page from such a one to the phone. */
    private var isPrivate = false

    /** Whether anybody has to say what becomes of that. */
    private var isListening = false
        set(value) {
            if (value == field) {
                return
            }

            field = value
            connection.isOn = value
            if (value) displays.registerDisplayListener(goings, main) else displays.unregisterDisplayListener(goings)
        }

    override var state = CarState.AWAY
        private set
    override val takesPage get() = place != Display.DEFAULT_DISPLAY && state != CarState.AWAY

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ask" -> {
                    stay.ask()
                    renew()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onChange() {
        if (stay.isSeen) {
            onSight(isSeen = true)
        }
    }

    override fun onSight(isSeen: Boolean) {
        if (isSeen) {
            look()
            connection.ask()
        }
        stay.see(isSeen)
        renew()
    }

    private fun look() {
        val screen = front.screen
        val now = screen.displayId
        if (now == place) {
            return
        }

        if (!isPrivate && displays.getDisplay(place) == null) {
            stay.lose()
        }
        stay.arrive(isHome = now == Display.DEFAULT_DISPLAY)
        place = now
        isPrivate = screen.flags and Display.FLAG_PRIVATE != 0
        stillness.isOn = false
    }

    private fun onStillness() {
        stay.feel(stillness.isStill, stillness.hasMoved)
        renew()
    }

    private fun renew() {
        stillness.isOn = stay.isWatched
        isListening = stay.isOpen
        val next = stay.state
        if (next == state) {
            return
        }

        state = next
        onPicture(next.maySee)
        if (next.isInCar != front.isInCar) {
            front.isInCar = next.isInCar
            onPlace()
        }
        channel.invokeMethod("change", next.word)
    }

    override fun close() {
        channel.setMethodCallHandler(null)
        stillness.isOn = false
        isListening = false
    }
}
