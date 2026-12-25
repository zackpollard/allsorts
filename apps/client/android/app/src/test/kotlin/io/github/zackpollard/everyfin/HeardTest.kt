package io.github.zackpollard.everyfin

import java.io.File
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class HeardTest {
    @get:Rule
    val folder = TemporaryFolder()

    @Test
    fun `is there after a restart, with its picture`() {
        HeardFile(folder.root).keep(Heard("Sång", "Ada", byteArrayOf(1, 2, 3)))

        val heard = HeardFile(folder.root).read()!!
        assertEquals("Sång" to "Ada", heard.name to heard.detail)
        assertArrayEquals(byteArrayOf(1, 2, 3), heard.picture)
    }

    @Test
    fun `may be without a picture and without anybody's name`() {
        HeardFile(folder.root).keep(Heard("Song", null, null))

        val heard = HeardFile(folder.root).read()!!
        assertEquals(listOf("Song", null, null), listOf(heard.name, heard.detail, heard.picture))
    }

    @Test
    fun `leaves nothing behind once it is nobody's business any more`() {
        val file = HeardFile(folder.root)
        file.keep(Heard("Song", "Ada", byteArrayOf(1)))

        file.keep(null)

        assertFalse(file.isThere)
        assertNull(file.read())
        assertEquals(emptyList<File>(), folder.root.listFiles()!!.toList())
    }

    @Test
    fun `is nothing when the file makes no sense`() {
        File(folder.root, "heard").writeBytes(byteArrayOf(9))

        assertNull(HeardFile(folder.root).read())
    }
}
