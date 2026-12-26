package org.everyfin

import android.content.SharedPreferences
import androidx.annotation.OptIn
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import java.lang.reflect.Proxy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(UnstableApi::class)
class DecoderChoiceTest {
    /** A chip with one decoder for everything, which has a name of its own for Dolby Vision. */
    private val dolbyVision = newDecoder("OMX.RTK.video.decoder", MimeTypes.VIDEO_DOLBY_VISION, "video/dv_hevc")
    private val hevc = newDecoder()
    private val program = newDecoder("c2.android.hevc.decoder", isChip = false)
    private val all = MediaCodecSelector { type, _, _ -> listOf(dolbyVision, hevc, program).filter { it.mimeType == type } }
    private val kept = newPreferences()
    private val blind = BlindDecoders(kept)
    private val sut = DecoderChoice(blind, all)

    private fun DecoderChoice.decodersOf(type: String) = getDecoderInfos(type, false, false)

    @Test
    fun `a decoder that failed is left out for this video, and only for what it failed at`() {
        assertTrue(sut.exclude(dolbyVision))
        assertFalse(sut.exclude(dolbyVision))

        assertEquals(emptyList<MediaCodecInfo>(), sut.decodersOf(MimeTypes.VIDEO_DOLBY_VISION))
        assertEquals(listOf(hevc, program), sut.decodersOf(MimeTypes.VIDEO_H265))
        assertEquals(listOf(dolbyVision), DecoderChoice(blind, all).decodersOf(MimeTypes.VIDEO_DOLBY_VISION))
    }

    @Test
    fun `a blind decoder for Dolby Vision is left out from then on, whatever it calls that`() {
        var found = 0
        blind.onFound = { found++ }

        blind.add(dolbyVision)

        val next = DecoderChoice(BlindDecoders(kept), all)
        assertEquals(emptyList<MediaCodecInfo>(), next.decodersOf(MimeTypes.VIDEO_DOLBY_VISION))
        assertEquals("it still decodes the rest", listOf(hevc, program), next.decodersOf(MimeTypes.VIDEO_H265))
        assertEquals(1, found)
    }

    @Test
    fun `any other video can be at fault itself`() {
        blind.add(hevc)

        assertEquals(listOf(hevc, program), sut.decodersOf(MimeTypes.VIDEO_H265))
    }
}

@OptIn(UnstableApi::class)
fun newDecoder(
    name: String = "OMX.RTK.video.decoder",
    type: String = MimeTypes.VIDEO_H265,
    alias: String = type,
    isChip: Boolean = true,
): MediaCodecInfo = MediaCodecInfo.newInstance(name, type, alias, null, isChip, !isChip, isChip, false, false)

fun asked(decoder: MediaCodecInfo = newDecoder(), claims: Boolean = true) = Asked(decoder) { claims }

/** Settings that are kept for as long as the test runs, as far as names are kept in them. */
private fun newPreferences(): SharedPreferences {
    val kept = mutableMapOf<String?, Any?>()
    fun <T> newProxy(type: Class<T>, answer: (proxy: Any, name: String, given: List<Any?>) -> Any?): T =
        type.cast(Proxy.newProxyInstance(type.classLoader, arrayOf(type)) { proxy, method, given ->
            answer(proxy, method.name, given.orEmpty().toList())
        })!!
    val editor = newProxy(SharedPreferences.Editor::class.java) { proxy, name, given ->
        when (name) {
            "clear" -> kept.clear()
            "putStringSet" -> kept[given[0] as String?] = given[1]
        }
        if (name == "apply") null else proxy
    }
    return newProxy(SharedPreferences::class.java) { _, name, given ->
        if (name == "edit") editor else kept[given[0] as String?] ?: given[1]
    }
}
