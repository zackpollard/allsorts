package org.everyfin

import android.app.ActivityManager
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.FileDataSource
import androidx.media3.exoplayer.DecoderCounters
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.hls.DefaultHlsExtractorFactory
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.hls.playlist.DefaultHlsPlaylistTracker
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.trackselection.AdaptiveTrackSelection
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.trackselection.ExoTrackSelection
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.text.SubtitleParser
import androidx.media3.extractor.ts.DefaultTsPayloadReaderFactory
import androidx.media3.extractor.ts.TsExtractor

private const val CONNECT_MS = 10_000

/** Servers answer only once they have made what was asked for. */
private const val ANSWER_MS = 60_000

/** How much has to be there to start, and to go on after it ran dry. */
private const val START_MS = 1_000
private const val RESTART_MS = 2_000
private const val AHEAD_MS = 50_000

/** Where a list begins. Media3 takes 0 as "wherever that is best", which is near the end of one that grows. */
private const val LIST_BEGINNING_MS = 1L

/** A jump to the very end of a video that is still being made would wait for a piece that may never come. */
private const val OFF_THE_END_MS = 1_000L

/** Where this app offers its own lists, as in `LoopbackRelay` in Dart. */
const val OWN_HOST = "127.0.0.1"

/** The places in a file without an index are found by its clock, of which there is little where a second takes much. */
private const val CLOCK_SEARCH_BYTES = 1_500 * TsExtractor.TS_PACKET_SIZE

/** So often it is looked whether there still is a picture. */
private const val WATCH_MS = 1_000L

/** And so often whether a receiver takes the sound again that a film waits for. */
private const val WAITING_MS = 250L

/** What waits to be decoded is enough for a picture. */
private const val ENOUGH_FOR_PICTURE_MS = 2_000L

/** After so many pieces of a video, every decoder has a picture to show. */
private const val FED = 24

/** What the app wants to be played, as in `VideoPlayer.open` in Dart. */
class Wish(
    val uri: Uri,
    val agent: String,
    val isGrowing: Boolean,
    val hasPicture: Boolean,
    val hasSound: Boolean,
    /** Nobody sees the picture. Without anything to draw on, its first one would be waited for without end. */
    val isSoundAlone: Boolean,
    val frameRate: Double?,
)

/** Media3 only hears that a receiver takes sound again once it has played some, so a film that waits for it has to ask. */
@OptIn(UnstableApi::class)
private class TrackChoice(context: Context, qualities: ExoTrackSelection.Factory) : DefaultTrackSelector(context, qualities) {
    fun chooseAgain() = invalidate(null)
}

/** What came of something that was asked for. */
interface Answer {
    fun give(value: Any?)

    fun fail(reason: String, isRefusal: Boolean = false)
}

/**
 * Plays one video with Media3. All of it is for the thread of the [looper], which never is the main one, because letting go
 * of a player can take half a second.
 */
@OptIn(UnstableApi::class)
class Video(
    private val context: Context,
    private val looper: Looper,
    private val wish: Wish,
    private val blind: BlindDecoders,
    private val receiver: Receiver,
    private val chip: Chip,
    isUnseen: Boolean,
    private val onFirstPicture: () -> Unit,
    private val tell: (what: String, about: Map<String, Any?>) -> Unit,
) : Player.Listener, AnalyticsListener {
    private val clock = Handler(looper)
    private val choice = DecoderChoice(blind)
    private lateinit var renderers: Renderers
    private lateinit var trackChoice: TrackChoice

    /** For a list that this app has written. Others are left to Media3. */
    private val qualities = if (wish.uri.host == OWN_HOST) QualityChoice() else null

    /** Whether nobody may see the picture. The sound goes on without it, and the picture comes back wherever that is by then. */
    var isUnseen = isUnseen || wish.isSoundAlone
        set(value) {
            field = value || wish.isSoundAlone
            isComingBack = !field
            watch.reset()
            player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, field)
                .build()
        }

    /** Media3 takes a moment to find the picture again. */
    private var isComingBack = false
    private var player = newPlayer()

    /** The thread that decodes looks at this one too. */
    @Volatile
    private var preparing: Answer? = null
    private val watch = PictureWatch { choosePatienceMs(wish.frameRate, isSecondTry) }
    private val losses = LossWatch()
    private val received = Received(SystemClock::elapsedRealtime)
    private val subtitles = InnerSubtitles { place, pieces -> tell("subtitles", mapOf("place" to place, "pieces" to pieces)) }
    private val decoderWait = DecoderWait(chip, SystemClock.elapsedRealtime(), wish.isGrowing)

    /** How often it was tried to get a picture, each time with a player of its own. */
    private var tries = 1

    /** Whether the chip has just this one try left. */
    private var isSecondTry = false
    private val look = object : Runnable {
        override fun run() {
            checkPicture()
            subtitles.forgetBefore(player.currentPosition * 1_000)
            if (losses.isWaiting && !player.currentTracks.isEmpty) {
                isWhole()
                trackChoice.chooseAgain()
            }
            clock.postDelayed(this, if (losses.isWaiting) WAITING_MS else WATCH_MS)
        }
    }

    private val isList = wish.uri.path.orEmpty().endsWith(".m3u8")
    private var startMs = 0L
    private val jumps = mutableListOf<Answer>()
    private var surface: Surface? = null

    @Volatile
    private var hasShown = false
    private var isWanted = false
    private var isEndTold = false
    private var isPassedOn = false

    /** Left out by the decoders that this video had before. */
    private var dropped = 0

    /** Whether the screen is busy changing its rate. Until it is done, nobody would see how the video begins. */
    var isScreenBusy = false
        set(value) {
            field = value
            settle()
        }

    private fun newPlayer(): ExoPlayer {
        renderers = Renderers(context, choice, wish.frameRate, chip, ::mayTryAgain)
        trackChoice = TrackChoice(context, qualities ?: AdaptiveTrackSelection.Factory())
        val memory = context.getSystemService(ActivityManager::class.java)
        val device = ActivityManager.MemoryInfo().also(memory::getMemoryInfo).totalMem
        val load = DefaultLoadControl.Builder()
            .setBufferDurationsMs(AHEAD_MS, AHEAD_MS, START_MS, RESTART_MS)
            .setTargetBufferBytes(chooseBufferBytes(device, memory.memoryClass.toLong() shl 20))
            .build()
        // The app draws the subtitles. And what a receiver takes may change while the screen changes its rate.
        trackChoice.setParameters(
            trackChoice.buildUponParameters()
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, isUnseen)
                .setAllowInvalidateSelectionsOnRendererCapabilitiesChange(true),
        )
        val content = if (wish.hasPicture) C.AUDIO_CONTENT_TYPE_MOVIE else C.AUDIO_CONTENT_TYPE_MUSIC
        return ExoPlayer.Builder(context, renderers)
            .setLooper(looper)
            .setLoadControl(load)
            .setTrackSelector(trackChoice)
            .setVideoChangeFrameRateStrategy(C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_OFF)
            .setUsePlatformDiagnostics(false)
            // Where that is needed Locks.kt does it, also between two songs. A TV stays awake by its picture.
            .setWakeMode(C.WAKE_MODE_NONE)
            .build()
            .also {
                it.addListener(this)
                it.addAnalyticsListener(this)
                it.setAudioAttributes(
                    AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(content).build(),
                    false,
                )
            }
    }

    private fun newSource(): MediaSource {
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(wish.agent)
            .setConnectTimeoutMs(CONNECT_MS)
            .setReadTimeoutMs(ANSWER_MS)
            .setAllowCrossProtocolRedirects(true)
            .setTransferListener(received)
        // Broadcasts begin where their encoder calls it a good place to, which is not always one by the book.
        val flags = DefaultTsPayloadReaderFactory.FLAG_ALLOW_NON_IDR_KEYFRAMES
        if (!isList) {
            val files = DefaultExtractorsFactory()
                .setConstantBitrateSeekingEnabled(true)
                .setTsExtractorFlags(flags)
                .setTsExtractorTimestampSearchBytes(CLOCK_SEARCH_BYTES)
                .setSubtitleParserFactory(SubtitleParser.Factory.UNSUPPORTED)
            // What somebody has taken along is a file of this device.
            val source = if (wish.uri.scheme == "file") FileDataSource.Factory().setListener(received) else http
            return ProgressiveMediaSource.Factory(source, subtitles.listenTo(files))
                .setLoadErrorHandlingPolicy(if (wish.isGrowing) OneWay() else DefaultLoadErrorHandlingPolicy())
                .createMediaSource(MediaItem.fromUri(wish.uri))
        }

        // How long to wait for a list that has stopped growing is up to the app, so it is asked for again without end.
        return HlsMediaSource.Factory(http)
            .setExtractorFactory(
                DefaultHlsExtractorFactory(flags, false).setSubtitleParserFactory(SubtitleParser.Factory.UNSUPPORTED),
            )
            .setAllowChunklessPreparation(false)
            .setPlaylistParserFactory(QuickLists())
            .setLoadErrorHandlingPolicy(if (qualities == null) DefaultLoadErrorHandlingPolicy() else SameQuality())
            .setPlaylistTrackerFactory { data, errors, parsers, cmcd, executor ->
                DefaultHlsPlaylistTracker(data, errors, parsers, cmcd, Double.MAX_VALUE, executor)
            }
            .createMediaSource(
                // It would go faster by itself to catch up with what is broadcast.
                MediaItem.Builder()
                    .setUri(wish.uri)
                    .setMimeType(MimeTypes.APPLICATION_M3U8)
                    .setLiveConfiguration(
                        MediaItem.LiveConfiguration.Builder().setMinPlaybackSpeed(1f).setMaxPlaybackSpeed(1f).build(),
                    )
                    .build(),
            )
    }

    fun prepare(fromMs: Long, answer: Answer) {
        preparing = answer
        startMs = if (isList) maxOf(fromMs, LIST_BEGINNING_MS) else fromMs
        player.setMediaSource(newSource(), startMs)
        player.prepare()
        clock.post(look)
    }

    /** Null while there is nothing to draw on. */
    fun setSurface(next: Surface?) {
        surface = next
        player.setVideoSurface(next)
    }

    fun play() {
        isWanted = true
        isEndTold = false
        player.play()
        settle()
    }

    fun pause() = player.pause()

    fun seek(toMs: Long, answer: Answer) {
        if (player.playbackState == Player.STATE_IDLE) {
            return answer.fail("It has failed before")
        }

        if (!player.isCurrentMediaItemSeekable) {
            return answer.fail("This video goes in one direction only")
        }

        val length = player.duration
        // It reads the list again every few seconds, and what has come since is not there for it.
        if (player.isCurrentMediaItemDynamic && length != C.TIME_UNSET && toMs > length) {
            return answer.fail("There is nothing there yet")
        }

        val last = if (wish.isGrowing && length != C.TIME_UNSET) maxOf(length - OFF_THE_END_MS, 0) else toMs
        jumps += answer
        isEndTold = false
        // Media3 is ready again after the last of several, also when it was there already.
        player.seekTo(minOf(toMs, last))
    }

    /** Returns false when the sound is not ours to change. */
    fun setSpeed(speed: Float): Boolean {
        val isNormal = speed == 1f
        if (!isNormal && !decodeSound(true)) {
            return false
        }

        player.setPlaybackSpeed(speed)
        if (isNormal) {
            decodeSound(player.volume < 1)
        }
        return true
    }

    /** What is there already is played as it is. */
    fun setBitrate(bitrate: Int) {
        qualities?.bitrate = bitrate
    }

    fun setVolume(volume: Float) {
        player.volume = volume
        decodeSound(volume < 1 || player.playbackParameters.speed != 1f)
    }

    /** Returns false when only the receiver can decode it. */
    private fun decodeSound(isAlways: Boolean): Boolean {
        if (renderers.sound.isAlwaysDecoded == isAlways) {
            return true
        }

        val format = sounds.firstOrNull { it.isSelected }?.getTrackFormat(0)
        if (isAlways && isPassedOn && format != null &&
            MediaCodecUtil.getDecoderInfosSoftMatch(MediaCodecSelector.DEFAULT, format, false, false).isEmpty()
        ) {
            return false
        }

        renderers.sound.isAlwaysDecoded = isAlways
        if (isPassedOn) {
            // Media3 only makes up its mind about this when the sound begins.
            val chosen = player.trackSelectionParameters
            player.trackSelectionParameters = chosen.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true).build()
            player.trackSelectionParameters = chosen
        }
        return true
    }

    private val sounds get() = player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }

    fun countSounds() = sounds.size

    fun chooseSound(ordinal: Int): Boolean {
        val sound = sounds[ordinal]
        if (!sound.isTrackSupported(0, true)) {
            return false
        }

        if (!sound.isSelected) {
            player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                .setOverrideForType(TrackSelectionOverride(sound.mediaTrackGroup, 0))
                .build()
        }
        return true
    }

    fun listSubtitles() = subtitles.list()

    fun readSubtitles(place: Int) = subtitles.turnOn(place)

    fun leaveSubtitles(place: Int) = subtitles.turnOff(place)

    /** Of the decoder that is at work now. */
    private val counters get() = player.videoDecoderCounters?.apply { ensureUpdated() }

    val positionMs get() = player.currentPosition

    fun describe() = mapOf(
        "hasPicture" to hasShown,
        "decoder" to renderers.pictureDecoder?.name,
        "isChip" to renderers.pictureDecoder?.hardwareAccelerated,
        "isDolbyVision" to (renderers.pictureDecoder?.isForDolbyVision == true),
        "dropped" to dropped + (counters?.droppedBufferCount ?: 0),
        "tries" to tries,
        "colours" to when (player.videoFormat?.colorInfo?.colorTransfer) {
            C.COLOR_TRANSFER_ST2084 -> "pq"
            C.COLOR_TRANSFER_HLG -> "hlg"
            else -> null
        },
        "received" to received.bytes,
        "busy" to received.busyMs,
        "buffered" to player.totalBufferedDuration,
    )

    fun close() {
        clock.removeCallbacksAndMessages(null)
        release()
        takeWaiting().forEach { it.fail("Closed") }
    }

    private fun release() {
        var hasLetGo = true
        // It says so when the decoder does not go in time, and that is no failure of the video.
        player.removeListener(this)
        player.removeAnalyticsListener(this)
        player.addListener(object : Player.Listener {
            override fun onPlayerError(error: PlaybackException) {
                hasLetGo = false
            }
        })
        player.release()
        // One that never even began to work can hang as well.
        val decoder = if (hasLetGo) renderers.pictureDecoder else renderers.failing?.decoder
        chip.onReleased(decoder, SystemClock.elapsedRealtime(), hasLetGo)
    }

    private fun takeWaiting() = (listOfNotNull(preparing) + jumps).also {
        preparing = null
        jumps.clear()
    }

    private fun fail(reason: String, isRefusal: Boolean, isDecoderLost: Boolean = false) {
        val isPrepared = preparing == null
        player.stop()
        takeWaiting().forEach { it.fail(reason, isRefusal) }
        if (isPrepared) {
            tell("failed", mapOf("reason" to reason, "isRefusal" to isRefusal, "isDecoderLost" to isDecoderLost))
        }
    }

    /** Answers what waited for the player to get to where it is now. */
    private fun settle() {
        val isOver = player.playbackState == Player.STATE_ENDED
        if (!isOver && player.playbackState != Player.STATE_READY) {
            return
        }

        if (preparing != null) {
            val isPictureDue = !hasShown && player.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO)
            if (!isWhole() || (!isOver && (isScreenBusy || isPictureDue))) {
                return
            }
        }

        takeWaiting().forEach { it.give(null) }
        if (isOver && isWanted && !isEndTold) {
            isEndTold = true
            tell("ended", emptyMap())
        }
    }

    /** Returns false while something is missing, and gives up once that is not worth waiting for. */
    private fun isWhole(): Boolean {
        val loss = findLoss(player.currentTracks)
        val verdict = losses.judge(SystemClock.elapsedRealtime(), loss, isBegun = preparing == null, isScreenBusy)
        if (loss != null && verdict != Verdict.WAIT) {
            fail(loss.reason, isRefusal = verdict == Verdict.REFUSE)
        }
        return loss == null
    }

    private fun findLoss(tracks: Tracks) = findLoss(
        picture = if (isUnseen || isComingBack) UNSEEN else tracks.findPart(C.TRACK_TYPE_VIDEO, isExpected = wish.hasPicture),
        sound = tracks.findPart(C.TRACK_TYPE_AUDIO, isExpected = wish.hasSound),
        isKnownToReceiver = sounds.any { receiver.knows(it.getTrackFormat(0)) },
        isChipInDoubt = choice.isReduced && decoderWait.isRightAfter,
    )

    private fun Tracks.findPart(type: @C.TrackType Int, isExpected: Boolean) =
        Part(isExpected, isThere = containsType(type), isPlaying = isTypeSelected(type))

    /** Some decoders take a video, and then neither show it nor complain. */
    private fun checkPicture() {
        val counts = counters ?: return watch.reset()
        val isAhead = player.totalBufferedDuration >= ENOUGH_FOR_PICTURE_MS || !player.isLoading
        val hasMore = (0 until player.rendererCount)
            .any { player.getRendererType(it) == C.TRACK_TYPE_VIDEO && !player.getRenderer(it).isEnded }
        // Media3 stands still while a decoder opens, and says nothing of what has come in since.
        val isOpening = isBeforePicture && renderers.isOpening
        val isDue = isOpening || surface != null && hasMore && player.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO) &&
            (player.isPlaying || (!hasShown && player.playbackState == Player.STATE_BUFFERING && isAhead))
        val pictures = counts.renderedOutputBufferCount + counts.skippedOutputBufferCount + counts.droppedBufferCount
        if (!watch.isStuck(SystemClock.elapsedRealtime(), pictures, renderers.answers, isDue)) {
            return
        }

        val failed = renderers.pictureDecoder.takeUnless { isOpening }
        val reason = failed?.let { "No picture came out of $it" } ?: "No answer from ${renderers.failing?.decoder ?: "the decoder"}"
        if (mayTryOnce()) {
            return tryAgain(reason)
        }

        if (failed == null || !choice.exclude(failed)) {
            return fail(reason, isRefusal = !isOpening && !decoderWait.isRightAfter)
        }

        // A file that somebody has packed anew can be the reason itself, and so can the video before.
        if (!isList && !decoderWait.isRightAfter && pictures == 0 && counts.queuedInputBufferCount >= FED) {
            blind.add(failed)
        }

        // Another decoder may do better, and without one Media3 says that the picture cannot be decoded.
        renderers.giveUp()
        val place = player.currentPosition
        watch.reset()
        hasShown = false
        isSecondTry = false
        player.stop()
        player.seekTo(place)
        player.prepare()
    }

    override fun onPlaybackStateChanged(state: Int) = settle()

    override fun onRenderedFirstFrame() {
        hasShown = true
        isSecondTry = false
        renderers.pictureDecoder?.let(chip::onShown)
        onFirstPicture()
        settle()
    }

    override fun onVideoSizeChanged(size: VideoSize) {
        if (size.width > 0) {
            tell("picture", mapOf("width" to size.width * size.pixelWidthHeightRatio.toDouble(), "height" to size.height.toDouble()))
        }
    }

    /** Sound that a receiver takes again can be ready at once, and nothing else would say so. */
    override fun onTracksChanged(tracks: Tracks) {
        isComingBack = false
        if (!tracks.isEmpty && isWhole()) {
            settle()
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        val reason = describe(error)
        if (isDecoderTaken(error.errorCode, error.causes)) {
            val wait = if (preparing != null) decoderWait.findNext(SystemClock.elapsedRealtime()) else null
            if (wait != null) {
                return tryAgain(reason, wait)
            }
        } else if (isPictureLost(error.errorCode, (error as? ExoPlaybackException)?.rendererFormat) && mayTryOnce()) {
            return tryAgain(reason)
        }

        fail(
            reason,
            isRefusal(error.errorCode, error.causes, decoderWait.isRightAfter),
            isDecoderLost(error.errorCode, error.causes),
        )
    }

    private val isBeforePicture get() = preparing != null && !hasShown

    /** Whether there will be another try after this. The thread that decodes asks before it lets a program take over. */
    private fun mayTryAgain(failing: Asked, fault: Exception) = if (isTaken(fault)) {
        preparing != null && decoderWait.mayWait(SystemClock.elapsedRealtime())
    } else {
        isBeforePicture && decoderWait.mayTryOnce(failing)
    }

    /** The chip has failed, and not because it is taken. Says whether it is tried once more, and notes it in any case. */
    private fun mayTryOnce(): Boolean {
        val failing = renderers.failing ?: return false
        if (isBeforePicture) {
            return decoderWait.tryOnce(failing)
        }

        chip.onFailed(failing.decoder)
        return false
    }

    /**
     * With a new player, because where this was reported one that had failed once never played again. Without a time to [wait]
     * this is the only other try, and begins as soon as the chip has had a rest.
     */
    private fun tryAgain(reason: String, wait: Long? = null) {
        release()
        player = newPlayer()
        player.setVideoSurface(surface)
        player.setMediaSource(newSource(), startMs)
        watch.reset()
        tries++
        isSecondTry = wait == null
        val rest = wait ?: chip.findRest(SystemClock.elapsedRealtime())
        tell("again", mapOf("reason" to reason, "wait" to rest))
        clock.postDelayed({ player.prepare() }, rest)
    }

    /** What Media3 says of its own accord comes only with every fiftieth. */
    override fun onVideoDisabled(time: AnalyticsListener.EventTime, counts: DecoderCounters) {
        dropped += counts.droppedBufferCount
    }

    override fun onAudioTrackInitialized(time: AnalyticsListener.EventTime, track: AudioSink.AudioTrackConfig) {
        isPassedOn = isEncoded(track.encoding)
    }
}
