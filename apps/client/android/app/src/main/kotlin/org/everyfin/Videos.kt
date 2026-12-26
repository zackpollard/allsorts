package org.everyfin

import android.content.Context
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
 * those of `system_player.dart`.
 */
class Videos(
    private val app: Context,
    private val front: Front,
    private val screen: DeviceScreen,
    private val picture: Picture,
    private val blind: BlindDecoders,
    private val receiver: Receiver,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "client/video").also { it.setMethodCallHandler(this) }
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("player", Process.THREAD_PRIORITY_DISPLAY).also(HandlerThread::start)
    private val player = Handler(thread.looper)
    private val rate = ScreenRate(screen, ::onScreenSettled)

    /** The one that the picture belongs to. */
    private var shown: Int? = null

    /** Whether anybody may see a picture. Without one, the sound of a video goes on by itself. */
    var maySee = true
        set(value) {
            field = value
            picture.isAllowed = value
            player.post {
                isUnseen = !value
                videos.values.forEach { it.isUnseen = !value }
            }
        }

    // From here on for the thread of the players.
    private val videos = LinkedHashMap<Int, Video>()
    private val chip = Chip()
    private var surface: Surface? = null
    private var isUnseen = false

    init {
        picture.onSurface = ::changeSurface
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "place") {
            picture.place(call.int("left"), call.int("top"), call.int("width"), call.int("height"))
            return result.success(null)
        }

        if (call.method == "rest") {
            rest()
            return result.success(null)
        }

        val id = call.int("id")
        var isScreenBusy = false
        when (call.method) {
            "open" -> {
                shown = id
                picture.show()
                val pictures = call.argument<Double>("frameRate").takeIf { call.argument("mayScreenFollow")!! }
                if (pictures == null) rate.rest() else isScreenBusy = rate.follow(pictures.toFloat())
            }
            "close" -> if (shown == id) {
                shown = null
                rate.onClosed()
                // Android would forget the rate together with the picture.
                if (!rate.isHeld) {
                    picture.leave()
                }
            }
        }
        player.post {
            try {
                answer(id, call, result, isScreenBusy)
            } catch (error: RuntimeException) {
                result.error("failed", "$error", null)
            }
        }
    }

    /** What is open by now has said itself what it needs of the screen. */
    private fun rest() {
        if (shown == null) {
            rate.rest()
            picture.leave()
        }
    }

    private fun answer(id: Int, call: MethodCall, result: MethodChannel.Result, isScreenBusy: Boolean) {
        if (call.method == "open") {
            open(id, call, isScreenBusy)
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
            "setBitrate" -> result.success(video.setBitrate(call.int("bitrate")).let { null })
            "setVolume" -> result.success(video.setVolume(call.float("volume")).let { null })
            "countSounds" -> result.success(video.countSounds())
            "chooseSound" -> result.success(video.chooseSound(call.int("ordinal")))
            "listSubtitles" -> result.success(video.listSubtitles())
            "readSubtitles" -> result.success(video.readSubtitles(call.int("place")).let { null })
            "leaveSubtitles" -> result.success(video.leaveSubtitles(call.int("place")).let { null })
            "describe" -> {
                val now = front.screen
                result.success(video.describe() + mapOf("screen" to now.findHdr(), "screenRate" to now.refreshRate.toDouble()))
            }
            "close" -> {
                val end = video.describe()
                videos.remove(id)
                video.close()
                result.success(end)
            }
            else -> result.notImplemented()
        }
    }

    private fun open(id: Int, call: MethodCall, isScreenBusy: Boolean) {
        val wish = Wish(
            Uri.parse(call.argument("uri")),
            agent = call.argument("agent")!!,
            isGrowing = call.argument("isGrowing")!!,
            hasPicture = call.argument("hasPicture")!!,
            hasSound = call.argument("hasSound")!!,
            isSoundAlone = call.argument("isSoundAlone")!!,
            frameRate = call.argument("frameRate"),
        )
        videos.values.forEach { it.setSurface(null) }
        videos[id] = Video(
            app,
            thread.looper,
            wish,
            blind,
            receiver,
            chip,
            isUnseen,
            onFirstPicture = { main.post(rate::onFirstPicture) },
            tell = { what, about -> main.post { channel.invokeMethod(what, about + ("id" to id)) } },
        ).also {
            it.setSurface(surface)
            it.isScreenBusy = isScreenBusy
        }
    }

    private fun onScreenSettled() {
        player.post { videos.values.forEach { it.isScreenBusy = false } }
    }

    /** Once this returns, Android takes the last surface away, and whatever still draws on it fails. */
    private fun changeSurface(next: Surface?) {
        screen.surface = next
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
        rate.close()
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
