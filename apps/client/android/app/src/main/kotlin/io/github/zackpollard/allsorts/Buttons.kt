package io.github.zackpollard.allsorts

import android.os.Bundle
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
import androidx.media3.session.SessionCommand

/** What our own buttons are called, here and in Dart. */
private const val FAVORITE = "favorite"
private const val SHUFFLE = "shuffle"
private const val REPEAT = "repeat"
private const val EARLIER = "earlier"
private const val LATER = "later"
private const val FASTER = "faster"

val OUR_BUTTONS = listOf(FAVORITE, SHUFFLE, REPEAT, EARLIER, LATER, FASTER)

/**
 * What there is beside what every player has, the most useful first: a phone has room for two of them, and a car for more. In a book
 * people go back for what they missed, and the next part of it may be an hour away.
 */
@OptIn(UnstableApi::class)
fun findButtons(playing: Playing) = playing.spoken?.let {
    listOf(
        newButton(EARLIER, it.back, CommandButton.ICON_SKIP_BACK_30, CommandButton.SLOT_BACK),
        newButton(LATER, it.forward, CommandButton.ICON_SKIP_FORWARD_30, CommandButton.SLOT_FORWARD),
        newButton(FASTER, it.speed, findSpeedSign(playing.speed)),
    )
} ?: listOfNotNull(
    playing.shuffle?.let { newButton(SHUFFLE, it.label, if (it.isOn) CommandButton.ICON_SHUFFLE_ON else CommandButton.ICON_SHUFFLE_OFF) },
    playing.favorite?.let { newButton(FAVORITE, it.label, if (it.isOn) CommandButton.ICON_HEART_FILLED else CommandButton.ICON_HEART_UNFILLED) },
    playing.repeat?.let { newButton(REPEAT, it.label, findRepeatSign(it.mode)) },
)

@OptIn(UnstableApi::class)
private fun newButton(name: String, label: String, sign: Int, slot: Int = CommandButton.SLOT_OVERFLOW) = CommandButton.Builder(sign)
    .setSessionCommand(SessionCommand(name, Bundle.EMPTY))
    .setDisplayName(label)
    .setSlots(slot)
    .build()

/** The signs have one digit behind the dot. */
@OptIn(UnstableApi::class)
fun findSpeedSign(speed: Float) = when (speed) {
    0.5f -> CommandButton.ICON_PLAYBACK_SPEED_0_5
    0.75f -> CommandButton.ICON_PLAYBACK_SPEED_0_8
    1f -> CommandButton.ICON_PLAYBACK_SPEED_1_0
    1.25f -> CommandButton.ICON_PLAYBACK_SPEED_1_2
    1.5f -> CommandButton.ICON_PLAYBACK_SPEED_1_5
    1.75f -> CommandButton.ICON_PLAYBACK_SPEED_1_8
    2f -> CommandButton.ICON_PLAYBACK_SPEED_2_0
    else -> CommandButton.ICON_PLAYBACK_SPEED
}

@OptIn(UnstableApi::class)
fun findRepeatSign(mode: String) = when (mode) {
    "RepeatAll" -> CommandButton.ICON_REPEAT_ALL
    "RepeatOne" -> CommandButton.ICON_REPEAT_ONE
    else -> CommandButton.ICON_REPEAT_OFF
}
