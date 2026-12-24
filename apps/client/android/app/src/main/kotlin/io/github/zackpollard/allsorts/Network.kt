package io.github.zackpollard.allsorts

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import android.net.Network as Way

/** The ways that a VPN can go through, which it does not always say with a number of its own. */
private val WAYS = listOf(
    NetworkCapabilities.TRANSPORT_CELLULAR,
    NetworkCapabilities.TRANSPORT_WIFI,
    NetworkCapabilities.TRANSPORT_ETHERNET,
    NetworkCapabilities.TRANSPORT_BLUETOOTH,
)

/** By the names of `NetworkKind` in Dart. */
fun networkKindOf(isMetered: Boolean, isMeteredForNow: Boolean) = if (isMetered && isMeteredForNow) "costly" else "free"

/** Says how this device gets out, and when that is another way. The names are those of `android_network.dart`. */
class Network(app: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "client/network")
    private val connections = app.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var way = connections.activeNetwork.let { describe(it, it?.let(connections::getNetworkCapabilities)) }
    private val changes = object : ConnectivityManager.NetworkCallback() {
        override fun onCapabilitiesChanged(way: Way, can: NetworkCapabilities) = hear(describe(way, can))

        override fun onLost(way: Way) = hear(describe(null, null))
    }

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "describe") result.success(way) else result.notImplemented()
        }
        connections.registerDefaultNetworkCallback(changes)
    }

    fun close() = connections.unregisterNetworkCallback(changes)

    /** This is on a thread of the system. */
    private fun hear(now: Map<String, String>) {
        main.post {
            if (now != way) {
                way = now
                channel.invokeMethod("change", now)
            }
        }
    }

    private fun describe(way: Way?, can: NetworkCapabilities?): Map<String, String> {
        if (way == null || can == null) {
            return mapOf("kind" to "none", "id" to "")
        }

        val kind = networkKindOf(
            isMetered = !can.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED),
            isMeteredForNow = Build.VERSION.SDK_INT < 30 ||
                !can.hasCapability(NetworkCapabilities.NET_CAPABILITY_TEMPORARILY_NOT_METERED),
        )
        return mapOf("kind" to kind, "id" to "$way ${WAYS.filter(can::hasTransport)}")
    }
}
