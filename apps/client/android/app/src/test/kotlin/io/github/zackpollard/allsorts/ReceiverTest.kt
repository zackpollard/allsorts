package io.github.zackpollard.allsorts

import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(UnstableApi::class)
class ReceiverTest {
    private var taken = setOf(MimeTypes.AUDIO_AC3, MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_DTS)
    private val sut = Receiver { { it.sampleMimeType in taken && it.channelCount <= 6 } }

    private fun newSound(type: String) = Format.Builder().setSampleMimeType(type).build()

    @Test
    fun `says what it takes, and of how many channels`() {
        assertEquals(
            mapOf(MimeTypes.AUDIO_AC3 to 6, MimeTypes.AUDIO_E_AC3 to 6, MimeTypes.AUDIO_DTS to 6),
            sut.findTaken(),
        )
    }

    @Test
    fun `is known for what it once took, by whatever name`() {
        assertFalse(sut.knows(newSound(MimeTypes.AUDIO_DTS)))
        sut.findTaken()
        taken = setOf()
        sut.findTaken()

        for (type in listOf(MimeTypes.AUDIO_DTS, MimeTypes.AUDIO_DTS_HD, MimeTypes.AUDIO_E_AC3_JOC)) {
            assertTrue(type, sut.knows(newSound(type)))
        }
        assertFalse(sut.knows(newSound(MimeTypes.AUDIO_TRUEHD)))
    }
}
