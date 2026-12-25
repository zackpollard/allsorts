package io.github.zackpollard.allsorts

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Timeline
import androidx.media3.common.TrackGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.chunk.Chunk
import androidx.media3.exoplayer.source.chunk.MediaChunk
import androidx.media3.exoplayer.source.chunk.MediaChunkIterator
import androidx.media3.exoplayer.trackselection.BaseTrackSelection
import androidx.media3.exoplayer.trackselection.ExoTrackSelection
import androidx.media3.exoplayer.trackselection.FixedTrackSelection
import androidx.media3.exoplayer.upstream.BandwidthMeter
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy

/** No decoder takes more than this in advance. */
private const val DECODED_AHEAD_US = 2_000_000L

/** Where the quality that was asked for is among [bitrates]. As long as nobody has asked, it is the [first] on the list. */
fun findAskedFor(bitrates: List<Int>, asked: Int?, first: Int) =
    bitrates.indexOf(asked).takeIf { it >= 0 } ?: first.coerceIn(bitrates.indices)

/**
 * A slow line would be busy for long with a large piece, so it leaves that for a smaller one, as long as it begins far enough
 * ahead of the picture. Once the decoders have some of what it belongs to, Media3 asks for the same one again.
 */
fun isWorthLeaving(bitrate: Int, asked: Int?, aheadUs: Long) = asked != null && asked < bitrate && aheadUs >= DECODED_AHEAD_US

/**
 * Has a video come in with the quality that the app asked for last, and plays what is there already as it is. Media3 would
 * choose by itself, and does not know that the server only makes what the app has asked it for.
 */
@OptIn(UnstableApi::class)
class QualityChoice : ExoTrackSelection.Factory {
    /** In bits a second. The thread that loads reads it. */
    @Volatile
    var bitrate: Int? = null

    override fun createTrackSelections(
        definitions: Array<out ExoTrackSelection.Definition?>,
        meter: BandwidthMeter,
        id: MediaSource.MediaPeriodId,
        timeline: Timeline,
    ): Array<ExoTrackSelection?> = Array(definitions.size) { index ->
        definitions[index]?.run {
            if (tracks.size == 1) FixedTrackSelection(group, tracks[0], type) else AskedFor(group, tracks, type)
        }
    }

    private inner class AskedFor(group: TrackGroup, tracks: IntArray, type: Int) : BaseTrackSelection(group, tracks, type) {
        private var selected = find()

        /** Where the piece begins that was left last. Nobody leaves the same one twice. */
        private var leftUs = C.TIME_UNSET

        private fun find() = findAskedFor(List(length()) { getFormat(it).bitrate }, bitrate, first = indexOf(0))

        override fun getSelectedIndex() = selected

        override fun getSelectionReason() = C.SELECTION_REASON_MANUAL

        override fun getSelectionData(): Any? = null

        override fun updateSelectedTrack(
            positionUs: Long,
            bufferedUs: Long,
            availableUs: Long,
            queue: List<MediaChunk>,
            next: Array<out MediaChunkIterator>,
        ) {
            selected = find()
        }

        override fun shouldCancelChunkLoad(positionUs: Long, loading: Chunk, queue: List<MediaChunk>): Boolean {
            val begins = loading.startTimeUs
            val isLeft = begins != leftUs && isWorthLeaving(loading.trackFormat.bitrate, bitrate, begins - positionUs)
            if (isLeft) {
                leftUs = begins
            }
            return isLeft
        }
    }
}

/** What did not come in of one quality is asked for again, and not in another one. */
@OptIn(UnstableApi::class)
class SameQuality : DefaultLoadErrorHandlingPolicy() {
    override fun getFallbackSelectionFor(
        options: LoadErrorHandlingPolicy.FallbackOptions,
        error: LoadErrorHandlingPolicy.LoadErrorInfo,
    ): LoadErrorHandlingPolicy.FallbackSelection? = null
}
