package io.github.zackpollard.allsorts

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/** What Android writes for something that has no end yet, such as a channel. */
private const val NO_LENGTH = -1L

private const val ALWAYS = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
    PlaybackState.ACTION_STOP
private const val WITH_PLACES = PlaybackState.ACTION_SEEK_TO or PlaybackState.ACTION_FAST_FORWARD or PlaybackState.ACTION_REWIND

/**
 * Shows Android what plays, and passes on what somebody asks for with a voice assistant, headphones or a phone. While a page
 * of this app is in front, the keys of a remote go to that page and not here.
 */
class Controls(private val context: Context, messenger: BinaryMessenger) {
    /** Pictures take a while to unpack, and everything the app draws would wait for that. */
    private val channel =
        MethodChannel(messenger, "client/controls", StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue())
    private val main = Handler(Looper.getMainLooper())
    private var session: MediaSession? = null

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.arguments == null) end() else show(call)
            result.success(null)
        }
    }

    @Synchronized
    private fun show(playing: MethodCall) {
        val session = session ?: newSession().also { session = it }
        playing.argument<Map<String, Any?>>("title")?.let { session.setMetadata(describe(it)) }
        session.setPlaybackState(describe(playing))
        session.isActive = true
    }

    @Synchronized
    fun end() {
        session?.release()
        session = null
    }

    private fun newSession() = MediaSession(context, "Allsorts").apply {
        @Suppress("DEPRECATION") // Android 7 wants to be told what newer ones take for granted.
        setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS)
        setCallback(Requests(channel), main)
        val page = Intent(context, MainActivity::class.java)
        setSessionActivity(PendingIntent.getActivity(context, 0, page, PendingIntent.FLAG_IMMUTABLE))
    }

    private fun describe(title: Map<String, Any?>) = MediaMetadata.Builder().apply {
        putString(MediaMetadata.METADATA_KEY_MEDIA_ID, title["id"] as String)
        putString(MediaMetadata.METADATA_KEY_TITLE, title["name"] as String)
        putString(MediaMetadata.METADATA_KEY_ARTIST, title["detail"] as String?)
        putString(MediaMetadata.METADATA_KEY_ALBUM, title["album"] as String?)
        putLong(MediaMetadata.METADATA_KEY_DURATION, (title["length"] as Number?)?.toLong() ?: NO_LENGTH)
        (title["picture"] as ByteArray?)?.let {
            putBitmap(MediaMetadata.METADATA_KEY_ART, BitmapFactory.decodeByteArray(it, 0, it.size))
        }
    }.build()

    private fun describe(playing: MethodCall): PlaybackState {
        fun can(what: String, actions: Long) = if (playing.argument<Boolean>(what)!!) actions else 0
        val state = when (playing.argument<String>("status")) {
            "playing" -> PlaybackState.STATE_PLAYING
            "waiting" -> PlaybackState.STATE_BUFFERING
            else -> PlaybackState.STATE_PAUSED
        }
        val speed = if (state == PlaybackState.STATE_PLAYING) playing.argument<Double>("speed")!!.toFloat() else 0f
        return PlaybackState.Builder()
            .setState(state, playing.argument<Number>("position")!!.toLong(), speed)
            .setActions(
                ALWAYS or can("canSeek", WITH_PLACES) or can("hasNext", PlaybackState.ACTION_SKIP_TO_NEXT) or
                    can("hasPrevious", PlaybackState.ACTION_SKIP_TO_PREVIOUS) or
                    can("hasSpeeds", PlaybackState.ACTION_SET_PLAYBACK_SPEED),
            )
            .build()
    }
}

/** What somebody asks for, by the names of `android_controls.dart`. */
private class Requests(private val channel: MethodChannel) : MediaSession.Callback() {
    private fun ask(what: String, how: Any? = null) = channel.invokeMethod(what, how)

    override fun onPlay() = ask("play")

    override fun onPause() = ask("pause")

    override fun onStop() = ask("stop")

    override fun onSkipToNext() = ask("next")

    override fun onSkipToPrevious() = ask("previous")

    override fun onFastForward() = ask("forward")

    override fun onRewind() = ask("back")

    override fun onSeekTo(place: Long) = ask("seek", place)

    override fun onSetPlaybackSpeed(speed: Float) = ask("speed", speed.toDouble())
}
