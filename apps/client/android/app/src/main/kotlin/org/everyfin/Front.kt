package org.everyfin

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.hardware.display.DisplayManager
import android.view.Display

/**
 * The page of the app, for as long as there is one. The program can go on without it, so nothing else keeps hold of a page. What
 * something wants of the window is asked for here, and a page that comes later gets it as well.
 */
class Front(private val app: Context) {
    private val wishes = LinkedHashMap<String, (Activity) -> Unit>()

    @Volatile
    var page: Activity? = null
        private set

    /** The screen that the app is on. */
    @Suppress("DEPRECATION")
    val screen: Display
        get() = page?.windowManager?.defaultDisplay
            ?: app.getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)

    /** Whether that is in a car, its own or one that a phone brings the app to. What would lie beside the app has no place there. */
    var isInCar = isInCar(app)

    fun take(page: Activity) {
        this.page = page
        renew()
    }

    /** Wishes what has been wished for once more. */
    fun renew() {
        page?.let { page -> wishes.values.forEach { it(page) } }
    }

    fun drop() {
        page = null
    }

    /** Holds until something else is wanted [about] the same. */
    fun want(about: String, wish: (Activity) -> Unit) {
        wishes[about] = wish
        page?.let(wish)
    }

    /** Returns whether it opened. Android lets no app show another one that is not in sight itself. */
    fun open(place: Intent): Boolean {
        val page = page ?: return false

        return try {
            page.startActivity(place)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}
