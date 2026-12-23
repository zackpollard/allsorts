package io.github.zackpollard.allsorts

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.hls.playlist.DefaultHlsPlaylistParserFactory
import androidx.media3.exoplayer.hls.playlist.HlsMediaPlaylist
import androidx.media3.exoplayer.hls.playlist.HlsMultivariantPlaylist
import androidx.media3.exoplayer.hls.playlist.HlsPlaylist
import androidx.media3.exoplayer.hls.playlist.HlsPlaylistParserFactory
import androidx.media3.exoplayer.upstream.ParsingLoadable

/** For so much of a list, reading it waits a second longer. After an evening that of a channel is a megabyte. */
private const val LENGTH_PER_SECOND = 100_000

private val LONGEST_PIECE = Regex("(?<=#EXT-X-TARGETDURATION:)\\d+")

/**
 * Says that the pieces of a video are shorter than they are, because Media3 looks for new ones only that often. A channel
 * begins with one or two pieces, so it would run dry while the next one is there already.
 */
fun hurry(list: String) = LONGEST_PIECE.find(list)?.let { longest ->
    val seconds = minOf(longest.value.toLong(), 1L + list.length / LENGTH_PER_SECOND)
    list.replaceRange(longest.range, "$seconds")
} ?: list

@OptIn(UnstableApi::class)
class QuickLists : HlsPlaylistParserFactory {
    private val inner = DefaultHlsPlaylistParserFactory()

    override fun createPlaylistParser() = hurried(inner.createPlaylistParser())

    override fun createPlaylistParser(all: HlsMultivariantPlaylist, before: HlsMediaPlaylist?) =
        hurried(inner.createPlaylistParser(all, before))

    private fun hurried(parser: ParsingLoadable.Parser<HlsPlaylist>) = ParsingLoadable.Parser<HlsPlaylist> { uri, list ->
        parser.parse(uri, hurry(list.bufferedReader().readText()).byteInputStream())
    }
}
