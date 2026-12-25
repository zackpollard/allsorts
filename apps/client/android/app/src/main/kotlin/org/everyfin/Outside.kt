package org.everyfin

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.media3.common.MediaItem
import com.google.common.util.concurrent.FutureCallback
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.MoreExecutors
import com.google.common.util.concurrent.SettableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** How long Dart may take from its start until there is something to hear. */
const val START_LIMIT_MS = 30_000L

/** How long it may take to tell the server where somebody stopped, a little more than Dart itself waits. */
private const val REST_LIMIT_MS = 5_000L

/** How long a wish waits for the service to stand in front. */
private const val FRONT_LIMIT_MS = 500L

private const val SECRET = "secret"

private val PARTS_OF_A_PHONE = listOf(
    PlayService::class.java,
    PlayKeys::class.java,
    Pictures::class.java,
    TitlesJob::class.java,
    TitlesService::class.java,
    TitlesPause::class.java,
)

/**
 * What plays here, or on another device that was chosen here, for everything outside of the app: the lock screen, the notice,
 * headphones, a car. Dart says what that is, and [PlayService] shows it for as long as there is something. There is one per process
 * of a phone, and it may be there long before Dart is: whoever asks for something then has the program begin.
 */
class Outside private constructor(private val app: Context) {
    val player = StandIn(app, ::ask, ::goOn, ::begin)
    val heard = HeardFile(app.noBackupFilesDir)

    /**
     * Nobody outside knows this, so a key that comes with it was pressed by Android or on our own notice. It outlives the program:
     * until Android 11 the key for one that has ended still comes with what that one had.
     */
    val secret by lazy {
        val kept = app.getSharedPreferences("outside", Context.MODE_PRIVATE)
        kept.getString(SECRET, null) ?: UUID.randomUUID().toString().also { kept.edit().putString(SECRET, it).apply() }
    }

    private val main = Handler(Looper.getMainLooper())

    /** Dart finds the next song. */
    private val locks = Locks(app, "everyfin:music")

    /** What waits until Dart can be asked, and until the service stands in front. */
    private val forDart = mutableListOf<() -> Unit>()
    private val forFront = mutableListOf<() -> Unit>()
    private var isReady = false

    private var program: Program? = null
    private var controls: MethodChannel? = null
    private var systemPlayer: MethodChannel? = null
    private var tree: MethodChannel? = null

    private var service: PlayService? = null
    private var isHeld = false
    private val hold = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder?) = Unit

        override fun onServiceDisconnected(name: ComponentName) = Unit
    }

    /** Whether the page that is gone will not come back: somebody has put the app away, or there never was one. */
    private var isPutAway = true
    private var isEnding = false

    /** Whether a video is on, also one that waits for somebody who looks: a key of headphones begins nothing else instead. */
    var hasVideo = false
        private set

    /** Whether the app is on the screen of a car. */
    val isInCar get() = program?.front?.isInCar == true

    /** How often somebody has asked for something to begin. */
    private var wishes = 0

    /** The program has begun, whoever wanted that. */
    fun take(program: Program, messenger: BinaryMessenger) {
        this.program = program
        controls = MethodChannel(messenger, "client/controls").apply {
            setMethodCallHandler { call, result ->
                val playing = call.arguments<Map<String, Any?>>()?.let { Playing.read(it, player.playing) }
                // That there is still nothing is no answer to somebody who has just pressed play.
                if (playing != null || player.playing != null) {
                    show(playing)
                }
                result.success(null)
            }
        }
        systemPlayer = MethodChannel(messenger, "client/system_player").apply { setMethodCallHandler(::onDart) }
        tree = MethodChannel(messenger, "client/media_tree").apply {
            setMethodCallHandler { call, result ->
                service?.renew(call.arguments())
                result.success(null)
            }
        }
        PARTS_OF_A_PHONE.forEach(::allow)
    }

    /** On a TV there is no service, so the manifest has it switched off. It cannot say there what for, and Android remembers this. */
    private fun allow(part: Class<*>) {
        val name = ComponentName(app, part)
        val isAllowed = PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        if (app.packageManager.getComponentEnabledSetting(name) != isAllowed) {
            app.packageManager.setComponentEnabledSetting(name, isAllowed, PackageManager.DONT_KILL_APP)
        }
    }

    private fun onDart(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ready" -> {
                isReady = true
                run(forDart)
            }
            "remember" -> heard.keep(
                call.arguments<Map<String, Any?>>()?.let {
                    Heard(it["name"] as String, it["detail"] as String?, it["picture"] as ByteArray?)
                },
            )
            "video" -> hasVideo = call.arguments()!!
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun run(waiting: MutableList<() -> Unit>) {
        val due = waiting.toList()
        waiting.clear()
        due.forEach { it() }
    }

    private fun show(playing: Playing?) {
        player.show(playing)
        // Another device has a line of its own to what it plays. From here it is only told something now and then.
        locks.hold(processor = playing?.goesOn == true, wifi = playing?.goesOn == true && !playing.isElsewhere)
        service?.offer(playing)
        if (playing == null) {
            return letGo()
        }

        if (!isHeld) {
            isHeld = app.bindService(Intent(app, PlayService::class.java), hold, Context.BIND_AUTO_CREATE)
        }
    }

    /** The notice goes, and the service with it unless a car still looks at it. */
    private fun letGo() {
        if (isHeld) {
            isHeld = false
            app.unbindService(hold)
        }
        service?.stopSelf() ?: endSoon()
    }

    private fun ask(what: String, how: Any?) = inFront { controls?.invokeMethod(what, how) }

    fun press(button: String) = ask(button, null)

    /** Nothing plays, or not even the program runs. Dart knows what somebody heard last. */
    private fun goOn(): Unit = beginWith {
        systemPlayer?.invokeMethod("goOn", null, onAnswer { isOn -> if (isOn != true) show(player.playing) })
    }

    /** Somebody chose this in a car, or asked for it with their voice. */
    private fun begin(chosen: MediaItem): Unit = beginWith {
        val isSaid = chosen.requestMetadata.searchQuery != null
        val isOn = if (isSaid) askTree("playWish", readWish(chosen)) {} else askTree("play", chosen.mediaId) {}
        Futures.addCallback(
            isOn,
            object : FutureCallback<Unit> {
                /** Where that is what plays already, Dart has nothing new to say. */
                override fun onSuccess(done: Unit) {
                    player.playing?.let(::show)
                }

                override fun onFailure(why: Throwable) {
                    show(player.playing)
                    (why as? NoAnswer)?.let { service?.tell(it) }
                }
            },
            MoreExecutors.directExecutor(),
        )
    }

    /** Android keeps a phone awake for a key alone, not until Dart has begun and the server has said what there is to play. */
    private fun beginWith(wish: () -> Unit) {
        val number = ++wishes
        locks.hold(processor = true, wifi = true)
        whenReady { inFront(wish) }
        main.postDelayed({ if (number == wishes) show(player.playing) }, START_LIMIT_MS)
    }

    /** The program begins for this if need be. */
    private fun whenReady(wish: () -> Unit) {
        Program.begin(app, emptyList(), isComingBack = false)
        if (isReady) wish() else forDart += wish
    }

    /** Asks for something of the tree that a car shows. Fails with [NoAnswer] where Dart knows why there is nothing. */
    fun <T> askTree(what: String, how: Any?, read: (Any?) -> T): ListenableFuture<T> {
        val answer = SettableFuture.create<T>()
        whenReady {
            tree?.invokeMethod(what, how, object : MethodChannel.Result {
                override fun success(said: Any?) {
                    answer.set(read(said))
                }

                override fun error(code: String, message: String?, details: Any?) {
                    answer.setException(NoAnswer(code, message.orEmpty()))
                }

                override fun notImplemented() {
                    answer.setException(NoAnswer(what, ""))
                }
            })
        }
        return answer
    }

    /** The picture with the name that Dart gave it, or null. Whoever shows one has seen a list, so the program is there. */
    fun loadPicture(name: String, use: (ByteArray?) -> Unit) {
        if (isReady) tree?.invokeMethod("picture", name, onAnswer { use(it as ByteArray?) }) else use(null)
    }

    /** Newer versions give the sound only to an app that somebody looks at or whose service stands in front, which takes a moment. */
    private fun inFront(wish: () -> Unit) {
        if (player.playing?.needsPage == true || service?.isPlaybackOngoing == true) {
            return wish()
        }

        forFront += wish
        main.postDelayed({ if (forFront.remove(wish)) wish() }, FRONT_LIMIT_MS)
    }

    fun onNotice() {
        if (service?.isPlaybackOngoing == true) {
            run(forFront)
        }
    }

    fun onService(service: PlayService) {
        this.service = service
        player.playing?.let(service::offer)
    }

    fun onServiceEnd() {
        service = null
        locks.hold(processor = false, wifi = false)
        endSoon()
    }

    /** Somebody looks at the app. */
    fun onPage() {
        isPutAway = false
    }

    /**
     * Somebody has put the app away. Music that plays goes on, and all else is over. Dart is told so at once, because a car can keep
     * the program: a title that both do not forget together would never be told again.
     */
    fun putAway() {
        isPutAway = true
        if (player.playing?.goesOn != true) {
            show(null)
            systemPlayer?.invokeMethod("rest", null)
        }
    }

    /** So that the service knows it for one of ours. */
    fun sign(key: Intent) {
        key.putExtra(SECRET, secret)
    }

    fun isOurs(key: Intent) = key.getStringExtra(SECRET) == secret || key.data?.pathSegments?.contains(secret) == true

    /** From the service, which also hears of it when Android had taken the page before. */
    fun onTaskRemoved() {
        if (program?.front?.page == null) {
            putAway()
        }
    }

    /** No titles are on their way any more, or they wait for Android. */
    fun onTitles() = endSoon()

    /** With neither a page nor something to show the program is over, once the server knows where somebody stopped. */
    private fun endSoon() {
        if (isEnding || !mayEnd) {
            return
        }

        isEnding = true
        val end = object : Runnable {
            override fun run() {
                main.removeCallbacks(this)
                isEnding = false
                if (mayEnd) {
                    program?.end()
                }
            }
        }
        systemPlayer?.invokeMethod("rest", null, onAnswer { end.run() })
        main.postDelayed(end, REST_LIMIT_MS)
    }

    private val mayEnd
        get() = program != null && isPutAway && service == null && player.playing == null && !player.isAsked && !Titles.of(app).isBusy

    /** The program is over. */
    fun leave() {
        program = null
        controls = null
        systemPlayer = null
        tree = null
        isReady = false
        hasVideo = false
        forDart.clear()
        forFront.clear()
        isPutAway = true
    }

    private fun onAnswer(use: (Any?) -> Unit) = object : MethodChannel.Result {
        override fun success(answer: Any?) = use(answer)

        override fun error(code: String, message: String?, details: Any?) = use(null)

        override fun notImplemented() = use(null)
    }

    companion object {
        private var now: Outside? = null

        fun of(context: Context) = now ?: Outside(context.applicationContext).also { now = it }
    }
}
