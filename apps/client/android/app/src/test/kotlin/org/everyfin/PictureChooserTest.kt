package org.everyfin

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream

class PictureChooserTest {
    private val file = ByteArray(DEFAULT_BUFFER_SIZE * 2 + 5) { it.toByte() }

    @Test
    fun `reads a file as it is, up to the last byte that is allowed`() {
        assertArrayEquals(file, ByteArrayInputStream(file).readUpTo(file.size))
        assertArrayEquals(ByteArray(0), ByteArrayInputStream(ByteArray(0)).readUpTo(1))
    }

    @Test
    fun `gives up on one that is larger`() {
        assertNull(ByteArrayInputStream(file).readUpTo(file.size - 1))
    }

    @Test
    fun `the refusal of a way that is not there is no answer`() {
        val ways = Ways(first = 2)

        assertTrue(ways.open(listOf("new", "old")) { way, _ -> way == "old" })
        assertFalse(ways.isAnswer(2))
        assertTrue(ways.isAnswer(3))
    }

    @Test
    fun `nothing is an answer where no way opens`() {
        val ways = Ways(first = 2)

        assertFalse(ways.open(listOf("new", "old")) { _, _ -> false })
        assertFalse(ways.isAnswer(2))
        assertFalse(ways.isAnswer(3))
    }
}
