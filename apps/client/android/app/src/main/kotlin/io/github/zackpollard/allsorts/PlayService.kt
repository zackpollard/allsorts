package io.github.zackpollard.allsorts

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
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

/** What our own buttons are called, here and in Dart. */
private const val FAVORITE = "favorite"
private const val SHUFFLE = "shuffle"

/**
 * Whether somebody may look at what plays and press its buttons: only who Android trusts with that, such as itself, a car or whoever
 * the person lets read their notices. Below Android 9 it does not say who asks through the session, which it only shows to those.
 */
fun mayComeIn(isTrusted: Boolean, name: String, version: Int) =
    isTrusted || version < Build.VERSION_CODES.P && name == MediaSession.ControllerInfo.LEGACY_CONTROLLER_PACKAGE_NAME

/**
 * Keeps the app going while music plays and nobody looks, with the notice that Android wants for that, and is the door for everybody
 * who steers it from outside. There is none on a TV. All it knows it has from [Outside], and it never begins Dart by itself: Android
 * also asks it only for what it could show.
 */
@OptIn(UnstableApi::class)
class PlayService : MediaLibraryService() {
    private lateinit var outside: Outside
    private lateinit var session: MediaLibrarySession

    override fun onCreate() {
        super.onCreate()
        outside = Outside.of(this)
        val notices = DefaultMediaNotificationProvider.Builder(this).setChannelId(CHANNEL).build()
        notices.setSmallIcon(R.drawable.notice)
        setMediaNotificationProvider(notices)
        val page = Intent(this, MainActivity::class.java)
        session = MediaLibrarySession.Builder(this, outside.player, Door(outside))
            .setId(outside.secret)
            .setSessionActivity(PendingIntent.getActivity(this, 0, page, PendingIntent.FLAG_IMMUTABLE))
            // Everybody counts on from the last place. Said again every three seconds, it would only keep the phone awake.
            .setPeriodicPositionUpdateEnabled(false)
            .build()
        addSession(session)
        outside.onService(this)
    }

    /** Beside what every player has. */
    fun offer(playing: Playing) {
        val buttons = listOfNotNull(
            playing.shuffle?.let { newButton(SHUFFLE, it, CommandButton.ICON_SHUFFLE_ON, CommandButton.ICON_SHUFFLE_OFF) },
            playing.favorite?.let { newButton(FAVORITE, it, CommandButton.ICON_HEART_FILLED, CommandButton.ICON_HEART_UNFILLED) },
        )
        if (buttons != session.mediaButtonPreferences) {
            session.setMediaButtonPreferences(buttons)
        }
    }

    private fun newButton(name: String, now: Switch, on: Int, off: Int) = CommandButton.Builder(if (now.isOn) on else off)
        .setSessionCommand(SessionCommand(name, Bundle.EMPTY))
        .setDisplayName(now.label)
        .setSlots(CommandButton.SLOT_OVERFLOW)
        .build()

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    /** A film has no notice: it stops when nobody looks. */
    override fun onUpdateNotificationAsync(session: MediaSession, startInForegroundRequired: Boolean): ListenableFuture<Void?> {
        if (outside.player.playing?.title?.isVideo == true) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            getSystemService(NotificationManager::class.java).cancel(NOTICE)
            return Futures.immediateFuture(null)
        }

        return super.onUpdateNotificationAsync(session, startInForegroundRequired).also { shown ->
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
        session.release()
        super.onDestroy()
        outside.onServiceEnd()
    }
}

/** Lets in who may come in, and answers them. */
@OptIn(UnstableApi::class)
private class Door(private val outside: Outside) : MediaLibrarySession.Callback {
    override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): ConnectionResult {
        if (!mayComeIn(controller.isTrusted, controller.packageName, Build.VERSION.SDK_INT)) {
            return ConnectionResult.reject()
        }

        val ours = listOf(FAVORITE, SHUFFLE).map { SessionCommand(it, Bundle.EMPTY) }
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
        val item = MediaItem.Builder().setMediaId("heard").setMediaMetadata(about).build()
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
        return outside.heard.isThere && !outside.hasFilm
    }
}
