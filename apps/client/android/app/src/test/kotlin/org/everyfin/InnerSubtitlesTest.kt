package org.everyfin

import androidx.media3.common.C
import androidx.media3.common.DataReader
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.ParsableByteArray
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorInput
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.SeekMap
import androidx.media3.extractor.TrackOutput
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

private const val SECOND = 1_000_000L

private fun newFormat(kind: String, vararg data: String) = Format.Builder().setSampleMimeType(kind)
    .setInitializationData(data.map(String::toByteArray)).build()

/** Finds the tracks it is given, and reads what it is told. */
private class FakeFile(private val tracks: List<Pair<Int, Format>>) : Extractor {
    lateinit var found: List<TrackOutput>
    var soughtUs: Long? = null

    override fun sniff(input: ExtractorInput) = true

    override fun init(output: ExtractorOutput) {
        found = tracks.mapIndexed { id, (type, format) -> output.track(id, type).also { it.format(format) } }
        output.endTracks()
    }

    override fun read(input: ExtractorInput, place: PositionHolder) = Extractor.RESULT_CONTINUE

    override fun seek(position: Long, timeUs: Long) {
        soughtUs = timeUs
    }

    override fun release() = Unit
}

/** In as many steps as it takes, as from a slow server. */
private fun TrackOutput.send(bytes: ByteArray) {
    var at = 0
    while (at < bytes.size) {
        at += sampleData({ into, offset, length ->
            minOf(length, 700).also { bytes.copyInto(into, offset, at, at + it) }
        }, bytes.size - at, false)
    }
}

/** What Media3 gets to hear. */
private class FakeTrack : TrackOutput {
    var format: Format? = null
    var samples = 0

    override fun format(format: Format) {
        this.format = format
    }

    override fun sampleData(input: DataReader, length: Int, mayEnd: Boolean, part: Int) = length.also { samples++ }

    override fun sampleData(data: ParsableByteArray, length: Int, part: Int) {
        samples++
    }

    override fun sampleMetadata(timeUs: Long, flags: Int, size: Int, offset: Int, crypto: TrackOutput.CryptoData?) {
        samples++
    }
}

private class FakeMedia3 : ExtractorOutput {
    val tracks = mutableMapOf<Int, FakeTrack>()

    override fun track(id: Int, type: Int) = tracks.getOrPut(id) { FakeTrack() }

    override fun endTracks() = Unit

    override fun seekMap(map: SeekMap) = Unit
}

class InnerSubtitlesTest {
    private val told = mutableListOf<Pair<Int, List<Map<String, Any?>>>>()
    private val sut = InnerSubtitles { place, cues -> told += place to cues }
    private val media3 = FakeMedia3()
    private lateinit var file: FakeFile
    private lateinit var heard: Extractor

    private fun open(vararg subtitles: Format) {
        file = FakeFile(
            listOf(C.TRACK_TYPE_VIDEO to newFormat(MimeTypes.VIDEO_H264)) + subtitles.map { C.TRACK_TYPE_TEXT to it },
        )
        heard = sut.overhear(file)
        heard.init(media3)
    }

    /** As Media3 has them, with what it puts in front of the words. */
    private fun read(place: Int, second: Long, bytes: ByteArray) = file.found[place + 1].run {
        send(bytes)
        sampleMetadata(second * SECOND, C.BUFFER_FLAG_KEY_FRAME, bytes.size, 0, null)
    }

    private fun read(place: Int, second: Long, text: String) =
        read(place, second, "1\n00:00:00,000 --> 00:00:02,000\n$text\n".toByteArray())

    private val texts get() = told.flatMap { (_, cues) -> cues.map { it["text"] } }

    /** The start of a picture, which needs those before it unless [isEntry]. */
    private fun newPicture(isEntry: Boolean = true) = ByteArray(20).also { it[10] = if (isEntry) 0x80.toByte() else 0 }

    @Test
    fun `lists what is in the file`() {
        open(
            newFormat(MimeTypes.APPLICATION_SUBRIP),
            newFormat(MimeTypes.APPLICATION_VOBSUB),
            newFormat(MimeTypes.TEXT_SSA, "Format: Start, End", "[Script Info]"),
            newFormat(MimeTypes.APPLICATION_PGS),
        )

        assertEquals(listOf("text", null, "styled", "pictures"), sut.list().map { it["kind"] })
    }

    @Test
    fun `begins styled ones with what stands before their lines`() {
        open(newFormat(MimeTypes.TEXT_SSA, "Format: Start, End", "[Script Info]"))
        read(0, 1, "One")

        sut.turnOn(0)

        val pieces = told.single().second
        assertEquals(mapOf("header" to "[Script Info]"), pieces.first())
        assertEquals("One", pieces.last()["text"])
    }

    @Test
    fun `lets Media3 know of them and keeps what is in them`() {
        open(newFormat(MimeTypes.APPLICATION_SUBRIP))
        file.found.first().sampleMetadata(0, 0, 0, 0, null)
        read(0, 1, "Hello")

        assertEquals(MimeTypes.APPLICATION_SUBRIP, media3.tracks[1]?.format?.sampleMimeType)
        assertEquals(listOf(1, 0), media3.tracks.values.map { it.samples })
    }

    @Test
    fun `hands out what was read before somebody wanted it, and then all that comes`() {
        open(newFormat(MimeTypes.APPLICATION_SUBRIP), newFormat(MimeTypes.APPLICATION_SUBRIP))
        read(0, 1, "One")
        read(1, 1, "Another")
        assertEquals(emptyList<Any>(), told)

        sut.turnOn(0)
        read(0, 5, "Two")
        read(1, 5, "Another")
        sut.turnOff(0)
        read(0, 9, "Three")

        assertEquals(listOf("One", "Two"), texts)
        assertEquals(listOf(0, 0), told.map { it.first })
    }

    @Test
    fun `hands out several at once`() {
        open(newFormat(MimeTypes.APPLICATION_SUBRIP), newFormat(MimeTypes.APPLICATION_SUBRIP))
        sut.turnOn(0)
        sut.turnOn(1)
        read(1, 1, "Second")
        read(0, 1, "First")

        assertEquals(listOf("Second", "First"), texts)
    }

    @Test
    fun `takes a piece together that comes in parts, and leaves the start of the next one`() {
        open(newFormat(MimeTypes.APPLICATION_PGS))
        sut.turnOn(0)
        val both = ByteArray(5000) { it.toByte() }
        file.found[1].run {
            send(both.copyOf(1000))
            send(both.copyOfRange(1000, 5000))
            sampleMetadata(SECOND, 0, 3000, 2000, null)
            sampleMetadata(2 * SECOND, 0, 2000, 0, null)
        }

        val (first, second) = told.map { (_, cues) -> cues.single()["picture"] as ByteArray }
        assertArrayEquals(both.copyOf(3000), first)
        assertArrayEquals(both.copyOfRange(3000, 5000), second)
    }

    @Test
    fun `starts over when the player goes elsewhere, and says so`() {
        open(newFormat(MimeTypes.APPLICATION_SUBRIP))
        read(0, 1, "Before")
        heard.seek(1000, 600 * SECOND)
        assertEquals(600 * SECOND, file.soughtUs)

        sut.turnOn(0)
        read(0, 601, "After")
        heard.seek(0, 0)

        assertEquals(listOf("After", null), texts)
        assertEquals(mapOf("jump" to 0L), told.last().second.single())
    }

    @Test
    fun `is still on for the same place when the file is opened again`() {
        open(newFormat(MimeTypes.APPLICATION_SUBRIP))
        read(0, 1, "Old")
        sut.turnOn(0)
        heard.init(media3)
        read(0, 1, "New")

        assertEquals(listOf("Old", "New"), texts)
        assertEquals(1, sut.list().size)
    }

    @Test
    fun `forgets what is long over, but not what is still on screen`() {
        open(newFormat(MimeTypes.APPLICATION_PGS))
        for ((second, isEntry) in listOf(1L to true, 10L to true, 20L to false, 100L to true)) {
            read(0, second, newPicture(isEntry))
        }

        sut.forgetBefore(60 * SECOND)
        sut.turnOn(0)

        assertEquals(listOf(10L, 20L, 100L), told.single().second.map { it["start"] as Long / SECOND })
    }

    private fun openPictures(count: Int) = open(*Array(count) { newFormat(MimeTypes.APPLICATION_PGS) })

    /** What somebody gets to hear who turns this one on now. */
    private fun turnOn(place: Int): List<Map<String, Any?>> {
        told.clear()
        sut.turnOn(place)
        return told.flatMap { it.second }
    }

    private fun startsOf(pieces: List<Map<String, Any?>>) = pieces.mapNotNull { it["start"] as Long? }.map { it / SECOND }

    private val gap = mapOf("isMissing" to true)

    @Test
    fun `forgets first what is over when there is no end to them`() {
        openPictures(2)
        for (second in 1L..3L) {
            read(0, second, ByteArray(2 shl 20) { 0x80.toByte() })
        }
        sut.forgetBefore(3 * SECOND)
        for (second in 4L..9L) {
            read(1, second, ByteArray(2 shl 20) { 0x80.toByte() })
        }

        assertEquals(listOf(3L), startsOf(turnOn(0)))
        assertEquals((4L..9L).toList(), startsOf(turnOn(1)))
    }

    @Test
    fun `does without as few as it can, and says that something is missing`() {
        openPictures(4)
        for (second in 1L..4L) {
            read(0, second, ByteArray(1 shl 20))
            for (place in 1..3) {
                read(place, second, ByteArray((if (place == 2) 6 else 3) shl 18))
            }
        }
        read(0, 5, ByteArray(1 shl 20))
        for (place in 1..3) {
            read(place, 5, ByteArray(1 shl 18))
        }

        assertEquals((1L..5L).toList(), startsOf(turnOn(0)))
        assertEquals((1L..5L).toList(), startsOf(turnOn(1)))
        assertEquals((1L..5L).toList(), startsOf(turnOn(3)))
        val cut = turnOn(2)
        assertEquals(gap, cut.first())
        assertEquals(listOf(5L), startsOf(cut))
    }

    @Test
    fun `nothing is missing any more once that is over, or somewhere else`() {
        openPictures(2)
        fun fill() = (1L..9L).forEach { read(1, it, ByteArray(2 shl 20)) }
        fill()
        assertEquals(gap, turnOn(1).first())

        sut.forgetBefore(9 * SECOND)
        assertEquals(listOf<Any>(), turnOn(1).filter { it == gap })

        sut.turnOff(1)
        heard.seek(0, 0)
        fill()
        heard.seek(1000, 2 * SECOND)
        read(1, 2, newPicture())
        assertEquals(listOf(2L), startsOf(turnOn(1)))
        assertEquals(listOf<Any>(), told.flatMap { it.second }.filter { it == gap })
    }

    @Test
    fun `keeps no more of one that is on either, which has been handed out already`() {
        openPictures(1)
        sut.turnOn(0)
        for (second in 1L..20L) {
            read(0, second, ByteArray(2 shl 20))
        }
        assertEquals((1L..20L).toList(), startsOf(told.flatMap { it.second }))

        val again = turnOn(0)

        assertEquals(gap, again.first())
        assertEquals(true, startsOf(again).size <= 8)
        assertEquals(20L, startsOf(again).last())
    }

    @Test
    fun `leaves out those that are on last`() {
        openPictures(2)
        sut.turnOn(0)
        for (second in 1L..5L) {
            read(0, second, ByteArray(2 shl 20))
            read(1, second, ByteArray(2 shl 20))
        }

        assertEquals((1L..5L).toList(), startsOf(turnOn(0)))
        assertEquals(gap, turnOn(1).first())
    }

    @Test
    fun `says what is missing after what stands before the lines`() {
        open(newFormat(MimeTypes.TEXT_SSA, "Format: Start, End", "[Script Info]"))
        repeat(9) { read(0, it + 1L, "x".repeat(2 shl 20)) }

        assertEquals(listOf(mapOf("header" to "[Script Info]"), gap), turnOn(0).take(2))
    }

    @Test
    fun `reads when words end and what they say`() {
        for ((kind, bytes, end, text) in listOf(
            listOf(MimeTypes.APPLICATION_SUBRIP, "1\n00:00:00,000 --> 01:02:03,456\nOne\nTwo\n\u0000", 3723.456, "One\nTwo"),
            listOf(MimeTypes.TEXT_VTT, "WEBVTT\n\n00:00:00.000 --> 00:00:01.500\n<i>One</i>", 1.5, "<i>One</i>"),
            listOf(MimeTypes.TEXT_SSA, "Dialogue: 0:00:00:00,0:00:02:50,7,0,Default,,0,0,0,,One, two", 2.5, "7,0,Default,,0,0,0,,One, two"),
        )) {
            val cue = readCue(newFormat(kind as String), 10 * SECOND, (bytes as String).toByteArray())!!

            assertEquals(kind, text, cue.text)
            assertEquals(kind, 10 * SECOND + ((end as Double) * SECOND).toLong(), cue.endUs)
        }
    }

    @Test
    fun `does without words that make no sense`() {
        assertNull(readCue(newFormat(MimeTypes.APPLICATION_SUBRIP), 0, "Hello".toByteArray()))
        assertNull(readCue(newFormat(MimeTypes.APPLICATION_VOBSUB), 0, ByteArray(9)))
        assertNull(readCue(null, 0, ByteArray(9)))
    }

    @Test
    fun `reads the words of MP4, bold and leaning`() {
        fun read(vararg bytes: Int) =
            readCue(newFormat(MimeTypes.APPLICATION_TX3G), 0, ByteArray(bytes.size) { bytes[it].toByte() })!!
        val hello = intArrayOf(0, 5, 'H'.code, 'e'.code, 'l'.code, 'l'.code, 'o'.code)
        fun style(vararg entries: List<Int>) = intArrayOf(0, 0, 0, 10 + entries.size * 12, 0x73, 0x74, 0x79, 0x6C, 0, entries.size) +
            entries.flatMap { (from, to, face) -> listOf(0, from, 0, to, 0, 1, face, 18, 255, 255, 255, 255) }

        assertEquals("Hello", read(*hello).text)
        assertNull(read(*hello).endUs)
        assertEquals("<b>H</b>el<i>lo</i>", read(*hello, *style(listOf(0, 1, 1), listOf(3, 9, 2))).text)
        assertEquals("<b><i>Hello</i></b>", read(*hello, *style(listOf(0, 5, 3))).text)
        assertEquals("Hello", read(*hello, 0, 0, 0, 99, 0x73, 0x74, 0x79, 0x6C, 0, 3).text)
        assertEquals("", read(0, 0).text)
        assertEquals("", read(0, 9, 1).text)
        assertEquals("", read().text)
    }
}
