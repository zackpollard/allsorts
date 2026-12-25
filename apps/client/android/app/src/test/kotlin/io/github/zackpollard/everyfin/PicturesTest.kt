package io.github.zackpollard.everyfin

import org.junit.Assert.assertEquals
import org.junit.Test

class PicturesTest {
    @Test
    fun `knows a picture by its name`() {
        for (name in listOf("3f2a.Primary.77aa", "3f2a-77.Chapter.77aa.12")) {
            assertEquals(name, true, isPicture(listOf(name)))
        }
    }

    @Test
    fun `takes nothing for a picture that could lead elsewhere`() {
        val paths = listOf(
            emptyList(),
            listOf(""),
            listOf(".."),
            listOf("3f2a"),
            listOf("../../no_backup/heard"),
            listOf("..", "heard"),
            listOf("3f2a.Primary.77aa", "more"),
            listOf("example.com/3f2a.Primary.77aa"),
            listOf("3f2a.Primary.77aa?tag=1"),
        )

        assertEquals(paths.map { false }, paths.map(::isPicture))
    }
}
