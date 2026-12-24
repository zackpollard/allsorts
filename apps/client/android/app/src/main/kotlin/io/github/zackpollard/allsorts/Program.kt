package io.github.zackpollard.allsorts

import android.app.Activity
import android.content.Context
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineGroup

/** Where the app has always kept which decoders show nothing. It was the page that did so. */
private const val PREFERENCES = "MainActivity"

/**
 * Everything that needs no page: the app itself in its engine, the players, the sound, and what others are told about them. There
 * is one per process. A page borrows the engine and brings the window.
 */
class Program private constructor(private val app: Context, flags: List<String>, isComingBack: Boolean) {
    private val kind = findKind(app)
    private val isInHand = kind != Kind.TV
    val front = Front(app)
    val picture = Picture()
    val engine: FlutterEngine = FlutterEngineGroup(app, flags.toTypedArray())
        .createAndRunEngine(
            FlutterEngineGroup.Options(app).setAutomaticallyRegisterPlugins(false).setDartEntrypointArgs(listOf(kind.word)),
        )
    private val messenger = engine.dartExecutor.binaryMessenger
    private val sound = Sound(app, messenger)
    private val controls = Controls(app, messenger)
    private val blind = BlindDecoders(app.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE))
    private val receiver = findReceiver(app)
    private val abilities = Abilities(app, front, messenger, blind, receiver, isInHand)
    private val screen = DeviceScreen(app, front, isInHand)
    private val videos = Videos(app, front, screen, picture, blind, receiver, messenger)
    private val installer = Installer(app, front, messenger)

    /** Null on a TV. */
    val hand = if (isInHand) Hand(app, front, picture, messenger) else null

    init {
        Device(app, front, isComingBack).answerOn(messenger)
        if (!isInHand) {
            // Not every box at a TV says that it is one, and those that do not have their theme from a tablet.
            front.want("room") { it.window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN) }
        }
    }

    /** Whether the app itself wants the next Back. On a TV it always does: that may just put the screensaver away. */
    var handlesBack = hand == null
        set(value) {
            field = value || hand == null
        }

    /** From now on [page] is the one that people see. */
    fun show(page: Activity) {
        picture.putBelow(page)
        front.take(page)
        hand?.onPage()
    }

    /** Out of sight nothing plays, and nobody is left to wait for the end of a call. */
    fun hide(page: Activity) {
        if (front.page === page) {
            sound.giveBack()
        }
    }

    /**
     * The [page] is over, unless another one has taken its place already. The app goes with it on a TV, where nothing goes on
     * without one, and wherever somebody has put it away. What Android takes from a phone for want of room comes back as it was.
     */
    fun leave(page: Activity) {
        if (front.page !== page) {
            return
        }

        front.drop()
        if (hand == null || page.isFinishing) {
            return end()
        }

        picture.takeAway()
        hand.onPage()
    }

    private fun end() {
        now = null
        hand?.close()
        videos.close()
        abilities.close()
        controls.end()
        installer.close()
        engine.destroy()
    }

    companion object {
        /** The one of this process. */
        private var now: Program? = null

        /** The [flags] are for the engine and count, like [isComingBack], only when this is what begins it. */
        fun begin(context: Context, flags: List<String>, isComingBack: Boolean) =
            now ?: Program(context.applicationContext, flags, isComingBack).also { now = it }
    }
}
