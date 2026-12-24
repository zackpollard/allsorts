package io.github.zackpollard.allsorts

import android.app.Activity
import android.content.Context
import android.content.pm.ActivityInfo
import android.graphics.Color
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import android.view.WindowManager.LayoutParams
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** What Android takes for full brightness in its settings, and what it begins with. */
private const val FULL = 255
private const val HALF = 128

/** Below this some screens are off, and nobody finds the way back. */
private const val DIMMEST = 0.004f

/** Eyes see a dark screen that gets a little brighter much better than a bright one. The square is close to what they see. */
fun lightOf(seen: Double) = (seen * seen).toFloat().coerceIn(DIMMEST, 1f)

/**
 * What the window asks for. Android gives the whole screen the light of any window that is seen, so while this one is small and in
 * front of others it asks for none.
 */
fun lightFor(seen: Double?, isSmall: Boolean) =
    if (seen == null || isSmall) LayoutParams.BRIGHTNESS_OVERRIDE_NONE else lightOf(seen)

fun seenOf(light: Float) = sqrt(light.toDouble()).coerceIn(0.0, 1.0)

/** Whether Android turns the app when it asks. From 16 on it does not on what it takes for a tablet, and in a window never. */
fun canTurn(isInWindow: Boolean, width: Int, android: Int) = !isInWindow && (android < 36 || width < TABLET_WIDTH)

/** The screen of a device that somebody holds. The names are those of `android_screen_care.dart`. */
class ScreenCare(private val app: Context, private val front: Front, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "client/screen").also { it.setMethodCallHandler(this) }
    private val audio = app.getSystemService(AudioManager::class.java)

    init {
        front.want("room") { it.fillScreen() }
        showBars(true)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "describe" -> return result.success(describe())
            "getBrightness" -> return result.success(getBrightness())
            "getVolume" -> return result.success(getVolume())
            "turn" -> turn(call.arguments as String)
            "showBars" -> showBars(call.arguments as Boolean)
            "setBrightness" -> setBrightness(call.arguments as Double?)
            "setVolume" -> setVolume(call.arguments as Double)
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    fun tell() = channel.invokeMethod("change", describe())

    private fun describe() = mapOf(
        "canTurn" to canTurn(front.page?.isInMultiWindowMode ?: false, findScreenWidth(app), Build.VERSION.SDK_INT),
        "hasVolume" to !audio.isVolumeFixed,
    )

    /** Lying is either way round, as it is held. */
    private fun turn(turn: String) = front.want("turn") {
        it.requestedOrientation = when (turn) {
            "lying" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            "upright" -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            else -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }

    /** The app is always dark, so what stands in the bars is light, whatever the phone is set to. */
    private fun showBars(isOn: Boolean) = front.want("bars") {
        val bars = WindowCompat.getInsetsController(it.window, it.window.decorView)
        bars.isAppearanceLightStatusBars = false
        bars.isAppearanceLightNavigationBars = false
        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        val all = WindowInsetsCompat.Type.systemBars()
        if (isOn) bars.show(all) else bars.hide(all)
    }

    /**
     * Below the bars and beside the camera as well, however the device is held. Before Android 11 Flutter does not say where the
     * camera is, so a page that lies keeps clear of it there. Flutter also takes the buttons of Android for a keyboard then, until
     * it is asked again in a window that has a height.
     */
    @Suppress("DEPRECATION") // Android 15 and newer do without the colours.
    private fun Activity.fillScreen() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT < 30) {
            window.decorView.post(window.decorView::requestApplyInsets)
        } else {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            }
        }
    }

    private fun getBrightness(): Double {
        val own = front.page?.window?.attributes?.screenBrightness?.takeIf { it >= 0 }
        return seenOf(own ?: (Settings.System.getInt(app.contentResolver, Settings.System.SCREEN_BRIGHTNESS, HALF) / FULL.toFloat()))
    }

    private fun setBrightness(seen: Double?) = front.want("brightness") {
        it.window.attributes = it.window.attributes.apply {
            screenBrightness = lightFor(seen, isSmall = it.isInPictureInPictureMode)
        }
    }

    private val loudest get() = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)

    private fun getVolume() = audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / loudest

    private fun setVolume(volume: Double) =
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, (volume * loudest).roundToInt(), 0)
}
