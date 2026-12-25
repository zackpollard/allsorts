package io.github.zackpollard.everyfin

import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.hardware.display.DisplayManager
import android.util.DisplayMetrics
import android.view.Display

/** From here on Android itself takes a screen for that of a tablet, and turns no app on it any more. In points of the screen. */
const val TABLET_WIDTH = 600

/** What the app runs on. Dart has the same words in `DeviceKind`. */
enum class Kind {
    TV,
    PHONE,
    TABLET,
    ;

    val word = name.lowercase()
}

/** The [width] is that of its shorter side. What folds is a phone, also while it is unfolded. */
fun chooseKind(isTelevision: Boolean, hasTouch: Boolean, isComputer: Boolean, hasHinge: Boolean, width: Int) = when {
    isTelevision || !hasTouch && !isComputer -> Kind.TV
    hasHinge || width < TABLET_WIDTH -> Kind.PHONE
    else -> Kind.TABLET
}

fun findKind(app: Context): Kind {
    fun has(what: String) = app.packageManager.hasSystemFeature(what)
    val now = app.resources.configuration
    val mode = now.uiMode and Configuration.UI_MODE_TYPE_MASK
    return chooseKind(
        isTelevision = mode == Configuration.UI_MODE_TYPE_TELEVISION || has(PackageManager.FEATURE_LEANBACK),
        // A box at a TV may name one among its features, so that shops hold back no apps from it. This goes by what is connected.
        hasTouch = now.touchscreen != Configuration.TOUCHSCREEN_NOTOUCH,
        isComputer = has(PackageManager.FEATURE_PC),
        hasHinge = has(PackageManager.FEATURE_SENSOR_HINGE_ANGLE),
        width = findScreenWidth(app),
    )
}

/** Of the shorter side of the whole screen, in points. What the app is told about itself is only its part of it. */
@Suppress("DEPRECATION")
fun findScreenWidth(app: Context): Int {
    val whole = DisplayMetrics()
    app.getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY).getRealMetrics(whole)
    return (minOf(whole.widthPixels, whole.heightPixels) / whole.density).toInt()
}
