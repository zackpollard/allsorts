package io.github.zackpollard.allsorts

import android.content.Context
import android.media.session.MediaController
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionError

/** How long Android may take to pass on what was said, and how often that is tried. */
private const val ECHO_MS = 200L
private const val TRIES = 10

/**
 * Says what is wrong to everybody who looks at what plays, for a moment. Media3 takes it back at once, and of two states that quick
 * Android often passes on only the last. So this listens as a car does, and says it again until it has heard itself.
 */
@OptIn(UnstableApi::class)
class Telling(private val app: Context) : MediaController.Callback() {
    private val main = Handler(Looper.getMainLooper())
    private var ear: MediaController? = null
    private var sentence: String? = null

    fun tell(session: MediaSession, why: SessionError) {
        stop()
        sentence = why.message
        ear = MediaController(app, session.platformToken).also { it.registerCallback(this, main) }
        say(session, why, TRIES)
    }

    private fun say(session: MediaSession, why: SessionError, left: Int) {
        if (left == 0) {
            return stop()
        }

        session.sendError(why)
        main.postDelayed({ say(session, why, left - 1) }, ECHO_MS)
    }

    override fun onPlaybackStateChanged(state: PlaybackState?) {
        if (state?.errorMessage?.toString() == sentence) {
            stop()
        }
    }

    fun stop() {
        main.removeCallbacksAndMessages(null)
        ear?.unregisterCallback(this)
        ear = null
    }
}
