package org.everyfin

import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlayerRulesTest {
    private val none = Part(isExpected = false, isThere = false, isPlaying = false)
    private val lost = none.copy(isExpected = true)
    private val plays = Part(isExpected = true, isThere = true, isPlaying = true)
    private val unknown = plays.copy(isPlaying = false)

    private fun lossOf(
        picture: Part,
        sound: Part,
        isKnownToReceiver: Boolean = false,
        isChipInDoubt: Boolean = false,
    ) = findLoss(picture, sound, isKnownToReceiver, isChipInDoubt)

    @Test
    fun `a film without its sound or its picture is not playing`() {
        assertNull(lossOf(plays, plays))
        assertEquals(Loss("The sound cannot be decoded"), lossOf(plays, unknown))
        assertEquals(Loss("The picture cannot be decoded"), lossOf(unknown, plays))
    }

    @Test
    fun `a picture that the chip failed at right after another video says nothing about the file`() {
        fun isAboutFile(picture: Part, sound: Part = plays) = lossOf(picture, sound, isChipInDoubt = true)?.isAboutFile

        assertEquals(false, isAboutFile(unknown))
        assertEquals("there is none to fail at", true, isAboutFile(lost))
        assertEquals("the sound has nothing to do with it", true, isAboutFile(plays, unknown))
        assertEquals(true, lossOf(unknown, plays)?.isAboutFile)
    }

    @Test
    fun `the sound of a film is not missing its picture`() {
        assertNull(lossOf(UNSEEN, plays))
        assertEquals(Loss("The sound cannot be decoded"), lossOf(UNSEEN, unknown))
    }

    @Test
    fun `what the server has found is missed when Media3 finds none`() {
        assertEquals(Loss("There is no picture"), lossOf(lost, plays))
        assertEquals(Loss("There is no sound"), lossOf(plays, lost))
        assertEquals("a song", Loss("There is no sound"), lossOf(none, lost))
    }

    @Test
    fun `only sound can come back, with the receiver`() {
        assertEquals(true, lossOf(plays, unknown, isKnownToReceiver = true)?.mayComeBack)
        assertEquals(false, lossOf(unknown, unknown, isKnownToReceiver = true)?.mayComeBack)
        assertEquals(false, lossOf(lost, unknown, isKnownToReceiver = true)?.mayComeBack)
        assertEquals(false, lossOf(plays, lost, isKnownToReceiver = true)?.mayComeBack)
    }

    @Test
    fun `what was never there is not missing`() {
        assertNull("a song", lossOf(none, plays))
        assertNull("a silent film", lossOf(plays, none))
    }

    @Test
    fun `only what is wrong with the file is a refusal`() {
        fun isRefusal(errorCode: Int, cause: Exception? = null, isRightAfter: Boolean = false) =
            isRefusal(errorCode, listOfNotNull(cause), isRightAfter)

        assertTrue(isRefusal(PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED, IOException("No use for it")))
        assertTrue("no decoder", isRefusal(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED))
        assertTrue(isRefusal(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED, IllegalArgumentException("No such size")))
        assertFalse("busy", isRefusal(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED, IOException("None to be had")))
        assertFalse(
            "it may be about the video before",
            isRefusal(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED, IllegalStateException("Broken"), isRightAfter = true),
        )
        assertTrue(isRefusal(PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED, isRightAfter = true))
        assertFalse(isRefusal(PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS))
        assertFalse(isRefusal(PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED))
        assertFalse(isRefusal(PlaybackException.ERROR_CODE_DECODING_RESOURCES_RECLAIMED))
    }

    @Test
    fun `a decoder is lost when it gives up, not when it is taken away or never begins`() {
        fun isDecoderLost(errorCode: Int, cause: Exception = IllegalStateException("Broken")) =
            isDecoderLost(errorCode, listOf(cause))

        assertTrue(isDecoderLost(PlaybackException.ERROR_CODE_DECODING_FAILED))
        assertFalse(isDecoderLost(PlaybackException.ERROR_CODE_DECODING_FAILED, IOException("None to be had")))
        assertFalse(isDecoderLost(PlaybackException.ERROR_CODE_DECODING_RESOURCES_RECLAIMED))
        assertFalse(isDecoderLost(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED))
        assertFalse(isDecoderLost(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED))
    }

    @Test
    fun `the picture is lost when its decoder fails, and not that of the sound, or the line`() {
        val picture = Format.Builder().setSampleMimeType(MimeTypes.VIDEO_H265).build()
        val sound = Format.Builder().setSampleMimeType(MimeTypes.AUDIO_AAC).build()

        assertTrue(isPictureLost(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED, picture))
        assertTrue(isPictureLost(PlaybackException.ERROR_CODE_DECODING_FAILED, picture))
        assertFalse(isPictureLost(PlaybackException.ERROR_CODE_DECODING_FAILED, sound))
        assertFalse(isPictureLost(PlaybackException.ERROR_CODE_DECODING_FAILED, null))
        assertFalse(isPictureLost(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED, picture))
    }

    @Test
    fun `only a decoder can be taken`() {
        val none = listOf(IOException("None to be had"))

        assertTrue(isDecoderTaken(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED, none))
        assertTrue(isDecoderTaken(PlaybackException.ERROR_CODE_DECODING_FAILED, none))
        assertFalse(isDecoderTaken(PlaybackException.ERROR_CODE_DECODING_FAILED, listOf(IllegalStateException("Broken"))))
        assertFalse("the line", isDecoderTaken(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED, none))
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
