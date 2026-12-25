package org.everyfin

import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build

/** What [TitlesJob] is from Android 14 on. */
class TitlesService : Service() {
    private lateinit var locks: Locks

    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        locks = Locks(this, "everyfin:titles")
    }

    /** Android begins it again when it had to end the program. */
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val titles = Titles.of(this)
        val notice = titles.drawNow()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(TITLES_NOTICE, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(TITLES_NOTICE, notice)
        }
        locks.hold(processor = true, wifi = true)
        titles.onService(this)
        return START_STICKY
    }

    fun end() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        locks.hold(processor = false, wifi = false)
        super.onDestroy()
        Titles.of(this).onServiceEnd()
    }
}
