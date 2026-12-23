package io.github.zackpollard.allsorts

import android.app.Activity
import android.app.ActivityManager
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Says what Dart cannot find out, and does what it cannot do. */
class Device(private val activity: Activity) {
    fun answerOn(messenger: BinaryMessenger) =
        MethodChannel(messenger, "client/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "describe" -> result.success(describe())
                "keepScreenOn" -> {
                    keepScreenOn(call.arguments as Boolean)
                    result.success(null)
                }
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
    )

    /** Goes with the window: once the app is out of sight, the screen does as it is set. */
    private fun keepScreenOn(isOn: Boolean) {
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (isOn) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
    }
}
