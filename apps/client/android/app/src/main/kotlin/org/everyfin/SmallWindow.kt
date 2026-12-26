package org.everyfin

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Rational
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Android refuses a window that is any wider or higher than this. */
private const val WIDEST = 2.39
private const val PRECISION = 10_000

/** The shape of the window, as near to that of the picture as Android has it. */
fun shapeOf(width: Double, height: Double): Pair<Int, Int> {
    val shape = (width / height).coerceIn(1 / WIDEST + 1.0 / PRECISION, WIDEST - 1.0 / PRECISION)
    return (shape * PRECISION).toInt() to PRECISION
}

/** Whether this device has such a window, and lets apps into it. In a car it would lie beside what is made for driving. */
fun hasSmallWindow(app: Context) = Build.VERSION.SDK_INT >= 26 &&
    app.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE) &&
    !isInCar(app)

/** The video in a small window in front of other apps. The names are those of `host_small_window.dart`. */
@RequiresApi(26)
class SmallWindow(private val front: Front, private val picture: Picture, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "client/small_window")

    /** Null while nothing plays that would go on there. */
    private var shape: Rational? = null

    init {
        picture.onPlace = { if (shape != null) renew() }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "offer" -> {
                    val size = call.arguments as List<*>?
                    offer(size?.let { (width, height) -> shapeOf(width as Double, height as Double) })
                    result.success(null)
                }
                "enter" -> result.success(front.page?.takeUnless { front.isInCar }?.let(::enter) ?: false)
                // Only the system ends it here: the app is itself in that window.
                "leave" -> result.success(null)
                else -> result.notImplemented()
            }
        }
    }

    private fun offer(size: Pair<Int, Int>?) {
        shape = size?.let { (width, height) -> Rational(width, height) }
        renew()
    }

    private fun renew() = front.want("small window") { it.setPictureInPictureParams(describe()) }

    /** Android would have it on the phone, or before what the car shows while it drives. */
    private val mayOpen get() = shape != null && !front.isInCar

    /** From 12 on Android goes there by itself, and lets the window grow out of the place that the picture has. */
    private fun describe() = PictureInPictureParams.Builder().apply {
        shape?.let(::setAspectRatio)
        picture.bounds?.let(::setSourceRectHint)
        if (Build.VERSION.SDK_INT >= 31) {
            setAutoEnterEnabled(mayOpen)
        }
    }.build()

    /** Somebody is leaving the app for another one. */
    fun onLeaving(page: Activity) {
        if (Build.VERSION.SDK_INT < 31 && mayOpen) {
            enter(page)
        }
    }

    fun onChange(isOn: Boolean) = channel.invokeMethod("change", isOn)

    /** Android throws where the owner of the device wants none, or where the app is not in front. */
    private fun enter(page: Activity) = try {
        page.enterPictureInPictureMode(describe())
    } catch (_: IllegalStateException) {
        false
    }
}
