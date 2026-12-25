package org.everyfin

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import kotlin.concurrent.thread

/** Names the first way to choose among all that a page asks of other apps. The others have the numbers after it. */
private const val FIRST_WAY = 2

/** The largest camera of a phone makes files of a third of that. */
private const val MOST_BYTES = 96 shl 20

/** Nobody sees what is lost by this, and it is a tenth of a file that keeps every pixel. */
private const val QUALITY = 90

/**
 * One picture of whoever holds the phone, which they choose with what Android has for that. The app sees that one and no other, so it
 * needs no permission. The names are those of `host_picture_chooser.dart`.
 */
class PictureChooser(private val app: Context, private val front: Front, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())

    /** Who waits for the picture. */
    private var asker: MethodChannel.Result? = null

    private val ways = Ways(FIRST_WAY)

    init {
        MethodChannel(messenger, "client/chooser").setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "choose" -> choose(result)
            "pack" -> pack(call.argument("pixels")!!, call.argument("side")!!, result)
            else -> result.notImplemented()
        }
    }

    private fun choose(result: MethodChannel.Result) {
        asker?.success(null)
        asker = result
        val page = front.page
        if (page == null || !ways.open(waysToChoose()) { way, request -> page.asks(way, request) }) {
            asker = null
            result.error("chooser", "Nothing here shows pictures to choose from", null)
        }
    }

    private fun Activity.asks(way: Intent, request: Int) = try {
        startActivityForResult(way, request)
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    /** Whoever leaves without a picture has none to hand over. */
    fun onResult(request: Int, data: Intent?) {
        if (!ways.isAnswer(request)) {
            return
        }

        val result = asker ?: return
        asker = null
        val picture = data?.data ?: return result.success(null)
        beside(result) { read(picture) }
    }

    /** It may lie in a cloud, and come from there first. */
    private fun read(picture: Uri): ByteArray {
        val file = app.contentResolver.openInputStream(picture) ?: throw IOException("There is no such picture any more")
        return file.use { it.readUpTo(MOST_BYTES) ?: throw IOException("The file is too large") }
    }

    private fun pack(pixels: ByteArray, side: Int, result: MethodChannel.Result) = beside(result) {
        val picture = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        picture.copyPixelsFromBuffer(ByteBuffer.wrap(pixels))
        val file = ByteArrayOutputStream()
        picture.compress(Bitmap.CompressFormat.JPEG, QUALITY, file)
        picture.recycle()
        file.toByteArray()
    }

    /** Large files keep a thread busy for a while, and the main one draws the app. */
    private fun beside(result: MethodChannel.Result, work: () -> ByteArray) {
        thread {
            val (file, reason) = try {
                work() to null
            } catch (error: IOException) {
                null to "$error"
            } catch (error: SecurityException) {
                null to "$error"
            }
            main.post { if (file == null) result.error("chooser", reason, null) else result.success(file) }
        }
    }
}

/** The best first. Android has the first of them from version 13 on, and on most devices since 11. */
fun waysToChoose() = listOf(
    Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*"),
    Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE),
)

/**
 * Asks for the same thing in one way after another. Android refuses a way that it does not have twice: at once, and a moment later
 * as if somebody had opened it and gone back. So each has a number of its own, from [first] on.
 */
class Ways(private val first: Int) {
    private var opened: Int? = null

    /** Whether one of them opens. */
    fun <T> open(ways: List<T>, asks: (way: T, request: Int) -> Boolean): Boolean {
        opened = ways.indices.firstOrNull { asks(ways[it], first + it) }?.let { first + it }
        return opened != null
    }

    fun isAnswer(request: Int) = request == opened
}

/** All of it, or null when that is more than [most] bytes. */
fun InputStream.readUpTo(most: Int): ByteArray? {
    val all = ByteArrayOutputStream()
    val part = ByteArray(DEFAULT_BUFFER_SIZE)
    while (true) {
        val count = read(part)
        if (count < 0) {
            return all.toByteArray()
        }

        all.write(part, 0, count)
        if (all.size() > most) {
            return null
        }
    }
}
