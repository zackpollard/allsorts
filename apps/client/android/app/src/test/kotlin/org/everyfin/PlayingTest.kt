package org.everyfin

import androidx.media3.common.Player
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

class PlayingTest {
    private val title = mapOf("id" to "e1", "isVideo" to false, "name" to "Song", "detail" to "Ada", "album" to null, "length" to 180_000)

    private fun read(vararg said: Pair<String, Any?>, before: Playing? = null) =
        Playing.read(mapOf("title" to title, "status" to "playing", "position" to 90_000, "speed" to 1.0) + said, before)!!

    @Test
    fun `reads what Dart says`() {
        val playing = read("favorite" to mapOf("isOn" to true, "label" to "Remove"), "hasNext" to true)

        assertEquals(listOf("e1", "Song", "Ada", 180_000L), playing.title.run { listOf(id, name, detail, lengthMs) })
        assertEquals(Playing.Status.PLAYING to 90_000L, playing.status to playing.positionMs)
        assertEquals(Switch(isOn = true, label = "Remove"), playing.favorite)
        assertNull(playing.shuffle)
    }

    @Test
    fun `keeps the title until it is told of another one`() {
        val before = read()

        assertSame(before.title, Playing.read(mapOf("status" to "paused", "position" to 0, "speed" to 1.0), before)!!.title)
        assertNull(Playing.read(mapOf("status" to "paused", "position" to 0, "speed" to 1.0), null))
    }

    @Test
    fun `keeps the queue until it is told of another one, and knows its place in there`() {
        val queue = listOf("e0", "e1").map { mapOf("id" to it, "name" to "Song", "detail" to null, "length" to 60_000, "picture" to null) }
        val before = read("queue" to queue)

        val after = read("title" to title + ("id" to "e0"), before = before)

        assertEquals(listOf("e0", "e1"), after.queue.map { it.id })
        assertSame(before.queue, after.queue)
        assertEquals(1 to 0, before.place to after.place)
        assertEquals(true, Player.COMMAND_SEEK_TO_MEDIA_ITEM in after.commands)
        assertEquals(-1, read("title" to title + ("id" to "e7"), before = before).place)
    }

    @Test
    fun `knows how much is repeated, and the buttons of a book`() {
        assertEquals(Repeat("RepeatAll", "Repeat everything"), read("repeat" to mapOf("mode" to "RepeatAll", "label" to "Repeat everything")).repeat)
        val spoken = mapOf("back" to "Skip back", "forward" to "Skip forward", "speed" to "Speed 1.25×")

        assertEquals(Spoken("Skip back", "Skip forward", "Speed 1.25×"), read("spoken" to spoken).spoken)
        assertNull(read().spoken)
    }

    @Test
    fun `goes on out of sight while it is music that plays, loads, or waits for the server or the end of a call`() {
        for ((said, goesOn) in listOf(
            arrayOf("status" to "playing") to true,
            arrayOf("status" to "waiting") to true,
            arrayOf("status" to "paused") to false,
            arrayOf("status" to "paused", "awaitsServer" to true) to true,
            arrayOf("status" to "paused", "awaitsSound" to true) to true,
            arrayOf<Pair<String, Any?>>("title" to title + ("isVideo" to true)) to false,
        )) {
            assertEquals(said.contentToString(), goesOn, read(*said).goesOn)
        }
    }

    @Test
    fun `goes on out of sight for a film on another device, and needs no page for it`() {
        val film = "title" to title + ("isVideo" to true)
        val there = "isElsewhere" to true

        assertEquals(true to true, read(film, there).run { goesOn to !needsPage })
        assertEquals(false to true, read(film, there, "status" to "paused").run { goesOn to !needsPage })
        assertEquals(false, !read(film).needsPage)
    }

    @Test
    fun `leaves the keys for loudness to a device that can be told`() {
        val keys = setOf(
            Player.COMMAND_GET_DEVICE_VOLUME,
            Player.COMMAND_SET_DEVICE_VOLUME_WITH_FLAGS,
            Player.COMMAND_ADJUST_DEVICE_VOLUME_WITH_FLAGS,
        )
        val loud = read("isElsewhere" to true, "loudness" to mapOf("level" to 40, "isMuted" to true))

        assertEquals(Loudness(level = 40, isMuted = true), loud.loudness)
        assertEquals(keys, loud.commands)
        assertEquals(emptySet<Int>(), read("isElsewhere" to true).commands)
    }

    @Test
    fun `offers what Dart does, and nothing else`() {
        assertEquals(emptySet<Int>(), read().commands)
        for ((what, command) in listOf(
            "hasNext" to Player.COMMAND_SEEK_TO_NEXT,
            "hasPrevious" to Player.COMMAND_SEEK_TO_PREVIOUS,
            "canSeek" to Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
            "hasSpeeds" to Player.COMMAND_SET_SPEED_AND_PITCH,
        )) {
            assertEquals(what, true, command in read(what to true).commands)
        }
    }

    @Test
    fun `calls each way to another place as Dart does`() {
        val names = listOf(
            Player.COMMAND_SEEK_TO_NEXT,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_PREVIOUS,
            Player.COMMAND_SEEK_FORWARD,
            Player.COMMAND_SEEK_BACK,
            Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
        ).map(::nameSeek)

        assertEquals(listOf("next", "next", "previous", "forward", "back", null), names)
    }
}
