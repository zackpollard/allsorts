package org.everyfin

import android.app.job.JobParameters
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Has the program there while titles come. See [Titles]. */
class TitlesJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        Titles.of(this).onJob(this, params)
        return true
    }

    /** The network is gone, or Android wants the room for others. */
    override fun onStopJob(params: JobParameters) = Titles.of(this).onJobEnd(params)
}

/** "Pause" on the notice. */
class TitlesPause : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Titles.of(context).pause()
}
