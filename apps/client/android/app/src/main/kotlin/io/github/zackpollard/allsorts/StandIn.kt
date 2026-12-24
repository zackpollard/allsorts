package io.github.zackpollard.allsorts

import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture

/** How long a button may look pressed before Dart has said what came of it. */
private const val ANSWER_LIMIT_MS = 2_000L

/** What can be asked for at any time, also while nothing plays. */
private val ALWAYS = listOf(
    Player.COMMAND_PLAY_PAUSE,
    Player.COMMAND_PREPARE,
    Player.COMMAND_STOP,
    Player.COMMAND_SET_MEDIA_ITEM,
    Player.COMMAND_CHANGE_MEDIA_ITEMS,
    Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
    Player.COMMAND_GET_TIMELINE,
    Player.COMMAND_GET_METADATA,
)

/**
 * The player that Android sees. It plays nothing: it shows what Dart says about the one that does, and hands on what somebody asks
 * for with [ask]. While nothing plays there is only [goOn] to ask for.
 */
@OptIn(UnstableApi::class)
class StandIn(private val ask: (String, Any?) -> Unit, private val goOn: () -> Unit) : SimpleBasePlayer(Looper.getMainLooper()) {
    private val main = Handler(Looper.getMainLooper())
    private val answers = mutableListOf<SettableFuture<Unit>>()
    private var shown = describe(null)

    var playing: Playing? = null
        private set

    /** Whether somebody pressed something that Dart has not answered yet. */
    val isAsked get() = answers.isNotEmpty()

    fun show(playing: Playing?) {
        val item = shown.playlist.singleOrNull()?.takeIf { playing != null && playing.title === this.playing?.title }
        this.playing = playing
        shown = describe(playing, item)
        val due = answers.toList()
        answers.clear()
        due.forEach { it.set(Unit) }
        invalidateState()
    }

    /** What was told once counts on by itself from then, so it is not described anew each time that somebody asks. */
    override fun getState() = shown

    private fun describe(playing: Playing?, item: MediaItemData? = null): State {
        val commands = Player.Commands.Builder().addAll(*ALWAYS.toIntArray())
        if (playing == null) {
            return State.Builder().setAvailableCommands(commands.build()).build()
        }

        playing.commands.forEach(commands::add)
        val isMoving = playing.status == Playing.Status.PLAYING
        return State.Builder()
            .setAvailableCommands(commands.build())
            .setPlaylist(listOf(item ?: describe(playing.title)))
            .setPlaybackState(if (playing.status == Playing.Status.WAITING) STATE_BUFFERING else STATE_READY)
            .setPlayWhenReady(playing.status != Playing.Status.PAUSED, PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
            .setPlaybackParameters(PlaybackParameters(playing.speed))
            .setContentPositionMs(
                if (isMoving) {
                    PositionSupplier.getExtrapolating(playing.positionMs, playing.speed)
                } else {
                    PositionSupplier.getConstant(playing.positionMs)
                },
            )
            .build()
    }

    private fun describe(title: Title): MediaItemData {
        val about = MediaMetadata.Builder()
            .setTitle(title.name)
            .setArtist(title.detail)
            .setAlbumTitle(title.album)
            .setMediaType(if (title.isVideo) MediaMetadata.MEDIA_TYPE_VIDEO else MediaMetadata.MEDIA_TYPE_MUSIC)
            .apply { title.picture?.let { setArtworkData(it, MediaMetadata.PICTURE_TYPE_FRONT_COVER) } }
            .build()
        return MediaItemData.Builder(title.id)
            .setMediaItem(MediaItem.Builder().setMediaId(title.id).setMediaMetadata(about).build())
            .setMediaMetadata(about)
            .setDurationUs(title.lengthMs?.let { it * 1000 } ?: C.TIME_UNSET)
            .setIsSeekable(true)
            .build()
    }

    /** Until this is done, whoever looks sees what they asked for. */
    private fun answer(limitMs: Long = ANSWER_LIMIT_MS): ListenableFuture<*> {
        val answer = SettableFuture.create<Unit>()
        answers += answer
        main.postDelayed({ if (answers.remove(answer)) answer.set(Unit) }, limitMs)
        return answer
    }

    /** Only Dart knows what plays. This is what [PlayService] has put up for the time until it says so. */
    override fun handleSetMediaItems(items: List<MediaItem>, startIndex: Int, startPositionMs: Long) = answer(START_LIMIT_MS)

    override fun handlePrepare(): ListenableFuture<*> = Futures.immediateVoidFuture()

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
        if (playing == null && playWhenReady) {
            goOn()
            return answer(START_LIMIT_MS)
        }

        ask(if (playWhenReady) "play" else "pause", null)
        return answer()
    }

    override fun handleStop(): ListenableFuture<*> {
        ask("stop", null)
        return answer()
    }

    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> {
        val name = nameSeek(seekCommand)
        if (name == null) {
            ask("seek", positionMs.coerceAtLeast(0))
            return answer()
        }

        ask(name, null)
        return Futures.immediateVoidFuture()
    }

    override fun handleSetPlaybackParameters(playbackParameters: PlaybackParameters): ListenableFuture<*> {
        ask("speed", playbackParameters.speed.toDouble())
        return answer()
    }
}
