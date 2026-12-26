package org.everyfin

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.DataReader
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.ParsableByteArray
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorInput
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.ExtractorsFactory
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.SeekMap
import androidx.media3.extractor.TrackOutput
import androidx.media3.extractor.mkv.MatroskaExtractor
import androidx.media3.extractor.mp4.FragmentedMp4Extractor
import androidx.media3.extractor.mp4.Mp4Extractor
import java.io.EOFException
import java.nio.ByteBuffer

/** Subtitles stay for this long after they were shown, for whoever turns them on late or has moved them. */
private const val KEPT_US = 30_000_000L

/** A film can have dozens of subtitles, and nobody reads most of them. They never take more than this. */
private const val MOST_BYTES = 16 shl 20

/** Some of what comes next was read, and is not kept any more. */
private val GAP = mapOf("isMissing" to true)

/** What Media3 puts in front of words out of Matroska: when they begin, which always is 0 here, and when they end. */
private val FRONT = Regex("""(?:1\n|WEBVTT\n\n|Dialogue: )[\d:]+(?:[.,]\d{3})?(?: --> |,)(\d+):(\d\d):(\d\d)[:.,](\d+)[\n,]""")

/** Where the pictures of a disc say whether they need any that came before, and how. */
private const val STATE_AT = 10
private const val NEEDS_NONE = 0xC0

private const val LETTER_STYLES = 0x7374796C
private const val BOLD = 1
private const val ITALIC = 2

/** Something to show from one moment on. The names are those of `system_player.dart`. */
class InnerCue(val startUs: Long, val endUs: Long? = null, val text: String? = null, val picture: ByteArray? = null) {
    fun describe() = mapOf("start" to startUs, "end" to endUs, "text" to text, "picture" to picture)
}

/**
 * The subtitles in the file that plays. The app draws them, so nothing of Media3 needs them. They are kept here instead of
 * there while the file is read, all of them, because they are read long before they are due: whoever turns some on has at once
 * what comes next. It changes nothing of what plays, and [tell] can hand out several at once. Nobody takes them apart before
 * they are turned on.
 *
 * The thread that reads the file is another one than that of the player.
 */
@OptIn(UnstableApi::class)
class InnerSubtitles(private val tell: (place: Int, pieces: List<Map<String, Any?>>) -> Unit) {
    private class Piece(val timeUs: Long, val bytes: ByteArray)

    private class Track {
        var format: Format? = null
        val pieces = ArrayDeque<Piece>()

        /** Where the last one begins that was read and dropped before anybody saw it. */
        var droppedUs = C.TIME_UNSET
        val size get() = pieces.sumOf { it.bytes.size }

        fun describe(pieces: List<Piece>) = pieces.mapNotNull { readCue(format, it.timeUs, it.bytes)?.describe() }

        /** The last one that can be shown without those before it is needed for what comes after it. */
        fun forgetBefore(limitUs: Long) = repeat(pieces.indexOfLast { it.timeUs <= limitUs && isEntry(format, it.bytes) }) {
            pieces.removeFirst()
        }

        fun drop() {
            droppedUs = pieces.last().timeUs
            pieces.clear()
        }

        fun clear() {
            droppedUs = C.TIME_UNSET
            pieces.clear()
        }
    }

    private val tracks = mutableListOf<Track>()
    private val on = mutableSetOf<Int>()
    private var size = 0
    private var positionUs = 0L

    /** Has everything that [files] find in Matroska and MP4 come here. */
    fun listenTo(files: ExtractorsFactory) = object : ExtractorsFactory {
        override fun createExtractors() = files.createExtractors().map(::choose).toTypedArray()

        override fun createExtractors(uri: Uri, headers: Map<String, List<String>>) =
            files.createExtractors(uri, headers).map(::choose).toTypedArray()
    }

    private fun choose(extractor: Extractor) = when (extractor) {
        is MatroskaExtractor, is Mp4Extractor, is FragmentedMp4Extractor -> overhear(extractor)
        else -> extractor
    }

    fun overhear(extractor: Extractor): Extractor = Overheard(extractor)

    @Synchronized
    fun list() = tracks.map { mapOf("kind" to findKind(it.format), "language" to it.format?.language) }

    /** From now on [tell] hears of everything in this one. */
    @Synchronized
    fun turnOn(place: Int) {
        on += place
        val track = tracks.getOrNull(place) ?: return
        val front = listOfNotNull(readHeader(track.format), GAP.takeIf { track.droppedUs > positionUs })
        (front + track.describe(track.pieces)).takeIf { it.isNotEmpty() }?.let { tell(place, it) }
    }

    @Synchronized
    fun turnOff(place: Int) {
        on -= place
    }

    /** What was over long before this is of no more use. */
    @Synchronized
    fun forgetBefore(positionUs: Long) {
        this.positionUs = positionUs
        tracks.forEach { it.forgetBefore(positionUs - KEPT_US) }
        size = tracks.sumOf { it.size }
    }

    @Synchronized
    private fun begin() {
        tracks.clear()
        size = 0
    }

    @Synchronized
    private fun goTo(timeUs: Long) {
        positionUs = timeUs
        tracks.forEach(Track::clear)
        size = 0
        on.forEach { tell(it, listOf(mapOf("jump" to timeUs))) }
    }

    @Synchronized
    private fun addTrack() = tracks.size.also { tracks += Track() }

    @Synchronized
    private fun note(place: Int, format: Format) {
        tracks[place].format = format
    }

    @Synchronized
    private fun take(place: Int, timeUs: Long, bytes: ByteArray) {
        val track = tracks[place]
        val piece = Piece(timeUs, bytes)
        track.pieces += piece
        size += bytes.size
        if (place in on) {
            track.describe(listOf(piece)).takeIf { it.isNotEmpty() }?.let { tell(place, it) }
        }
        if (size > MOST_BYTES) {
            makeRoom()
        }
    }

    /**
     * What is over goes first. Then whole tracks do, and before others those that lack something already, so that as many as
     * possible have all that comes next. Those that are on go last.
     */
    private fun makeRoom() {
        tracks.forEach { it.forgetBefore(positionUs) }
        size = tracks.sumOf { it.size }
        while (size > MOST_BYTES) {
            val (_, track) = tracks.withIndex().filter { it.value.pieces.isNotEmpty() }
                .maxWith(compareBy({ it.index !in on }, { it.value.droppedUs > positionUs }, { it.value.size }))
            size -= track.size
            track.drop()
        }
    }

    /** Lets everything through but the subtitles. */
    private inner class Overheard(private val inner: Extractor) : Extractor {
        private val subtitles = mutableMapOf<Int, Heard>()

        override fun sniff(input: ExtractorInput) = inner.sniff(input)

        override fun getSniffFailureDetails() = inner.sniffFailureDetails

        override fun init(output: ExtractorOutput) {
            begin()
            subtitles.clear()
            inner.init(object : ExtractorOutput {
                override fun track(id: Int, type: Int): TrackOutput {
                    val track = output.track(id, type)
                    return if (type == C.TRACK_TYPE_TEXT) subtitles.getOrPut(id) { Heard(addTrack(), track) } else track
                }

                override fun endTracks() = output.endTracks()

                override fun seekMap(map: SeekMap) = output.seekMap(map)
            })
        }

        override fun read(input: ExtractorInput, place: PositionHolder) = inner.read(input, place)

        override fun seek(position: Long, timeUs: Long) {
            subtitles.values.forEach(Heard::forget)
            goTo(timeUs)
            inner.seek(position, timeUs)
        }

        override fun release() = inner.release()

        override fun getUnderlyingImplementation(): Extractor = inner.underlyingImplementation
    }

    /** Media3 only hears that there are such subtitles, because it waits for that. */
    private inner class Heard(private val place: Int, private val track: TrackOutput) : TrackOutput {
        private var bytes = ByteArray(1 shl 10)
        private var length = 0

        fun forget() {
            length = 0
        }

        override fun durationUs(durationUs: Long) = track.durationUs(durationUs)

        override fun format(format: Format) {
            note(place, format)
            track.format(format)
        }

        override fun sampleData(input: DataReader, length: Int, mayEnd: Boolean, part: Int): Int {
            makeRoom(length)
            val read = input.read(bytes, this.length, length)
            if (read != C.RESULT_END_OF_INPUT) {
                this.length += read
            } else if (!mayEnd) {
                throw EOFException()
            }
            return read
        }

        override fun sampleData(data: ParsableByteArray, length: Int, part: Int) {
            makeRoom(length)
            data.readBytes(bytes, this.length, length)
            this.length += length
        }

        private fun makeRoom(more: Int) {
            if (length + more > bytes.size) {
                bytes = bytes.copyOf(maxOf(length + more, bytes.size * 2))
            }
        }

        /** What has come since belongs to the next one. */
        override fun sampleMetadata(timeUs: Long, flags: Int, size: Int, offset: Int, crypto: TrackOutput.CryptoData?) {
            val end = length - offset
            take(place, timeUs, bytes.copyOfRange(end - size, end))
            bytes.copyInto(bytes, 0, end, length)
            length = offset
        }
    }
}

@OptIn(UnstableApi::class)
private fun findKind(format: Format?) = when (format?.sampleMimeType) {
    MimeTypes.APPLICATION_SUBRIP, MimeTypes.TEXT_VTT, MimeTypes.APPLICATION_TX3G -> "text"
    MimeTypes.TEXT_SSA -> "styled"
    MimeTypes.APPLICATION_PGS -> "pictures"
    else -> null
}

/** What stands before the lines of styled ones. Media3 says first which fields those have. */
@OptIn(UnstableApi::class)
private fun readHeader(format: Format?) = format?.takeIf { findKind(it) == "styled" }?.let {
    mapOf("header" to it.initializationData.lastOrNull()?.decodeToString().orEmpty())
}

/** Whether it can be shown without those before it. */
@OptIn(UnstableApi::class)
private fun isEntry(format: Format?, bytes: ByteArray) =
    format?.sampleMimeType != MimeTypes.APPLICATION_PGS ||
        (bytes.size > STATE_AT && bytes[STATE_AT].toInt() and NEEDS_NONE != 0)

/** Null for what nobody can show. */
@OptIn(UnstableApi::class)
fun readCue(format: Format?, timeUs: Long, bytes: ByteArray): InnerCue? = when (format?.sampleMimeType) {
    MimeTypes.APPLICATION_PGS -> InnerCue(timeUs, picture = bytes)
    MimeTypes.APPLICATION_TX3G -> InnerCue(timeUs, text = readMp4Words(bytes))
    MimeTypes.APPLICATION_SUBRIP, MimeTypes.TEXT_VTT, MimeTypes.TEXT_SSA -> {
        val text = bytes.decodeToString()
        FRONT.matchAt(text, 0)?.let { front ->
            val (hours, minutes, seconds, part) = front.destructured
            val whole = (hours.toLong() * 60 + minutes.toLong()) * 60 + seconds.toLong()
            val end = timeUs + whole * 1_000_000 + part.padEnd(6, '0').toLong()
            InnerCue(timeUs, end, text.substring(front.range.last + 1).trimEnd('\u0000', '\n', '\r'))
        }
    }
    else -> null
}

/** How long they are, the words, and boxes, one of which says which letters are bold or lean. SRT has codes for that. */
private fun readMp4Words(bytes: ByteArray): String {
    val data = ByteBuffer.wrap(bytes)
    val length = if (data.remaining() >= 2) data.getShort().toInt() and 0xFFFF else 0
    if (length == 0 || length > data.remaining()) {
        return ""
    }

    val isWide = length >= 2 && data.getShort(data.position()).toInt() and 0xFFFF in setOf(0xFEFF, 0xFFFE)
    val words = String(bytes, data.position(), length, if (isWide) Charsets.UTF_16 else Charsets.UTF_8)
    data.position(data.position() + length)
    val codes = sortedMapOf<Int, String>()
    while (data.remaining() >= 8) {
        val end = data.position() + data.getInt()
        if (data.getInt() == LETTER_STYLES && data.remaining() >= 2) {
            repeat(data.getShort().toInt()) {
                if (data.remaining() < 12) return@repeat
                val (from, to) = List(2) { (data.getShort().toInt() and 0xFFFF).coerceAtMost(words.length) }
                val face = data.getShort().let { data.get().toInt() }
                data.position(data.position() + 5)
                for ((bit, code) in listOf(BOLD to "b", ITALIC to "i")) {
                    if (face and bit != 0 && from < to) {
                        codes[from] = "${codes[from].orEmpty()}<$code>"
                        codes[to] = "</$code>${codes[to].orEmpty()}"
                    }
                }
            }
        }
        if (end !in data.position()..bytes.size) {
            break
        }

        data.position(end)
    }
    var at = 0
    return buildString {
        for ((place, code) in codes) {
            append(words, at, place).append(code)
            at = place
        }
        append(words, at, words.length)
    }
}
