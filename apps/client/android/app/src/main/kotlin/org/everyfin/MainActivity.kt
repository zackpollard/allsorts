package org.everyfin

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Bundle
import android.view.KeyEvent
import android.view.View
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.android.TransparencyMode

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
    private lateinit var program: Program

    override fun getRenderMode() = if (isAskedTo("texture")) RenderMode.texture else FLUTTER_IS

    /** Old is how Flutter drew before Impeller. */
    override fun getFlutterEngineFlags(): List<String> =
        super.getFlutterEngineFlags() + if (isAskedTo("old")) listOf("--enable-impeller=false") else emptyList()

    /** Only a build for development. tool/device/android.sh asks. */
    private fun isAskedTo(draw: String) = isForDevelopment && intent.hasExtra(draw)

    override fun getTransparencyMode() = TransparencyMode.transparent

    /** Android keeps a state of what it ends out of sight, and of nothing that somebody closed. */
    override fun onCreate(savedInstanceState: Bundle?) {
        program = Program.begin(this, flutterEngineFlags, isComingBack = savedInstanceState != null)
        val handlesBack = program.handlesBack
        super.onCreate(savedInstanceState)
        program.show(this)
        if (savedInstanceState == null) {
            program.hand?.links?.open(intent)
        }
        setFrameworkHandlesBack(handlesBack)
        // Under a finger Android gives that to nothing by itself, and then keeps the keys at the side of a phone to itself.
        findViewById<View>(FLUTTER_VIEW_ID).requestFocus()
    }

    override fun provideFlutterEngine(context: Context) = program.engine

    override fun shouldDestroyEngineWithHost() = false

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        program.hand?.links?.open(intent)
    }

    override fun onPostResume() {
        super.onPostResume()
        program.onResume()
    }

    override fun onPause() {
        program.onCover()
        super.onPause()
    }

    override fun onConfigurationChanged(now: Configuration) {
        super.onConfigurationChanged(now)
        program.onChange()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        program.hand?.onLeaving(this)
    }

    @RequiresApi(26)
    override fun onPictureInPictureModeChanged(isOn: Boolean, now: Configuration) {
        super.onPictureInPictureModeChanged(isOn, now)
        program.hand?.onSmallWindow(isOn)
    }

    override fun onRequestPermissionsResult(question: Int, permissions: Array<out String>, answers: IntArray) {
        super.onRequestPermissionsResult(question, permissions, answers)
        program.hand?.onAnswer(this, question)
    }

    override fun onActivityResult(request: Int, result: Int, data: Intent?) {
        super.onActivityResult(request, result, data)
        program.hand?.onResult(request, data)
    }

    override fun onStop() {
        super.onStop()
        program.hide(this)
    }

    override fun onDestroy() {
        super.onDestroy()
        program.leave(this)
    }

    /** A phone shows where Back leads while it is still pulled, so it has to know beforehand whether that is out of the app. */
    override fun setFrameworkHandlesBack(handlesBack: Boolean) {
        program.handlesBack = handlesBack
        super.setFrameworkHandlesBack(program.handlesBack)
    }

    /** After Back on the first page the app is still there, as after the Home key, and comes back at once. */
    override fun popSystemNavigator() = moveTaskToBack(true)

    /** What Android does by itself with a Back that nobody wants, unless the app was opened from the home screen. */
    override fun finishAfterTransition() {
        moveTaskToBack(true)
    }

    /** Android repeats a held key twice as often as that. What Flutter had no use for comes by a second time. */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.repeatCount > 0 && event.eventTime - lastPress in 1 until REPEAT_MS) {
            return true
        }

        lastPress = maxOf(lastPress, event.eventTime)
        return super.dispatchKeyEvent(event)
    }
}
