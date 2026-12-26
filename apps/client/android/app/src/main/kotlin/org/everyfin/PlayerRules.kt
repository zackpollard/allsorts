package org.everyfin

import android.media.MediaCodec
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import java.io.IOException

/** How much of the device, and of what Android allows one app, may be taken by video that waits to be decoded. */
private const val DEVICE_SHARE = 24
private const val APP_SHARE = 2
private val BUFFER_BYTES = (16L shl 20)..(100L shl 20)

/** The places in the reasons of Media3 at which it says that it has no use for the file, however often it is tried. */
private val REFUSALS = setOf(
    PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
    PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED,
    PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
    PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
    PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
)

/** What says that something is wrong with a decoder, and not with a line or a file. */
private val DECODER_FAILURES = setOf(
    PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
    PlaybackException.ERROR_CODE_DECODING_FAILED,
    PlaybackException.ERROR_CODE_DECODING_RESOURCES_RECLAIMED,
)

/** Chips that speak OpenMAX with Android have a number of their own for this, `OMX_ErrorInsufficientResources`. */
private const val OMX_INSUFFICIENT_RESOURCES = 0x80001000.toInt()

private val TAKEN = setOf(
    MediaCodec.CodecException.ERROR_INSUFFICIENT_RESOURCE,
    MediaCodec.CodecException.ERROR_RECLAIMED,
    OMX_INSUFFICIENT_RESOURCES,
)

/** By itself Media3 takes 140 MB. A TV with 1 GB closes apps that have more than twice that in all. */
fun chooseBufferBytes(device: Long, app: Long) =
    minOf(device / DEVICE_SHARE, app / APP_SHARE).coerceIn(BUFFER_BYTES).toInt()

/** The picture or the sound of a file: whether the server has found it, whether Media3 has, and whether it plays. */
data class Part(val isExpected: Boolean, val isThere: Boolean, val isPlaying: Boolean)

/** A picture that nobody sees. It is missed neither where it is left out nor where there is none. */
val UNSEEN = Part(isExpected = false, isThere = false, isPlaying = false)

/**
 * Media3 plays what it can and says nothing of the rest, such as a film without its sound. In some kinds of file it does not
 * even find sound that it would know in others. This says what is missing. With the [chip in doubt][isChipInDoubt] it has been left
 * out because it failed right after another video.
 */
fun findLoss(picture: Part, sound: Part, isKnownToReceiver: Boolean, isChipInDoubt: Boolean) = when {
    picture.isThere && !picture.isPlaying -> Loss("The picture cannot be decoded", isAboutFile = !isChipInDoubt)
    picture.isExpected && !picture.isThere -> Loss("There is no picture")
    sound.isThere && !sound.isPlaying -> Loss("The sound cannot be decoded", mayComeBack = isKnownToReceiver)
    sound.isExpected && !sound.isThere -> Loss("There is no sound")
    else -> null
}

/**
 * Whether it changes nothing to try the file again, going by where Media3 gave up and what it says was the matter. A chip that
 * another video had until just then can say anything, and nothing of it is about this one.
 */
fun isRefusal(errorCode: Int, causes: List<Throwable>, isRightAfter: Boolean) = errorCode in REFUSALS &&
    !isDecoderTaken(errorCode, causes) &&
    !(isRightAfter && errorCode == PlaybackException.ERROR_CODE_DECODER_INIT_FAILED)

/** Whether a decoder gave up on a video that it had taken, and not because something else needed it more. */
fun isDecoderLost(errorCode: Int, causes: List<Throwable>) =
    errorCode == PlaybackException.ERROR_CODE_DECODING_FAILED && !isDecoderTaken(errorCode, causes)

/** Whether it was what makes the pictures that failed, and neither what makes the sound nor the line. */
@OptIn(UnstableApi::class)
fun isPictureLost(errorCode: Int, format: Format?) = errorCode in DECODER_FAILURES && MimeTypes.isVideo(format?.sampleMimeType)

/** Another app may have it, or the last film may not have let go of it yet. Android says so in any of these ways. */
fun isTaken(fault: Throwable) =
    fault is IOException || (fault is MediaCodec.CodecException && (fault.isTransient || fault.errorCode in TAKEN))

fun isDecoderTaken(errorCode: Int, causes: List<Throwable>) = errorCode in DECODER_FAILURES && causes.any(::isTaken)

val PlaybackException.causes get() = generateSequence<Throwable>(this) { it.cause }.toList()

fun describe(error: PlaybackException) = error.causes
    .mapNotNull { it.message }
    .fold(error.errorCodeName) { all, message -> "$all: $message" }
