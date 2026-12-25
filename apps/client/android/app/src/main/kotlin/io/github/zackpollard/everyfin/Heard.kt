package io.github.zackpollard.everyfin

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.IOException

/** What somebody listened to last, as Android shows it while the app does not run. */
class Heard(val name: String, val detail: String?, val picture: ByteArray?) {
    fun write(): ByteArray {
        val bytes = ByteArrayOutputStream()
        DataOutputStream(bytes).run {
            writeUTF(name)
            writeUTF(detail ?: "")
            write(picture ?: ByteArray(0))
        }
        return bytes.toByteArray()
    }

    companion object {
        fun read(bytes: ByteArray): Heard {
            val from = DataInputStream(ByteArrayInputStream(bytes))
            return Heard(
                name = from.readUTF(),
                detail = from.readUTF().ifEmpty { null },
                picture = from.readBytes().takeIf { it.isNotEmpty() },
            )
        }
    }
}

/** Keeps [Heard] in a file of its own, to be read long before Dart could say it. */
class HeardFile(folder: File) {
    private val file = File(folder, "heard")
    private val draft = File(folder, "heard.new")

    val isThere get() = file.exists()

    /** Null as well for one that cannot be read. */
    fun read() = try {
        Heard.read(file.readBytes())
    } catch (_: IOException) {
        null
    }

    fun keep(heard: Heard?) {
        if (heard == null) {
            file.delete()
            return
        }

        // Android may end the app at any moment, and half a file is none.
        draft.writeBytes(heard.write())
        draft.renameTo(file)
    }
}
