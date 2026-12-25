package org.everyfin

import android.app.Activity
import android.content.Context
import android.content.Intent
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
    private val controls = if (isInHand) null else Controls(app, messenger)

    /** Null on a TV. */
    private val outside = if (isInHand) Outside.of(app) else null

    /** Null on a TV. */
    private val titles = if (isInHand) Titles.of(app) else null
    private val blind = BlindDecoders(app.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE))
    private val receiver = findReceiver(app)
    private val abilities = Abilities(app, front, messenger, blind, receiver, isInHand)
    private val screen = DeviceScreen(app, front, isInHand)
    private val videos = Videos(app, front, screen, picture, blind, receiver, messenger)
    private val installer = Installer(app, front, messenger)

    /** Null on a TV. A car says itself whether it is parked, and a phone that brings the app to one has to find that out. */
    private val car: CarNews? = when {
        front.isInCar -> CarWatch(app, messenger) { videos.maySee = it }
        isInHand -> CarScreen(app, front, messenger, onPlace = { hand?.onChange() }) { videos.maySee = it }
        else -> null
    }

    /** Null on a TV. */
    val hand = if (isInHand) Hand(app, front, picture, engine.renderer, messenger) else null

    init {
        Device(app, front, AppIcons(app, front), car, isComingBack).answerOn(messenger)
        if (!isInHand) {
            // Not every box at a TV says that it is one, and those that do not have their theme from a tablet.
            front.want("room") { it.window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN) }
        }
        outside?.take(this, messenger)
        titles?.take(this, messenger)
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
        outside?.onPage()
    }

    /** What the page was opened with. */
    fun open(intent: Intent) {
        hand?.links?.open(intent)
        titles?.open(intent)
    }

    /** Something is about to cover the page, or it already does. In a car, Dart has to know of that before it hears it from Flutter. */
    fun onCover() {
        car?.onSight(isSeen = false)
    }

    fun onResume() {
        car?.onSight(isSeen = true)
        hand?.onResume()
    }

    /** The device or the screen is another one than before. */
    fun onChange() {
        car?.onChange()
        hand?.onChange()
    }

    /** Out of sight of a TV nothing plays, and nobody is left to wait for the end of a call. */
    fun hide(page: Activity) {
        if (front.page === page && hand == null) {
            sound.giveBack()
        }
    }

    /**
     * The [page] is over, unless another one has taken its place already. The app goes with it on a TV, where nothing goes on
     * without one. On a phone it does when somebody has put it away and no music plays. What Android takes from a phone for want
     * of room comes back as it was. A car can take the page along when it goes, and what plays is still there for the phone.
     */
    fun leave(page: Activity) {
        if (front.page !== page) {
            return
        }

        front.drop()
        if (hand == null) {
            return end()
        }

        picture.takeAway()
        hand.onPage()
        if (page.isFinishing && car?.takesPage != true) {
            outside?.putAway()
        }
    }

    fun end() {
        now = null
        hand?.close()
        car?.close()
        videos.close()
        abilities.close()
        controls?.end()
        outside?.leave()
        titles?.leave()
        sound.giveBack()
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
