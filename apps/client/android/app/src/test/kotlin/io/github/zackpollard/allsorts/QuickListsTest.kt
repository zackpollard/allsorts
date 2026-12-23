package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Test

class QuickListsTest {
    private fun newList(longest: Int, pieces: Int) = buildString {
        append("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:$longest\n#EXT-X-MEDIA-SEQUENCE:0\n")
        repeat(pieces) { append("#EXTINF:3.000000, nodesc\nhls1/main/$it.ts\n") }
    }

    private fun secondsOf(list: String) = Regex("DURATION:(\\d+)").find(list)!!.groupValues[1].toInt()

    @Test
    fun `a short list is read every second, and is otherwise left alone`() {
        val list = newList(longest = 4, pieces = 3)

        assertEquals(list.replace("DURATION:4", "DURATION:1"), hurry(list))
    }

    @Test
    fun `a long list is read less often, but never less than it says`() {
        assertEquals(3, secondsOf(hurry(newList(longest = 6, pieces = 5_000))))
        assertEquals(6, secondsOf(hurry(newList(longest = 6, pieces = 50_000))))
    }

    @Test
    fun `a list of lists has no pieces to hurry`() {
        val list = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8\n"

        assertEquals(list, hurry(list))
    }
}
