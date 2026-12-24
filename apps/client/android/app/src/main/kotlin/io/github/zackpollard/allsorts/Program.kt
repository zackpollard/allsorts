package io.github.zackpollard.allsorts

import android.app.Activity
import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineGroup

/** Where the app has always kept which decoders show nothing. It was the page that did so. */
private const val PREFERENCES = "MainActivity"

/**
 * Everything that needs no page: the app itself in its engine, the players, the sound, and what others are told about them. There
 * is one per process. A page borrows the engine and brings the window.
 */
class Program private constructor(private val app: Context, flags: List<String>, isComingBack: Boolean) {
    val front = Front(app)
    val picture = Picture()
    val engine: FlutterEngine = FlutterEngineGroup(app, flags.toTypedArray())
        .createAndRunEngine(FlutterEngineGroup.Options(app).setAutomaticallyRegisterPlugins(false))
    private val messenger = engine.dartExecutor.binaryMessenger
    private val sound = Sound(app, messenger)
    private val controls = Controls(app, messenger)
    private val blind = BlindDecoders(app.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE))
    private val receiver = findReceiver(app)
    private val abilities = Abilities(app, front, messenger, blind, receiver)
    private val videos = Videos(app, front, picture, blind, receiver, messenger)
    private val installer = Installer(app, front, messenger)

    init {
        Device(app, front, isComingBack).answerOn(messenger)
    }

    /** From now on [page] is the one that people see. */
    fun show(page: Activity) {
        picture.putBelow(page)
        front.take(page)
    }

    /** Out of sight nothing plays, and nobody is left to wait for the end of a call. */
    fun hide(page: Activity) {
        if (front.page === page) {
            sound.giveBack()
        }
    }

    /** The [page] is over, unless another one has taken its place already. */
    fun leave(page: Activity) {
        if (front.page !== page) {
            return
        }

        front.drop()
        end()
    }

    private fun end() {
        now = null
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
