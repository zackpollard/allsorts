package io.github.zackpollard.everyfin

import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

@OptIn(UnstableApi::class)
class SoundOutputTest {
    private fun newSound(type: String, channels: Int = 8) =
        Format.Builder().setSampleMimeType(type).setChannelCount(channels).setSampleRate(48_000).build()

    @Test
    fun `a stick that is silent with DTS-HD passes on the plain DTS inside`() {
        val passedOn = findPassedOn(newSound(MimeTypes.AUDIO_DTS_HD), "AFTKRT")

        assertEquals(MimeTypes.AUDIO_DTS, passedOn.sampleMimeType)
        assertEquals("plain DTS has no more", 6, passedOn.channelCount)
        assertEquals(48_000, passedOn.sampleRate)
        assertEquals("a film in stereo", 2, findPassedOn(newSound(MimeTypes.AUDIO_DTS_HD, 2), "AFTKRT").channelCount)
    }

    @Test
    fun `everything else goes as it is, there and on any other device`() {
        val others = listOf(MimeTypes.AUDIO_DTS, MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_TRUEHD, MimeTypes.AUDIO_RAW)

        others.map(::newSound).forEach { assertSame(it, findPassedOn(it, "AFTKRT")) }
        newSound(MimeTypes.AUDIO_DTS_HD).let { assertSame(it, findPassedOn(it, "SHIELD Android TV")) }
    }
}
