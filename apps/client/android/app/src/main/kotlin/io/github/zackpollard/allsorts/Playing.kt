package io.github.zackpollard.allsorts

import androidx.media3.common.Player

/** A button that is on or off, and what it is called. */
data class Switch(val isOn: Boolean, val label: String)

/** What is on. It is the same object for as long as nothing in it changes. */
class Title(
    val id: String,
    val isVideo: Boolean,
    val name: String,
    val detail: String?,
    val album: String?,
    val lengthMs: Long?,
    /** As the server sent it. */
    val picture: ByteArray?,
)

/** What Dart says about what plays. The words are those of `android_controls.dart`. */
data class Playing(
    val title: Title,
    val status: Status,
    val positionMs: Long,
    val speed: Float,
    val hasSpeeds: Boolean,
    val hasNext: Boolean,
    val hasPrevious: Boolean,
    val canSeek: Boolean,
    val awaitsServer: Boolean,
    /** Null for what has no heart to press. */
    val favorite: Switch?,
    /** Null where there is nothing to mix. */
    val shuffle: Switch?,
) {
    enum class Status { PLAYING, WAITING, PAUSED }

    /** Whether there is a sound that has to go on while nobody looks, or one that comes by itself. */
    val goesOn get() = !title.isVideo && (status != Status.PAUSED || awaitsServer)

    /** What of [Player] can be asked for. */
    val commands: Set<Int>
        get() = buildSet {
            if (canSeek) {
                add(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM)
                add(Player.COMMAND_SEEK_TO_DEFAULT_POSITION)
                add(Player.COMMAND_SEEK_BACK)
                add(Player.COMMAND_SEEK_FORWARD)
            }
            if (hasNext) {
                add(Player.COMMAND_SEEK_TO_NEXT)
                add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
            }
            if (hasPrevious) {
                add(Player.COMMAND_SEEK_TO_PREVIOUS)
                add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
            }
            if (hasSpeeds) {
                add(Player.COMMAND_SET_SPEED_AND_PITCH)
            }
        }

    companion object {
        /** The title only comes along when it is another one than [before], because it brings a picture. */
        fun read(said: Map<String, Any?>, before: Playing?): Playing? {
            val title = (said["title"] as Map<*, *>?)?.let(::readTitle) ?: before?.title ?: return null
            return Playing(
                title = title,
                status = Status.valueOf((said["status"] as String).uppercase()),
                positionMs = (said["position"] as Number).toLong(),
                speed = (said["speed"] as Number).toFloat(),
                hasSpeeds = said["hasSpeeds"] == true,
                hasNext = said["hasNext"] == true,
                hasPrevious = said["hasPrevious"] == true,
                canSeek = said["canSeek"] == true,
                awaitsServer = said["awaitsServer"] == true,
                favorite = readSwitch(said["favorite"]),
                shuffle = readSwitch(said["shuffle"]),
            )
        }

        private fun readTitle(said: Map<*, *>) = Title(
            id = said["id"] as String,
            isVideo = said["isVideo"] == true,
            name = said["name"] as String,
            detail = said["detail"] as String?,
            album = said["album"] as String?,
            lengthMs = (said["length"] as Number?)?.toLong(),
            picture = said["picture"] as ByteArray?,
        )

        private fun readSwitch(said: Any?) =
            (said as Map<*, *>?)?.let { Switch(isOn = it["isOn"] == true, label = it["label"] as String) }
    }
}

/** What Dart calls a way to another place, or null for one that goes to the place itself. */
fun nameSeek(command: Int) = when (command) {
    Player.COMMAND_SEEK_TO_NEXT, Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> "next"
    Player.COMMAND_SEEK_TO_PREVIOUS, Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> "previous"
    Player.COMMAND_SEEK_FORWARD -> "forward"
    Player.COMMAND_SEEK_BACK -> "back"
    else -> null
}
