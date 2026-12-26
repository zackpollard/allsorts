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

    /**
     * When Android has to end the program, the job brings it back, see [Titles]. Beginning this one again would be of no use: nobody
     * knows yet what there is to show, and from Android 12 on it may not come to the front without a page.
     */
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
        return START_NOT_STICKY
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
