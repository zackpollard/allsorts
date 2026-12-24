package io.github.zackpollard.allsorts

import android.content.Context
import android.content.pm.PackageManager
import android.hardware.input.InputManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.InputDevice
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Whether a mouse or a trackpad has been connected. Some phones name one that is a part of them, and nobody sees that. */
fun isPointer(sources: Int, isExternal: Boolean) =
    isExternal && (InputDevice.SOURCE_MOUSE in sources || InputDevice.SOURCE_TOUCHPAD in sources)

/** Whether it has letters. Buttons at the side of a phone count as a keyboard as well, and so does the one on the screen. */
fun isKeyboard(sources: Int, type: Int, isVirtual: Boolean) =
    !isVirtual && InputDevice.SOURCE_KEYBOARD in sources && type == InputDevice.KEYBOARD_TYPE_ALPHABETIC

private operator fun Int.contains(source: Int) = this and source == source

/**
 * What is around the app at the moment: its page, and what people use it with. It tells whatever has changed. The names are those
 * of `surroundings.dart`.
 */
class Surroundings(private val app: Context, private val front: Front, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "client/surroundings")
    private val inputs = app.getSystemService(InputManager::class.java)
    private val changes = object : InputManager.InputDeviceListener {
        override fun onInputDeviceAdded(id: Int) = tell()

        override fun onInputDeviceRemoved(id: Int) = tell()

        override fun onInputDeviceChanged(id: Int) = tell()
    }

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "describe") result.success(describe()) else result.notImplemented()
        }
        inputs.registerInputDeviceListener(changes, Handler(Looper.getMainLooper()))
    }

    fun close() = inputs.unregisterInputDeviceListener(changes)

    fun tell() = channel.invokeMethod("change", describe())

    private fun describe(): Map<String, Any> {
        val connected = inputs.inputDeviceIds.toList().mapNotNull(inputs::getInputDevice).filter { it.isInUse }
        return mapOf(
            "hasPage" to (front.page != null),
            "hasTouch" to app.packageManager.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN),
            "hasPointer" to connected.any { isPointer(it.sources, it.isConnected) },
            "hasKeyboard" to connected.any { isKeyboard(it.sources, it.keyboardType, it.isVirtual) },
        )
    }

    private val InputDevice.isInUse get() = Build.VERSION.SDK_INT < 27 || isEnabled

    /** Older versions of Android do not say, and their phones had no mouse of their own. */
    private val InputDevice.isConnected get() = Build.VERSION.SDK_INT < 29 || isExternal
}
