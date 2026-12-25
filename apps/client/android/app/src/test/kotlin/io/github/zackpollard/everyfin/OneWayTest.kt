package io.github.zackpollard.everyfin

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(UnstableApi::class)
class OneWayTest {
    /** For an address, which only a device can make. */
    @Suppress("UNCHECKED_CAST")
    private fun <T> nothing() = null as T

    /** Whether it is loaded again from its beginning after the line broke, with so much there. */
    private fun isLoadedAgain(bytes: Long): Boolean {
        val loaded = LoadEventInfo(1, nothing(), nothing(), emptyMap(), 0, 0, bytes)
        val error = LoadErrorInfo(loaded, MediaLoadData(C.DATA_TYPE_MEDIA), IOException("The line broke"), 1)
        return OneWay().getRetryDelayMsFor(error) != C.TIME_UNSET
    }

    @Test
    fun `what goes in one direction only is not begun again once some of it is there`() {
        assertEquals(listOf(true, false), listOf(0L, 1L).map(::isLoadedAgain))
    }
}
