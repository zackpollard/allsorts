package org.everyfin

import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Addresses of ours that another app opens in this one, such as the camera of the phone with the code of a TV. Which ones those are
 * is in the manifest. The names are those of `host_links.dart`.
 */
class Links(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "client/links").also { it.setMethodCallHandler(this) }

    /** From before Dart has asked. */
    private var first: String? = null
    private var isHeard = false

    fun open(intent: Intent) {
        val address = intent.takeIf(::isOpened)?.dataString ?: return
        if (isHeard) channel.invokeMethod("open", address) else first = address
    }

    /** Whoever comes back through the list of open apps brings along what the app was opened with long ago. */
    private fun isOpened(intent: Intent) =
        intent.action == Intent.ACTION_VIEW && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "begin" -> {
                isHeard = true
                result.success(first)
                first = null
            }
            else -> result.notImplemented()
        }
    }
}
