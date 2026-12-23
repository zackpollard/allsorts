package io.github.zackpollard.allsorts

import android.app.Activity
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Process
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** How long the app is held up, once it is out of sight, for the decoder to let go of the picture. */
private const val LET_GO_MS = 1_000L

/**
 * The videos of the app, each by a number that the app gives it. Everything about one goes to a thread of its own, in the
 * order in which the app has said it, so the next one is not opened before the last has let go of its decoder. The names are
 * those of `android_player.dart`.
 */
class Videos(
    private val activity: Activity,
    private val picture: Picture,
    private val blind: BlindDecoders,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "client/video").also { it.setMethodCallHandler(this) }
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("player", Process.THREAD_PRIORITY_DISPLAY).also(HandlerThread::start)
    private val player = Handler(thread.looper)

    /** The one that the picture belongs to. */
    private var shown: Int? = null

    // From here on for the thread of the players.
    private val videos = LinkedHashMap<Int, Video>()
    private var surface: Surface? = null

    init {
        picture.onSurface = ::changeSurface
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "place") {
            picture.place(call.int("left"), call.int("top"), call.int("width"), call.int("height"))
            return result.success(null)
        }

        val id = call.int("id")
        when (call.method) {
            "open" -> {
                shown = id
                picture.show()
            }
            "close" -> if (shown == id) {
                shown = null
                picture.leave()
            }
        }
        player.post {
            try {
                answer(id, call, result)
            } catch (error: RuntimeException) {
                result.error("failed", "$error", null)
            }
        }
    }

    private fun answer(id: Int, call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "open") {
            open(id, call)
            return result.success(null)
        }

        val video = videos[id] ?: return result.error("closed", "This video is closed", null)
        when (call.method) {
            "prepare" -> video.prepare(call.long("start"), result.asAnswer())
            "seek" -> video.seek(call.long("to"), result.asAnswer())
            "play" -> result.success(video.play().let { null })
            "pause" -> result.success(video.pause().let { null })
            "getPosition" -> result.success(video.positionMs)
            "setSpeed" -> result.success(video.setSpeed(call.float("speed")))
            "setVolume" -> result.success(video.setVolume(call.float("volume")).let { null })
            "countSounds" -> result.success(video.countSounds())
            "chooseSound" -> result.success(video.chooseSound(call.int("ordinal")))
            "describe" -> result.success(video.describe() + ("screen" to activity.screen.findHdr()))
            "close" -> {
                val end = video.describe()
                videos.remove(id)
                video.close()
                result.success(end)
            }
            else -> result.notImplemented()
        }
    }

    private fun open(id: Int, call: MethodCall) {
        val wish = Wish(
            Uri.parse(call.argument("uri")),
            agent = call.argument("agent")!!,
            isGrowing = call.argument("isGrowing")!!,
            hasPicture = call.argument("hasPicture")!!,
        )
        videos.values.forEach { it.setSurface(null) }
        videos[id] = Video(activity.applicationContext, thread.looper, wish, DecoderChoice(blind)) { what, about ->
            main.post { channel.invokeMethod(what, about + ("id" to id)) }
        }.also { it.setSurface(surface) }
    }

    /** Once this returns, Android takes the last surface away, and whatever still draws on it fails. */
    private fun changeSurface(next: Surface?) {
        val isDone = CountDownLatch(1)
        player.post {
            surface = next
            videos.values.lastOrNull()?.setSurface(next)
            isDone.countDown()
        }
        if (next == null) {
            isDone.await(LET_GO_MS, TimeUnit.MILLISECONDS)
        }
    }

    /** The app is over. */
    fun close() {
        channel.setMethodCallHandler(null)
        picture.onSurface = {}
        player.post {
            videos.values.forEach(Video::close)
            videos.clear()
            thread.quitSafely()
        }
    }

    private fun MethodChannel.Result.asAnswer() = object : Answer {
        override fun give(value: Any?) = success(value)

        override fun fail(reason: String, isRefusal: Boolean) = error(if (isRefusal) "refused" else "failed", reason, null)
    }

    private fun MethodCall.int(name: String) = argument<Int>(name)!!

    private fun MethodCall.long(name: String) = argument<Number>(name)!!.toLong()

    private fun MethodCall.float(name: String) = argument<Double>(name)!!.toFloat()
}
