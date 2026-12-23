package io.github.zackpollard.allsorts

import androidx.media3.common.PlaybackException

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

/** By itself Media3 takes 140 MB. A TV with 1 GB closes apps that have more than twice that in all. */
fun chooseBufferBytes(device: Long, app: Long) =
    minOf(device / DEVICE_SHARE, app / APP_SHARE).coerceIn(BUFFER_BYTES).toInt()

/** Whether there is a picture or sound in the file, and whether it plays. */
data class Part(val isThere: Boolean, val isPlaying: Boolean)

/** Media3 plays what it can and says nothing of the rest, such as a film without its sound. This says what is missing. */
fun findLoss(picture: Part, sound: Part, isPictureExpected: Boolean) = when {
    picture.isThere && !picture.isPlaying -> "The picture cannot be decoded"
    sound.isThere && !sound.isPlaying -> "The sound cannot be decoded"
    isPictureExpected && !picture.isThere -> "There is no picture"
    else -> null
}

fun isRefusal(errorCode: Int) = errorCode in REFUSALS

fun describe(error: PlaybackException) = generateSequence<Throwable>(error) { it.cause }
    .mapNotNull { it.message }
    .fold(error.errorCodeName) { all, message -> "$all: $message" }
