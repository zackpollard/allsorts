package io.github.zackpollard.allsorts

import androidx.media3.common.PlaybackException
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlayerRulesTest {
    private val none = Part(isThere = false, isPlaying = false)
    private val plays = Part(isThere = true, isPlaying = true)
    private val silent = Part(isThere = true, isPlaying = false)

    @Test
    fun `a film without its sound or its picture is not playing`() {
        assertNull(findLoss(plays, plays, isPictureExpected = true))
        assertEquals("The sound cannot be decoded", findLoss(plays, silent, isPictureExpected = true))
        assertEquals("The picture cannot be decoded", findLoss(silent, plays, isPictureExpected = true))
        assertEquals("There is no picture", findLoss(none, plays, isPictureExpected = true))
    }

    @Test
    fun `what was never there is not missing`() {
        assertNull("a song", findLoss(none, plays, isPictureExpected = false))
        assertNull("a silent film", findLoss(plays, none, isPictureExpected = true))
    }

    @Test
    fun `only what is wrong with the file is a refusal`() {
        fun isRefusal(errorCode: Int, cause: Exception? = null) = isRefusal(errorCode, listOfNotNull(cause))

        assertTrue(isRefusal(PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED, IOException("No use for it")))
        assertTrue("no decoder", isRefusal(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED))
        assertTrue(isRefusal(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED, IllegalArgumentException("No such size")))
        assertFalse("busy", isRefusal(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED, IOException("None to be had")))
        assertFalse(isRefusal(PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS))
        assertFalse(isRefusal(PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED))
        assertFalse(isRefusal(PlaybackException.ERROR_CODE_DECODING_RESOURCES_RECLAIMED))
    }

    @Test
    fun `the buffer is a part of the device, and of what Android allows`() {
        fun megabytes(device: Long, app: Long) = chooseBufferBytes(device shl 20, app shl 20) shr 20

        assertEquals("a stick with 1 GB", 42, megabytes(device = 1_024, app = 128))
        assertEquals("a TV with 2.5 GB", 96, megabytes(device = 2_560, app = 192))
        assertEquals("a box with 3 GB", 100, megabytes(device = 3_072, app = 256))
        assertEquals("the least", 16, megabytes(device = 512, app = 16))
    }
}
