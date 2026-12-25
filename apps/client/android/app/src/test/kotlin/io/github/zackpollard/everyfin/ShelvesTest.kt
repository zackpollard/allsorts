package io.github.zackpollard.everyfin

import androidx.media3.session.MediaConstants
import org.junit.Assert.assertEquals
import org.junit.Test

class ShelvesTest {
    @Test
    fun `gives a list as one, or in the parts that somebody asks for`() {
        val all = (1..5).toList()

        assertEquals(all, takePage(all, page = 0, pageSize = Int.MAX_VALUE))
        assertEquals(listOf(listOf(1, 2), listOf(3, 4), listOf(5), emptyList()), (0..3).map { takePage(all, it, pageSize = 2) })
    }

    @Test
    fun `shows by the picture what is known by it, and a sign of our own smaller`() {
        for ((looks, style) in listOf(
            Triple(true, false, true) to MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_GRID_ITEM,
            Triple(false, true, true) to MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_CATEGORY_LIST_ITEM,
            Triple(false, true, false) to MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM,
            Triple(false, false, true) to MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM,
        )) {
            val (isTile, isSign, opens) = looks
            assertEquals(looks.toString(), style, chooseStyle(isTile, isSign, opens))
        }
    }

    @Test
    fun `tells a book that is not begun from one that is and one that is over`() {
        val names = listOf(0.0, 0.01, 0.99, 1.0).map(::nameProgress)

        assertEquals(
            listOf(
                MediaConstants.EXTRAS_VALUE_COMPLETION_STATUS_NOT_PLAYED,
                MediaConstants.EXTRAS_VALUE_COMPLETION_STATUS_PARTIALLY_PLAYED,
                MediaConstants.EXTRAS_VALUE_COMPLETION_STATUS_PARTIALLY_PLAYED,
                MediaConstants.EXTRAS_VALUE_COMPLETION_STATUS_FULLY_PLAYED,
            ),
            names,
        )
    }
}
