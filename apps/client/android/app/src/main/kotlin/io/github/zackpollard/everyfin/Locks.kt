package io.github.zackpollard.everyfin

import android.content.Context
import android.net.wifi.WifiManager
import android.os.PowerManager

private const val NAME = "everyfin:music"

/** Keeps the processor and the Wi-Fi of a phone going, which would both sleep soon after the screen. Dart finds the next song. */
class Locks(app: Context) {
    private val processor = app.getSystemService(PowerManager::class.java)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, NAME)
        .apply { setReferenceCounted(false) }

    @Suppress("DEPRECATION") // From Android 14 on it stands for the newer one, which older versions only heed while the screen is on.
    private val wifi = app.getSystemService(WifiManager::class.java)
        .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, NAME)
        .apply { setReferenceCounted(false) }

    var isOn = false
        set(value) {
            if (value == field) {
                return
            }

            field = value
            if (value) {
                processor.acquire()
                wifi.acquire()
            } else {
                processor.release()
                wifi.release()
            }
        }
}
