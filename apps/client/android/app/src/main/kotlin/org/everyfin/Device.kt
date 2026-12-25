package org.everyfin

import android.app.ActivityManager
import android.content.Context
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
class Device(
    private val app: Context,
    private val front: Front,
    private val icons: AppIcons,
    private val car: CarNews?,
    private val isComingBack: Boolean,
) {
    fun answerOn(messenger: BinaryMessenger) =
        MethodChannel(messenger, "client/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "describe" -> result.success(describe())
                "keepScreenOn" -> {
                    keepScreenOn(call.arguments as Boolean)
                    result.success(null)
                }
                "openInYouTube" -> result.success(openInYouTube(Uri.parse(call.arguments as String)))
                "open" -> result.success(leaveFor(Intent(Intent.ACTION_VIEW, Uri.parse(call.arguments as String))))
                "icon" -> result.success(icons.find())
                "showIcon" -> {
                    icons.show(call.arguments as String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

    private fun describe() = mapOf(
        "givenName" to Settings.Global.getString(app.contentResolver, Settings.Global.DEVICE_NAME),
        "maker" to Build.MANUFACTURER,
        "model" to Build.MODEL,
        "version" to Build.VERSION.RELEASE,
        "build" to Build.FINGERPRINT,
        "memory" to ActivityManager.MemoryInfo().also(app.getSystemService(ActivityManager::class.java)::getMemoryInfo).totalMem,
        "data" to app.noBackupFilesDir.path,
        "cache" to app.cacheDir.path,
        "hasYouTube" to (findYouTube() != null),
        "hasSmallWindow" to hasSmallWindow(app),
        "hasCamera" to hasCamera(app),
        "car" to car?.state?.word,
        "isComingBack" to isComingBack,
    )

    private fun findYouTube() = YOUTUBE.firstOrNull(::isThere)

    private fun isThere(other: String) = try {
        app.packageManager.getApplicationInfo(other, 0).enabled
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    /** Only there, and never in a browser: Google allows none on a TV. Returns whether it opened. */
    private fun openInYouTube(page: Uri) = findYouTube()?.let { leaveFor(Intent(Intent.ACTION_VIEW, page).setPackage(it)) } ?: false

    /** Android opens it on the same screen. On that of a car nothing here could take its picture away once that drives. */
    private fun leaveFor(other: Intent) = !front.isInCar && front.open(other)

    /** Goes with the window: once the app is out of sight, the screen does as it is set. */
    private fun keepScreenOn(isOn: Boolean) = front.want("on") {
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (isOn) it.window.addFlags(flag) else it.window.clearFlags(flag)
    }
}
