package io.github.zackpollard.allsorts

import androidx.media3.common.Player

/** A button that is on or off, and what it is called. */
data class Switch(val isOn: Boolean, val label: String)

/** How much is repeated, by a name of `RepeatMode`, and what the button for that is called. */
data class Repeat(val mode: String, val label: String)

/** What the buttons of an audiobook are called. */
data class Spoken(val back: String, val forward: String, val speed: String)

/** One title of the queue, with what Dart calls its picture. */
class Queued(val id: String, val name: String, val detail: String?, val lengthMs: Long?, val picture: String?)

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
    val awaitsSound: Boolean,
    /** Null for what has no heart to press. */
    val favorite: Switch?,
    /** Null where there is nothing to mix. */
    val shuffle: Switch?,
    /** Null where nobody repeats anything. */
    val repeat: Repeat?,
    /** Null for anything but an audiobook. */
    val spoken: Spoken?,
    /** All that plays one after the other. It is the same list for as long as nothing in it changes. */
    val queue: List<Queued>,
) {
    enum class Status { PLAYING, WAITING, PAUSED }

    /** Whether there is a sound that has to go on while nobody looks, or one that comes by itself. */
    val goesOn get() = !title.isVideo && (status != Status.PAUSED || awaitsServer || awaitsSound)

    /** Where [title] is in the [queue], or -1 where nobody said so. */
    val place = queue.indexOfFirst { it.id == title.id }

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
            if (place >= 0) {
                add(Player.COMMAND_SEEK_TO_MEDIA_ITEM)
            }
            if (hasSpeeds) {
                add(Player.COMMAND_SET_SPEED_AND_PITCH)
            }
        }

    companion object {
        /** The title and the queue only come along when they are others than [before], because there is much in them. */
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
                awaitsSound = said["awaitsSound"] == true,
                favorite = readSwitch(said["favorite"]),
                shuffle = readSwitch(said["shuffle"]),
                repeat = (said["repeat"] as Map<*, *>?)?.let { Repeat(it["mode"] as String, it["label"] as String) },
                spoken = (said["spoken"] as Map<*, *>?)?.let {
                    Spoken(it["back"] as String, it["forward"] as String, it["speed"] as String)
                },
                queue = (said["queue"] as List<*>?)?.map { readQueued(it as Map<*, *>) } ?: before?.queue.orEmpty(),
            )
        }

        private fun readQueued(said: Map<*, *>) = Queued(
            id = said["id"] as String,
            name = said["name"] as String,
            detail = said["detail"] as String?,
            lengthMs = (said["length"] as Number?)?.toLong(),
            picture = said["picture"] as String?,
        )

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
