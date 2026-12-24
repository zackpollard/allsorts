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

    private fun lossOf(picture: Part, sound: Part, isPictureExpected: Boolean = true, isKnownToReceiver: Boolean = false) =
        findLoss(picture, sound, isPictureExpected, isKnownToReceiver)

    @Test
    fun `a film without its sound or its picture is not playing`() {
        assertNull(lossOf(plays, plays))
        assertEquals(Loss("The sound cannot be decoded"), lossOf(plays, silent))
        assertEquals(Loss("The picture cannot be decoded"), lossOf(silent, plays))
        assertEquals(Loss("There is no picture"), lossOf(none, plays))
    }

    @Test
    fun `only sound can come back, with the receiver`() {
        assertEquals(true, lossOf(plays, silent, isKnownToReceiver = true)?.mayComeBack)
        assertEquals(false, lossOf(silent, silent, isKnownToReceiver = true)?.mayComeBack)
        assertEquals(false, lossOf(none, silent, isKnownToReceiver = true)?.mayComeBack)
    }

    @Test
    fun `what was never there is not missing`() {
        assertNull("a song", lossOf(none, plays, isPictureExpected = false))
        assertNull("a silent film", lossOf(plays, none))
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
