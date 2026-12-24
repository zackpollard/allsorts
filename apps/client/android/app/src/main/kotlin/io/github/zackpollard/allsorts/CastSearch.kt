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

    /**
     * Those without an open question. Before Android 14 each can have only one, and one about a service that has just gone
     * stays open for good.
     */
    private val idle = ArrayDeque(listOfNotNull(finder))

    /** Each context has one of its own. */
    fun takeAsker(): NsdManager = idle.removeLastOrNull()
        ?: app.createPackageContext(app.packageName, 0).getSystemService(NsdManager::class.java)

    fun giveBack(asker: NsdManager) {
        idle += asker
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
    private val found = HashMap<String, NsdServiceInfo>()
    private val questions = HashSet<Question>()
    private val book = ServiceBook(::ask, ::later, tell)
    private var isOver = false

    init {
        lock?.acquire()
        begin()
    }

    fun end() {
        isOver = true
        quietly { services.finder?.stopServiceDiscovery(this) }
        questions.forEach { it.stop() }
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

    override fun onServiceFound(service: NsdServiceInfo) = onMain {
        val name = nameOf(service)
        found[name] = service
        book.find(name)
    }

    override fun onServiceLost(service: NsdServiceInfo) = onMain {
        val name = nameOf(service)
        found -= name
        book.lose(name)
    }

    override fun onDiscoveryStopped(type: String) = Unit

    override fun onStopDiscoveryFailed(type: String, code: Int) = Unit

    private fun ask(name: String) {
        val question = Question(name, services.takeAsker())
        questions += question
        quietly { question.ask(found.getValue(name)) }
    }

    private fun onMain(work: () -> Unit) = later(0, work)

    private fun later(delay: Long, work: () -> Unit) {
        main.postDelayed({
            if (!isOver) {
                work()
            }
        }, delay)
    }

    private inner class Question(private val name: String, private val asker: NsdManager) : NsdManager.ResolveListener {
        fun ask(service: NsdServiceInfo) = asker.resolveService(service, this)

        /** Before Android 14 nobody can take a question back. */
        fun stop() {
            if (Build.VERSION.SDK_INT >= 34) {
                quietly { asker.stopServiceResolution(this) }
            }
        }

        override fun onServiceResolved(service: NsdServiceInfo) = close(describe(service))

        override fun onResolveFailed(service: NsdServiceInfo, code: Int) = close(null)

        override fun onResolutionStopped(service: NsdServiceInfo) = close(null)

        private fun close(notice: ServiceNotice?) {
            main.post {
                services.giveBack(asker)
                questions -= this
                if (!isOver) {
                    book.answer(name, notice)
                }
            }
        }
    }
}

/** Android throws when what is to end has just done so by itself, and when a name that a stranger made up is none. */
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
