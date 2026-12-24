package io.github.zackpollard.allsorts

import android.content.Context
import android.os.Bundle
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine

/**
 * How Flutter gets on the screen. As a surface it has a layer of its own above everything, which the chip for the screen puts
 * together. As a texture it is drawn into the window first, which takes one layer less. Which one is quicker while a video
 * plays below it depends on the device.
 */
private val FLUTTER_IS = RenderMode.surface

/** Everything in the app that goes by how long a key is held was made for a TV that repeats it this often. */
private const val REPEAT_MS = 100

/** A build for development has another name than this program, and stands beside the real one. */
val Context.isForDevelopment get() = packageName != MainActivity::class.java.`package`?.name

/** The app may be seen through, for the video that lies below it. */
class MainActivity : FlutterActivity() {
    private var lastPress = 0L
    private var isComingBack = false
    private lateinit var sound: Sound
    private lateinit var controls: Controls
    private lateinit var abilities: Abilities
    private lateinit var picture: Picture
    private lateinit var videos: Videos
    private lateinit var installer: Installer

    override fun getRenderMode() = if (isAskedTo("texture")) RenderMode.texture else FLUTTER_IS

    /** Old is how Flutter drew before Impeller. */
    override fun getFlutterEngineFlags(): List<String> =
        super.getFlutterEngineFlags() + if (isAskedTo("old")) listOf("--enable-impeller=false") else emptyList()

    /** Only a build for development. tool/device/android.sh asks. */
    private fun isAskedTo(draw: String) = isForDevelopment && intent.hasExtra(draw)

    override fun getTransparencyMode() = TransparencyMode.transparent

    /** Android keeps a state of what it ends out of sight, and of nothing that somebody closed. */
    override fun onCreate(savedInstanceState: Bundle?) {
        isComingBack = savedInstanceState != null
        super.onCreate(savedInstanceState)
        picture.putBelow(findViewById(android.R.id.content))
        setFrameworkHandlesBack(true)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        Device(this, isComingBack).answerOn(engine.dartExecutor.binaryMessenger)
        sound = Sound(this, engine.dartExecutor.binaryMessenger)
        controls = Controls(this, engine.dartExecutor.binaryMessenger)
        val blind = BlindDecoders(getPreferences(MODE_PRIVATE))
        val receiver = findReceiver(this)
        abilities = Abilities(this, engine.dartExecutor.binaryMessenger, blind, receiver)
        picture = Picture(this)
        videos = Videos(this, picture, blind, receiver, engine.dartExecutor.binaryMessenger)
        installer = Installer(this, engine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        videos.close()
        abilities.close()
        super.cleanUpFlutterEngine(engine)
        controls.end()
        installer.close()
    }

    /** Out of sight nothing plays, and nobody is left to wait for the end of a call. */
    override fun onStop() {
        super.onStop()
        sound.giveBack()
    }

    /** Only the app knows whether Back leaves it: it may just put the screensaver away. */
    override fun setFrameworkHandlesBack(handlesBack: Boolean) = super.setFrameworkHandlesBack(true)

    /** After Back on the first page the app is still there, as after the Home key, and comes back at once. */
    override fun popSystemNavigator() = moveTaskToBack(true)

    /** Android repeats a held key twice as often as that. What Flutter had no use for comes by a second time. */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.repeatCount > 0 && event.eventTime - lastPress in 1 until REPEAT_MS) {
            return true
        }

        lastPress = maxOf(lastPress, event.eventTime)
        return super.dispatchKeyEvent(event)
    }
}
