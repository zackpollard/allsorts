package io.github.zackpollard.allsorts

import android.app.Activity
import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** The apps for TVs come first, Google's and Amazon's. Android only tells about those that the manifest names as well. */
private val YOUTUBE = listOf("com.google.android.youtube.tv", "com.amazon.firetv.youtube", "com.google.android.youtube")

/** Says what Dart cannot find out, and does what it cannot do. */
class Device(private val activity: Activity, private val isComingBack: Boolean) {
    fun answerOn(messenger: BinaryMessenger) =
        MethodChannel(messenger, "client/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "describe" -> result.success(describe())
                "keepScreenOn" -> {
                    keepScreenOn(call.arguments as Boolean)
                    result.success(null)
                }
                "open" -> result.success(open(Uri.parse(call.arguments as String)))
                else -> result.notImplemented()
            }
        }

    private fun describe() = mapOf(
        "givenName" to Settings.Global.getString(activity.contentResolver, Settings.Global.DEVICE_NAME),
        "maker" to Build.MANUFACTURER,
        "model" to Build.MODEL,
        "version" to Build.VERSION.RELEASE,
        "build" to Build.FINGERPRINT,
        "memory" to ActivityManager.MemoryInfo().also(activity.getSystemService(ActivityManager::class.java)::getMemoryInfo).totalMem,
        "data" to activity.noBackupFilesDir.path,
        "cache" to activity.cacheDir.path,
        "hasYouTube" to (findYouTube() != null),
        "isComingBack" to isComingBack,
    )

    private fun findYouTube() = YOUTUBE.firstOrNull(::isThere)

    private fun isThere(app: String) = try {
        activity.packageManager.getApplicationInfo(app, 0).enabled
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    /** Only there, and never in a browser: Google allows none on a TV. Returns whether it opened. */
    private fun open(page: Uri): Boolean {
        val app = findYouTube() ?: return false

        return try {
            activity.startActivity(Intent(Intent.ACTION_VIEW, page).setPackage(app))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    /** Goes with the window: once the app is out of sight, the screen does as it is set. */
    private fun keepScreenOn(isOn: Boolean) {
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (isOn) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
    }
}
