package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Test

class QualityChoiceTest {
    /** Media3 has the best at the front, wherever it stands on the list. */
    private val bitrates = listOf(8_000_000, 3_000_000, 1_500_000)

    @Test
    fun `it begins with the first on the list, and goes on with what was asked for`() {
        assertEquals(1, findAskedFor(bitrates, asked = null, first = 1))
        assertEquals(0, findAskedFor(bitrates, asked = 8_000_000, first = 1))
        assertEquals(2, findAskedFor(bitrates, asked = 1_500_000, first = 1))
    }

    @Test
    fun `what is not there leaves it at the first`() {
        assertEquals(1, findAskedFor(bitrates, asked = 6_000_000, first = 1))
        assertEquals(0, findAskedFor(bitrates, asked = null, first = -1))
    }

    @Test
    fun `it leaves a piece on its way for a smaller one, and never for a larger one`() {
        val whenAskedFor = listOf(null, 8_000_000, 3_000_000, 1_500_000)
            .map { isWorthLeaving(3_000_000, asked = it, aheadUs = 10_000_000) }

        assertEquals(listOf(false, false, false, true), whenAskedFor)
    }

    @Test
    fun `it stays with a piece that the decoders may have begun with`() {
        val whenAhead = listOf(2_000_000L, 1_999_999L, 0L, -1_000_000L)
            .map { isWorthLeaving(3_000_000, asked = 1_500_000, aheadUs = it) }

        assertEquals(listOf(true, false, false, false), whenAhead)
    }
}
