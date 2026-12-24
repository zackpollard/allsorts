package io.github.zackpollard.allsorts

import android.media.AudioDeviceInfo
import android.media.AudioFormat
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
    fun `is there with every HDMI cable, and with an optical one that names DTS`() {
        val none = intArrayOf()
        val dolby = intArrayOf(AudioFormat.ENCODING_PCM_16BIT, AudioFormat.ENCODING_AC3)

        for (hdmi in listOf(AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC, AudioDeviceInfo.TYPE_HDMI_EARC)) {
            assertTrue("$hdmi", isCable(hdmi, none) && isCable(hdmi, dolby))
        }
        assertTrue(isCable(AudioDeviceInfo.TYPE_LINE_DIGITAL, dolby + AudioFormat.ENCODING_DTS))
        assertFalse("nothing may be plugged in", isCable(AudioDeviceInfo.TYPE_LINE_DIGITAL, dolby))
        assertFalse("it says nothing", isCable(AudioDeviceInfo.TYPE_LINE_DIGITAL, none))
        assertFalse(isCable(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, dolby + AudioFormat.ENCODING_DTS))
    }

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
