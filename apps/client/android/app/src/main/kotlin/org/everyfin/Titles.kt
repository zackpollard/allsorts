package org.everyfin

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

private const val TAG = "Titles"
private const val JOB = 1

/** To tell servers what they have missed: at once with the first network, and then again and again. */
private const val JOB_TO_TELL = 2
private const val JOB_TO_TELL_LATER = 3
private val JOBS_TO_TELL = listOf(JOB_TO_TELL, JOB_TO_TELL_LATER)
private const val QUESTION = 7
private const val CHANNEL = "titles"
const val TITLES_NOTICE = 2001

/** What the page is opened with from the notice. */
private const val OPEN = "titles"

/** How long the program stays for titles that only wait, or until Dart has begun and says how it stands. */
private const val PATIENCE_MS = 60_000L

/** How much longer each time it is until a server is tried again that did not answer although there was a network. */
private const val TELL_AGAIN_MS = 10 * 60_000L

/** What is on its way, as `DownloadNews` in Dart says it. */
data class TitlesNews(
    val title: String,
    val detail: String?,
    val kind: String,
    val pause: String?,
    val percent: Int?,
    val isRunning: Boolean,
    val mayCost: Boolean,
) {
    /** For the first moment of a program that Android begins for it. */
    fun keep() = PersistableBundle().apply {
        putString("title", title)
        putString("kind", kind)
        putString("pause", pause)
    }

    companion object {
        fun read(said: Map<String, Any?>) = TitlesNews(
            title = said["title"] as String,
            detail = said["detail"] as String?,
            kind = said["kind"] as String,
            pause = said["pause"] as String?,
            percent = (said["share"] as Double?)?.let { (it * 100).toInt().coerceIn(0, 100) },
            isRunning = said["isRunning"] as Boolean,
            mayCost = said["mayCost"] as Boolean,
        )

        fun recall(kept: PersistableBundle): TitlesNews {
            val kind = kept.getString("kind").orEmpty()
            return TitlesNews(kept.getString("title") ?: kind, null, kind, kept.getString("pause"), null, isRunning = true, mayCost = false)
        }
    }
}

/** What Android was told before, of which it has one at a time. */
data class TitlesOrder(val mayCost: Boolean, val isByHand: Boolean)

/**
 * What to tell Android now, or null when it knows all it needs. Telling it once more ends what runs, so that is only done for another
 * network, or where a job that somebody has started takes the place of one that waits. Only while they look may there be such a one.
 *
 * Each time that nothing came of a job, Android waits twice as long before the next, up to five hours. It [isLate] when Dart fetches
 * already and Android still waits. Then the same job is told anew, which begins at once.
 */
fun nextOrder(known: TitlesOrder?, mayCost: Boolean, isRunning: Boolean, canBeByHand: Boolean, isLate: Boolean) = when {
    known == null || known.mayCost != mayCost -> TitlesOrder(mayCost, canBeByHand)
    isRunning -> null
    canBeByHand && (isLate || !known.isByHand) -> TitlesOrder(mayCost, isByHand = true)
    isLate && !known.isByHand -> known
    else -> null
}

/**
 * Titles that are on their way to this phone. Dart fetches them. This keeps the program for that when there is no page, begins it again
 * for the rest, and shows how far it is. There is one per process of a phone.
 *
 * From Android 14 on that is a job which somebody has started. It may take as long as it takes, and Android begins it again by itself,
 * also after a restart of the phone. Before that it is a service in front, and beside it an ordinary job that brings the program back
 * once there is a network again.
 */
class Titles private constructor(private val app: Context) {
    private val main = Handler(Looper.getMainLooper())
    private val jobs = app.getSystemService(JobScheduler::class.java)
    private val notices = app.getSystemService(NotificationManager::class.java)
    private val hasJobsByHand = Build.VERSION.SDK_INT >= 34
    private var program: Program? = null
    private var channel: MethodChannel? = null
    private var disk: TitlesDisk? = null
    private var news: TitlesNews? = null

    /** Whether Dart has said that nothing is left. A program that Android has begun may end before it could say anything. */
    private var isOver = false
    private var job: Pair<TitlesJob, JobParameters>? = null
    private var service: TitlesService? = null

    /** Whether Android was told of the job since the last one ended, so that it begins it as soon as it can. */
    private var isOrdered = false

    /** Whether somebody has pressed the notice, from before Dart has asked. */
    private var isAskedFor = false
    private var isHeard = false
    private val giveUp = Runnable { release(isMissing = !isOver) }

    /** Android has a network, and Dart tells servers what somebody did without them. */
    private var telling: Pair<TitlesJob, JobParameters>? = null
    private val giveUpTelling = Runnable { hearWaiting(isWaiting = true) }

    /** Whether something is on its way that the program has to stay for. */
    private val isFetching get() = job != null || service != null

    /** Whether the program has to stay at all. */
    val isBusy get() = isFetching || telling != null

    fun take(program: Program, messenger: BinaryMessenger) {
        this.program = program
        channel = MethodChannel(messenger, "client/titles").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "tell" -> hear(call.arguments<Map<String, Any?>>()?.let(TitlesNews::read))
                    "ask" -> ask()
                    "waiting" -> hearWaiting(call.arguments()!!)
                    "begin" -> {
                        isHeard = true
                        return@setMethodCallHandler result.success(isAskedFor.also { isAskedFor = false })
                    }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            }
        }
        disk = TitlesDisk(app, messenger) { channel?.invokeMethod("places", null) }
    }

    /** The program is over. What is left to come it begins again for. */
    fun leave() {
        program = null
        channel = null
        isHeard = false
        disk?.close()
        disk = null
        main.removeCallbacks(giveUp)
    }

    /** The page may have been opened by the notice. */
    fun open(page: Intent) {
        if (page.action != OPEN || page.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) {
            return
        }

        if (isHeard) channel?.invokeMethod("open", null) else isAskedFor = true
    }

    /** From Android 13 on. Whatever they say, titles come. */
    private fun ask() {
        if (Build.VERSION.SDK_INT >= 33) {
            program?.front?.page?.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), QUESTION)
        }
    }

    private fun hear(now: TitlesNews?) {
        news = now
        isOver = now == null
        if (now == null) {
            jobs.cancel(JOB)
            return release(isMissing = false)
        }

        order(now)
        if (now.isRunning) {
            main.removeCallbacks(giveUp)
            stand()
        } else if (isFetching && !main.hasCallbacks(giveUp)) {
            main.postDelayed(giveUp, PATIENCE_MS)
        }
        show()
    }

    /** Dart has tried, or somebody has just done something else that a server [isWaiting] for. Any network will do for so little. */
    private fun hearWaiting(isWaiting: Boolean) {
        val (job, params) = telling ?: (null to null)
        if (job != null && params != null) {
            val comesAgain = stopTelling(params, isWaiting)
            job.jobFinished(params, comesAgain)
        } else if (!isWaiting) {
            JOBS_TO_TELL.forEach(jobs::cancel)
        } else if (JOBS_TO_TELL.all { jobs.getPendingJob(it) == null }) {
            tellAtOnce()
        }
    }

    /** An ordinary job may be kept for hours until the phone is on Wi-Fi or charges. */
    private fun tellAtOnce() {
        if (Build.VERSION.SDK_INT >= 31) {
            jobs.schedule(newJob(JOB_TO_TELL, mayCost = true).setExpedited(true).build())
        } else {
            tellLater(delay = 0)
        }
    }

    private fun tellLater(delay: Long) {
        val order = newJob(JOB_TO_TELL_LATER, mayCost = true)
            .setMinimumLatency(delay)
            .setBackoffCriteria(TELL_AGAIN_MS, JobInfo.BACKOFF_POLICY_LINEAR)
        jobs.schedule(order.build())
    }

    /**
     * Returns whether Android is to begin this same job again. Not one that was to come at once: after a restart of the phone Android 16
     * cannot read one that has been tried before, and forgets it.
     */
    private fun stopTelling(params: JobParameters, isWaiting: Boolean): Boolean {
        main.removeCallbacks(giveUpTelling)
        telling = null
        val isFirst = params.jobId == JOB_TO_TELL
        if (isFirst && isWaiting) {
            tellLater(TELL_AGAIN_MS)
        }
        Outside.of(app).onTitles()
        return isWaiting && !isFirst
    }

    private fun order(now: TitlesNews) {
        val known = jobs.getPendingJob(JOB)?.let {
            TitlesOrder(it.extras.getBoolean("mayCost"), isByHand = hasJobsByHand && it.isUserInitiated)
        }
        fun orderAs(isByHand: Boolean): Boolean {
            val isLate = now.isRunning && !isOrdered
            val next = nextOrder(known, now.mayCost, isRunning = job != null, isByHand, isLate) ?: return true
            val isTaken = jobs.schedule(build(now, next)) == JobScheduler.RESULT_SUCCESS
            isOrdered = isOrdered || isTaken
            return isTaken
        }
        val canBeByHand = hasJobsByHand && program?.front?.page != null
        if (!orderAs(canBeByHand) && canBeByHand) {
            // Nobody looks any more, although the page is still there.
            orderAs(isByHand = false)
        }
    }

    private fun build(now: TitlesNews, order: TitlesOrder): JobInfo = newJob(JOB, order.mayCost)
        .setExtras(now.keep().apply { putBoolean("mayCost", order.mayCost) })
        .apply {
            if (hasJobsByHand && order.isByHand) {
                setUserInitiated(true)
            }
        }
        .build()

    /** For as soon as there is a network, also after a restart of the phone. */
    private fun newJob(id: Int, mayCost: Boolean) = JobInfo.Builder(id, ComponentName(app, TitlesJob::class.java))
        .setPersisted(true)
        .apply {
            if (Build.VERSION.SDK_INT >= 28) {
                // A server at home is there also where the internet is not, and behind a VPN.
                val way = NetworkRequest.Builder().removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                if (!mayCost) {
                    way.addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                }
                setRequiredNetwork(way.build())
            } else {
                setRequiredNetworkType(if (mayCost) JobInfo.NETWORK_TYPE_ANY else JobInfo.NETWORK_TYPE_UNMETERED)
            }
        }

    /** Before Android 14 the service has to begin while somebody looks. */
    private fun stand() {
        if (hasJobsByHand || service != null) {
            return
        }

        val intent = Intent(app, TitlesService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= 26) app.startForegroundService(intent) else app.startService(intent)
        } catch (why: IllegalStateException) {
            Log.w(TAG, "The job has to do without the service", why)
        }
    }

    /** Lets the program go, unless it is there for something else. Android begins it again when something [isMissing]. */
    private fun release(isMissing: Boolean) {
        main.removeCallbacks(giveUp)
        val (job, params) = job ?: (null to null)
        this.job = null
        isOrdered = false
        job?.jobFinished(params, isMissing)
        service?.end()
        service = null
        notices.cancel(TITLES_NOTICE)
        Outside.of(app).onTitles()
    }

    private fun show() {
        if (isFetching) {
            news?.let { notices.notify(TITLES_NOTICE, draw(it)) }
        }
    }

    /** Android has a network for it. */
    fun onJob(job: TitlesJob, params: JobParameters) {
        if (params.jobId in JOBS_TO_TELL) {
            return onJobToTell(job, params)
        }

        this.job = job to params
        val notice = draw(news ?: TitlesNews.recall(params.extras))
        if (hasJobsByHand) {
            job.setNotification(params, TITLES_NOTICE, notice, JobService.JOB_END_NOTIFICATION_POLICY_REMOVE)
        } else {
            notices.notify(TITLES_NOTICE, notice)
        }
        begin()
    }

    /** Dart tells everything by itself when it begins. */
    private fun onJobToTell(job: TitlesJob, params: JobParameters) {
        telling = job to params
        main.postDelayed(giveUpTelling, PATIENCE_MS)
        val isThere = program != null
        Program.begin(app, emptyList(), isComingBack = false)
        if (isThere) {
            channel?.invokeMethod("wake", null)
        }
    }

    /** Returns whether something is left. */
    fun onJobEnd(params: JobParameters): Boolean {
        if (params.jobId in JOBS_TO_TELL) {
            return stopTelling(params, isWaiting = true)
        }

        job = null
        isOrdered = false
        if (service == null) {
            notices.cancel(TITLES_NOTICE)
            Outside.of(app).onTitles()
        }
        return !isOver
    }

    fun onService(service: TitlesService) {
        this.service = service
        // All of it may have come before Android had the service there.
        if (isOver) release(isMissing = false) else begin()
    }

    fun onServiceEnd() {
        service = null
        Outside.of(app).onTitles()
    }

    fun drawNow() = draw(news)

    /** Dart goes on by itself once it has begun. One that is there already may wait for its next try. */
    private fun begin() {
        val isThere = program != null
        Program.begin(app, emptyList(), isComingBack = false)
        if (isThere) {
            channel?.invokeMethod("go", null)
        }
        if (news?.isRunning != true) {
            main.postDelayed(giveUp, PATIENCE_MS)
        }
    }

    fun pause() {
        channel?.invokeMethod("pause", null)
    }

    private fun draw(now: TitlesNews?): Notification {
        val builder = newBuilder(now?.kind.orEmpty())
            .setContentTitle(now?.title)
            .setContentText(now?.detail)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setProgress(100, now?.percent ?: 0, now?.percent == null)
        now?.pause?.let {
            val pause = PendingIntent.getBroadcast(app, 0, Intent(app, TitlesPause::class.java), PendingIntent.FLAG_IMMUTABLE)
            builder.addAction(Notification.Action.Builder(null, it, pause).build())
        }
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    @Suppress("DEPRECATION") // Before Android 8 there were no channels.
    private fun newBuilder(kind: String): Notification.Builder {
        val open = Intent(app, MainActivity::class.java).setAction(OPEN)
        val page = PendingIntent.getActivity(app, 0, open, PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            // Android takes none without a name.
            val name = kind.ifEmpty { app.applicationInfo.loadLabel(app.packageManager) }
            notices.createNotificationChannel(NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(app, CHANNEL)
        } else {
            Notification.Builder(app).setPriority(Notification.PRIORITY_LOW)
        }
        return builder.setSmallIcon(R.drawable.notice).setContentIntent(page)
    }

    companion object {
        private var now: Titles? = null

        fun of(context: Context) = now ?: Titles(context.applicationContext).also { now = it }
    }
}
