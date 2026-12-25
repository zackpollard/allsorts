package io.github.zackpollard.everyfin

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaButtonReceiver
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSession.ConnectionResult
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

private const val CHANNEL = "music"
private const val NOTICE = DefaultMediaNotificationProvider.DEFAULT_NOTIFICATION_ID

/** For a moment, when somebody wants the service in front and there is nothing to show. */
private const val EMPTY_NOTICE = NOTICE + 1

/** Android Auto, and what Google signs it with: the key of today and the next one, both from its sample of a music app. */
private const val CAR = "com.google.android.projection.gearhead"
private val CAR_KEYS = listOf(
    "fdb00c43dbde8b51cb312aa81d3b5fa17713adb94b28f598d77f8eb89daceedf",
    "1ca8dcc0bed3cbd872d2cb791200c0292ca9975768a82d676b8b424fb65b5295",
)

/** Whether this is Android Auto, and no other app that took its name where there is none. It needs Android 9 itself. */
fun isCar(app: Context, name: String) = name == CAR && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
    CAR_KEYS.any { app.packageManager.hasSigningCertificate(CAR, it.hexToByteArray(), PackageManager.CERT_INPUT_SHA256) }

/**
 * Whether somebody may look at the music and press its buttons: only who Android trusts with that, such as itself or whoever the
 * person lets read their notices, and a car. Below Android 9 it does not say who asks through the session, which it only shows to
 * those it trusts.
 */
fun mayComeIn(isTrusted: Boolean, isCar: Boolean, name: String, version: Int) = isTrusted ||
    isCar ||
    version < Build.VERSION_CODES.P && name == MediaSession.ControllerInfo.LEGACY_CONTROLLER_PACKAGE_NAME

/**
 * Keeps the app going while music plays and nobody looks, with the notice that Android wants for that, and is the door for everybody
 * who steers it from outside. There is none on a TV. All it knows it has from [Outside], and it never begins Dart by itself: Android
 * also asks it only for what it could show.
 */
@OptIn(UnstableApi::class)
class PlayService : MediaLibraryService() {
    private lateinit var outside: Outside
    private lateinit var session: MediaLibrarySession
    private lateinit var door: Door

    override fun onCreate() {
        super.onCreate()
        outside = Outside.of(this)
        val notices = DefaultMediaNotificationProvider.Builder(this).setChannelId(CHANNEL).build()
        notices.setSmallIcon(R.drawable.notice)
        setMediaNotificationProvider(notices)
        val page = Intent(this, MainActivity::class.java)
        door = Door(this, outside)
        session = MediaLibrarySession.Builder(this, outside.player, door)
            .setId(outside.secret)
            .setSessionActivity(PendingIntent.getActivity(this, 0, page, PendingIntent.FLAG_IMMUTABLE))
            // Everybody counts on from the last place. Said again every three seconds, it would only keep the phone awake.
            .setPeriodicPositionUpdateEnabled(false)
            // Of what is wrong with a list, that is only that nobody is signed in, see Shelves.kt.
            .setLibraryErrorReplicationMode(MediaLibrarySession.LIBRARY_ERROR_REPLICATION_MODE_FATAL)
            .build()
        addSession(session)
        outside.onService(this)
    }

    /** Beside what every player has. */
    fun offer(playing: Playing?) {
        val buttons = playing?.let(::findButtons).orEmpty()
        if (buttons != session.mediaButtonPreferences) {
            session.setMediaButtonPreferences(buttons)
        }
    }

    fun tell(why: NoAnswer) = door.tell(session, why)

    fun renew(id: String?) = door.renew(session, id)

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    /**
     * A film has no notice: it stops when nobody looks. In a car it goes on as sound when that drives off, and from the notice the
     * car knows then that it has to show its own buttons. Music that a call has paused keeps the service in front, however long that
     * takes: Media3 would only let it stay for ten minutes, and newer versions give the sound to nobody whose service is not there.
     */
    override fun onUpdateNotificationAsync(session: MediaSession, startInForegroundRequired: Boolean): ListenableFuture<Void?> {
        val playing = outside.player.playing
        if (playing?.title?.isVideo == true && !isInCar(this)) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            getSystemService(NotificationManager::class.java).cancel(NOTICE)
            return Futures.immediateFuture(null)
        }

        val hasToStay = startInForegroundRequired || playing?.awaitsSound == true
        return super.onUpdateNotificationAsync(session, hasToStay).also { shown ->
            shown.addListener(outside::onNotice) { it.run() }
        }
    }

    /** What a car may bind to anybody may start, so only keys of our own are let in here. Media3 starts it without any action. */
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val isKey = intent != null && outside.isOurs(intent) && (outside.player.playing != null || outside.heard.isThere)
        if (isKey || intent?.action == null) {
            super.onStartCommand(intent, flags, startId)
        }
        if (!isKey && !isPlaybackOngoing) {
            comeAndGo(startId)
        }
        // What Android ends for want of room begins again with a press on play, and not by itself.
        return START_NOT_STICKY
    }

    /**
     * Whoever starts a service may ask that it stands in front, and Android ends an app whose service then does not. So it does for a
     * moment, and nobody sees the notice of that.
     */
    private fun comeAndGo(startId: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val name = getString(androidx.media3.session.R.string.default_notification_channel_name)
            val channel = NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
            try {
                startForeground(EMPTY_NOTICE, Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.notice).build())
                stopForeground(STOP_FOREGROUND_REMOVE)
            } catch (_: IllegalStateException) {
                // It was started without that wish, and then it may not.
            }
        }
        if (outside.player.playing == null) {
            stopSelf(startId)
        }
    }

    /** Media3 would pause what plays, or end the service only. */
    override fun onTaskRemoved(rootIntent: Intent?) = outside.onTaskRemoved()

    override fun onDestroy() {
        door.close()
        session.release()
        super.onDestroy()
        outside.onServiceEnd()
    }
}

/** Lets in who may come in, and answers them. */
@OptIn(UnstableApi::class)
private class Door(private val app: Context, private val outside: Outside) : Shelves(app, outside) {
    override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): ConnectionResult {
        val isCar = controller.isPackageNameVerified && isCar(app, controller.packageName)
        if (!mayComeIn(controller.isTrusted, isCar, controller.packageName, Build.VERSION.SDK_INT)) {
            return ConnectionResult.reject()
        }

        val ours = OUR_BUTTONS.map { SessionCommand(it, Bundle.EMPTY) }
        val commands = ConnectionResult.DEFAULT_SESSION_AND_LIBRARY_COMMANDS.buildUpon().addSessionCommands(ours).build()
        return ConnectionResult.AcceptedResultBuilder()
            .setAvailableSessionCommands(commands)
            .setAvailablePlayerCommands(ConnectionResult.DEFAULT_PLAYER_COMMANDS)
            .build()
    }

    override fun onCustomCommand(
        session: MediaSession,
        controller: MediaSession.ControllerInfo,
        customCommand: SessionCommand,
        args: Bundle,
    ): ListenableFuture<SessionResult> {
        outside.press(customCommand.customAction)
        return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
    }

    /** What to show in the player of the system after a restart, and until Dart has begun when somebody presses play there. */
    override fun onPlaybackResumption(
        session: MediaSession,
        controller: MediaSession.ControllerInfo,
        isForPlayback: Boolean,
    ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
        val heard = outside.heard.read() ?: return Futures.immediateFailedFuture(IllegalStateException("Nothing was heard yet"))
        val about = MediaMetadata.Builder()
            .setTitle(heard.name)
            .setArtist(heard.detail)
            .setIsPlayable(true)
            .setIsBrowsable(false)
            .apply { heard.picture?.let { setArtworkData(it, MediaMetadata.PICTURE_TYPE_FRONT_COVER) } }
            .build()
        val item = MediaItem.Builder().setMediaId(HEARD).setMediaMetadata(about).build()
        return Futures.immediateFuture(MediaSession.MediaItemsWithStartPosition(listOf(item), 0, C.TIME_UNSET))
    }
}

/** Hears play from headphones while the service is not there. */
@OptIn(UnstableApi::class)
class PlayKeys : MediaButtonReceiver() {
    /** A service that begins has to show something soon, so it only does where there is something to go on with. */
    override fun shouldStartForegroundService(context: Context, intent: Intent): Boolean {
        val outside = Outside.of(context)
        outside.sign(intent)
        return outside.heard.isThere && !outside.hasVideo
    }
}
