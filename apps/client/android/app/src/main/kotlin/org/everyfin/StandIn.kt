package org.everyfin

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.DeviceInfo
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

/** What [PlayService] calls what somebody heard last. */
const val HEARD = "heard"

/** What can be asked for at any time, also while nothing plays. */
private val ALWAYS = listOf(
    Player.COMMAND_PLAY_PAUSE,
    Player.COMMAND_PREPARE,
    Player.COMMAND_STOP,
    Player.COMMAND_SET_MEDIA_ITEM,
    Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
    Player.COMMAND_GET_TIMELINE,
    Player.COMMAND_GET_METADATA,
)

/**
 * The player that Android sees. It plays nothing: it shows what Dart says about the one that does, and hands on what somebody asks
 * for with [ask]. While nothing plays there is only [goOn] to ask for, or to [begin] what somebody chose in a car.
 */
@OptIn(UnstableApi::class)
class StandIn(
    private val app: Context,
    private val ask: (String, Any?) -> Unit,
    private val goOn: () -> Unit,
    private val begin: (MediaItem) -> Unit,
) : SimpleBasePlayer(Looper.getMainLooper()) {
    private val main = Handler(Looper.getMainLooper())
    private val answers = mutableListOf<SettableFuture<Unit>>()

    /** The queue as Android sees it, without what is only known about the title that plays. */
    private var rows = emptyList<MediaItemData>()
    private var shown = describe(null, emptyList())

    /** What somebody chose, until they press play. */
    private var chosen: MediaItem? = null

    var playing: Playing? = null
        private set

    /** Whether somebody pressed something that Dart has not answered yet. */
    val isAsked get() = answers.isNotEmpty()

    fun show(playing: Playing?) {
        // Described anew, the same would start again from the place where Dart last said something about it.
        if (playing !== this.playing) {
            change(playing)
        }
        val due = answers.toList()
        answers.clear()
        due.forEach { it.set(Unit) }
        invalidateState()
    }

    private fun change(playing: Playing?) {
        val before = this.playing
        this.playing = playing
        if (playing?.queue !== before?.queue) {
            rows = playing?.queue.orEmpty().map(::describe)
        }
        val isSame = playing != null && playing.title === before?.title && playing.queue === before.queue
        shown = describe(playing, if (isSame) shown.playlist else lineUp(playing))
    }

    /** What was told once counts on by itself from then, so it is not described anew each time that somebody asks. */
    override fun getState() = shown

    private fun lineUp(playing: Playing?): List<MediaItemData> {
        if (playing == null) {
            return emptyList()
        }

        val title = describe(playing.title, rows.getOrNull(playing.place))
        return if (playing.place < 0) listOf(title) else rows.toMutableList().also { it[playing.place] = title }
    }

    private fun describe(playing: Playing?, titles: List<MediaItemData>): State {
        val commands = Player.Commands.Builder().addAll(*ALWAYS.toIntArray())
        if (playing == null) {
            return State.Builder().setAvailableCommands(commands.build()).build()
        }

        playing.commands.forEach(commands::add)
        val isMoving = playing.status == Playing.Status.PLAYING
        return State.Builder()
            .setAvailableCommands(commands.build())
            .setPlaylist(titles)
            .setCurrentMediaItemIndex(playing.place.coerceAtLeast(0))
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
            .apply { playing.loudness?.let { sayHowLoud(it) } }
            .build()
    }

    /** With this, Android gives the keys for loudness to the other device, wherever somebody presses them. */
    private fun State.Builder.sayHowLoud(loudness: Loudness) {
        setDeviceInfo(DeviceInfo.Builder(DeviceInfo.PLAYBACK_TYPE_REMOTE).setMaxVolume(LOUDEST).build())
        setDeviceVolume(loudness.level)
        setIsDeviceMuted(loudness.isMuted)
    }

    /** The queue stays the same from title to title, because only what is said beside it is another one. */
    private fun describe(title: Title, row: MediaItemData?): MediaItemData {
        val about = MediaMetadata.Builder()
            .setTitle(title.name)
            .setArtist(title.detail)
            .setAlbumTitle(title.album)
            .setMediaType(if (title.isVideo) MediaMetadata.MEDIA_TYPE_VIDEO else MediaMetadata.MEDIA_TYPE_MUSIC)
            .apply { title.picture?.let { setArtworkData(it, MediaMetadata.PICTURE_TYPE_FRONT_COVER) } }
            .build()
        return (row?.buildUpon() ?: MediaItemData.Builder(title.id).setMediaItem(name(title.id, about)))
            .setMediaMetadata(about)
            .setDurationUs(countUs(title.lengthMs) ?: row?.durationUs ?: C.TIME_UNSET)
            .setIsSeekable(true)
            .build()
    }

    private fun describe(queued: Queued): MediaItemData {
        val about = MediaMetadata.Builder()
            .setTitle(queued.name)
            .setArtist(queued.detail)
            .setArtworkUri(queued.picture?.let { Pictures.find(app, it) })
            .build()
        return MediaItemData.Builder(queued.id)
            .setMediaItem(name(queued.id, about))
            .setDurationUs(countUs(queued.lengthMs) ?: C.TIME_UNSET)
            .setIsSeekable(true)
            .build()
    }

    private fun name(id: String, about: MediaMetadata) = MediaItem.Builder().setMediaId(id).setMediaMetadata(about).build()

    private fun countUs(lengthMs: Long?) = lengthMs?.let { it * 1000 }

    /** Until this is done, whoever looks sees what they asked for. */
    private fun answer(limitMs: Long = ANSWER_LIMIT_MS): ListenableFuture<*> {
        val answer = SettableFuture.create<Unit>()
        answers += answer
        main.postDelayed({ if (answers.remove(answer)) answer.set(Unit) }, limitMs)
        return answer
    }

    /** Its name is there for the time until Dart says what plays. What does already makes way without another press. */
    override fun handleSetMediaItems(items: List<MediaItem>, startIndex: Int, startPositionMs: Long): ListenableFuture<*> {
        chosen = items.first().takeIf { it.mediaId != HEARD }
        if (playing != null && playing?.status != Playing.Status.PAUSED) {
            beginChosen()
        }
        return answer(START_LIMIT_MS)
    }

    /** Returns whether there was anything. */
    private fun beginChosen(): Boolean {
        val item = chosen ?: return false
        chosen = null
        begin(item)
        return true
    }

    override fun handlePrepare(): ListenableFuture<*> = Futures.immediateVoidFuture()

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
        if (playWhenReady && beginChosen()) {
            return answer(START_LIMIT_MS)
        }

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
        if (seekCommand == Player.COMMAND_SEEK_TO_MEDIA_ITEM) {
            playing?.queue?.getOrNull(mediaItemIndex)?.let { ask("entry", it.id) }
            return answer()
        }

        val name = nameSeek(seekCommand)
        if (name == null) {
            ask("seek", positionMs.coerceAtLeast(0))
            return answer()
        }

        ask(name, null)
        return Futures.immediateVoidFuture()
    }

    override fun handleSetDeviceVolume(deviceVolume: Int, flags: Int) = askLoudness("volume", deviceVolume)

    override fun handleIncreaseDeviceVolume(flags: Int) = askLoudness("louder", null)

    override fun handleDecreaseDeviceVolume(flags: Int) = askLoudness("quieter", null)

    override fun handleSetDeviceMuted(muted: Boolean, flags: Int) = askLoudness("mute", muted)

    private fun askLoudness(what: String, how: Any?): ListenableFuture<*> {
        ask(what, how)
        return answer()
    }

    override fun handleSetPlaybackParameters(playbackParameters: PlaybackParameters): ListenableFuture<*> {
        ask("speed", playbackParameters.speed.toDouble())
        return answer()
    }
}
