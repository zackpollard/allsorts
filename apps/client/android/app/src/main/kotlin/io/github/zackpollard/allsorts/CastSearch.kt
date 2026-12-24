package io.github.zackpollard.allsorts

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

private const val TAG = "CastSearch"
private const val SERVICE = "_googlecast._tcp"

/** How long to wait when Android does not want to look. */
private const val RETRY_MS = 5_000L

/** Looks for devices for Google Cast exactly while Dart listens. The names are those of `android_cast_search.dart`. */
class CastSearch(app: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val services by lazy { Services(app) }
    private var look: Look? = null

    init {
        EventChannel(messenger, "client/cast_search").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        close()
        look = Look(services) { notices ->
            events.success(notices.map { mapOf("addresses" to it.addresses, "port" to it.port, "texts" to it.texts) })
        }
    }

    override fun onCancel(arguments: Any?) = close()

    fun close() {
        look?.end()
        look = null
    }
}

/** What Android has for finding services. It costs a thread for each manager, so nobody makes this before somebody looks. */
private class Services(private val app: Context) {
    val finder: NsdManager? = app.getSystemService(NsdManager::class.java)

    /** Those without an open question. Before Android 14 each can have only one, so the [finder] asks none. */
    private val idle = ArrayDeque<NsdManager>()

    /** Each context has one of its own. */
    fun takeAsker(): NsdManager = finder?.takeIf { Build.VERSION.SDK_INT >= 34 }
        ?: idle.removeLastOrNull()
        ?: app.createPackageContext(app.packageName, 0).getSystemService(NsdManager::class.java)

    fun giveBack(asker: NsdManager) {
        if (asker !== finder) {
            idle += asker
        }
    }

    /** Many devices hold back over Wi-Fi what is said to everybody, to save the battery, unless somebody has this. */
    fun newLock(): WifiManager.MulticastLock? =
        app.getSystemService(WifiManager::class.java)?.createMulticastLock(TAG)?.apply { setReferenceCounted(false) }
}

/** One search, from its first moment to [end]. Android answers on threads of its own, so all of that goes to the main one. */
private class Look(private val services: Services, tell: (Collection<ServiceNotice>) -> Unit) :
    NsdManager.DiscoveryListener {
    private val main = Handler(Looper.getMainLooper())
    private val lock = services.newLock()
    private val questions = HashMap<String, Question>()
    private val book = ServiceBook(::ask, ::takeBack, ::later, tell)
    private var isOver = false

    init {
        lock?.acquire()
        begin()
    }

    fun end() {
        isOver = true
        quietly { services.finder?.stopServiceDiscovery(this) }
        questions.keys.toList().forEach(::takeBack)
        lock?.release()
    }

    private fun begin() {
        services.finder?.discoverServices(SERVICE, NsdManager.PROTOCOL_DNS_SD, this) ?: book.report()
    }

    /** By then some may have been found. */
    override fun onDiscoveryStarted(type: String) = onMain { book.report() }

    override fun onStartDiscoveryFailed(type: String, code: Int) = onMain {
        Log.w(TAG, "Android does not look: $code")
        book.report()
        later(RETRY_MS, ::begin)
    }

    override fun onServiceFound(service: NsdServiceInfo) = onMain { book.find(nameOf(service), service) }

    override fun onServiceLost(service: NsdServiceInfo) = onMain { book.lose(nameOf(service)) }

    override fun onDiscoveryStopped(type: String) = Unit

    override fun onStopDiscoveryFailed(type: String, code: Int) = Unit

    private fun ask(name: String, service: NsdServiceInfo) {
        questions[name] = Question(name, services.takeAsker()).also { it.ask(service) }
    }

    private fun takeBack(name: String) {
        questions.remove(name)?.stop()
    }

    private fun onMain(work: () -> Unit) = later(0, work)

    private fun later(delay: Long, work: () -> Unit) {
        main.postDelayed({
            if (!isOver) {
                work()
            }
        }, delay)
    }

    /**
     * About a service that has just gone it stays open until that comes back, unless somebody takes it back. Before Android 14
     * there is no way to say so. But Android ends whatever a listener waits for when that wants to stop a search, so this one
     * passes for a search as well.
     */
    private inner class Question(private val name: String, private val asker: NsdManager) :
        NsdManager.ResolveListener, NsdManager.DiscoveryListener {
        /** Android throws when a name that a stranger made up is none. */
        fun ask(service: NsdServiceInfo) = try {
            asker.resolveService(service, this)
        } catch (_: IllegalArgumentException) {
            close(null)
        }

        fun stop() = quietly {
            if (Build.VERSION.SDK_INT >= 34) asker.stopServiceResolution(this) else asker.stopServiceDiscovery(this)
        }

        override fun onServiceResolved(service: NsdServiceInfo) = close(describe(service))

        override fun onResolveFailed(service: NsdServiceInfo, code: Int) = close(null)

        override fun onResolutionStopped(service: NsdServiceInfo) = Unit

        override fun onDiscoveryStopped(type: String) = dismiss()

        override fun onStopDiscoveryFailed(type: String, code: Int) = dismiss()

        override fun onDiscoveryStarted(type: String) = Unit

        override fun onStartDiscoveryFailed(type: String, code: Int) = Unit

        override fun onServiceFound(service: NsdServiceInfo) = Unit

        override fun onServiceLost(service: NsdServiceInfo) = Unit

        private fun close(notice: ServiceNotice?) {
            main.post {
                services.giveBack(asker)
                if (questions.remove(name, this)) {
                    book.answer(name, notice)
                }
            }
        }

        /** Android takes no other question from this asker. Its thread, which is the one that runs this, is of no more use. */
        private fun dismiss() {
            Looper.myLooper()?.quitSafely()
        }
    }
}

/** Android throws when what is to end has just done so by itself. */
private fun quietly(work: () -> Unit) = try {
    work()
} catch (_: IllegalArgumentException) {
}

/** Whoever is in two networks at once goes from one of them without going from the other. Android says which since 13. */
private fun nameOf(service: NsdServiceInfo) =
    if (Build.VERSION.SDK_INT >= 33) "${service.serviceName} ${service.network}" else service.serviceName

private fun describe(service: NsdServiceInfo): ServiceNotice {
    @Suppress("DEPRECATION")
    val addresses = if (Build.VERSION.SDK_INT >= 34) service.hostAddresses else listOfNotNull(service.host)
    return ServiceNotice(
        addresses = addresses.mapNotNull { it.hostAddress },
        port = service.port,
        texts = service.attributes.mapValues { (_, bytes) -> bytes?.toString(Charsets.UTF_8).orEmpty() },
    )
}
