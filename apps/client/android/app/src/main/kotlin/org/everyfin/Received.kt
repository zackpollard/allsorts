package org.everyfin

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener

/**
 * Counts what the player gets, and for how long something was coming in. Android counts too, but newer versions say the same
 * for a second before they look again, and then a line that is busy all the time seems to stop every other second.
 */
@OptIn(UnstableApi::class)
class Received(private val now: () -> Long) : TransferListener {
    private val lock = Any()
    private var count = 0L
    private var passedMs = 0L
    private var sinceMs = 0L

    /** How many are under way. Those that load look after themselves, on threads of their own. */
    private var open = 0

    val bytes get() = synchronized(lock) { count }
    val busyMs get() = synchronized(lock) { passedMs + if (open > 0) now() - sinceMs else 0 }

    fun begin() = synchronized(lock) {
        if (open++ == 0) {
            sinceMs = now()
        }
    }

    fun add(bytes: Int) = synchronized(lock) { count += bytes }

    fun end() = synchronized(lock) {
        if (--open == 0) {
            passedMs += now() - sinceMs
        }
    }

    // What this app hands out itself, or has on the disk, does not come over the line.
    private fun DataSpec.isOwn(isNetwork: Boolean) = !isNetwork || uri.host == OWN_HOST

    override fun onTransferInitializing(source: DataSource, spec: DataSpec, isNetwork: Boolean) = Unit

    /** Its first byte is there. Until then it was up to the server. */
    override fun onTransferStart(source: DataSource, spec: DataSpec, isNetwork: Boolean) = if (spec.isOwn(isNetwork)) Unit else begin()

    override fun onBytesTransferred(source: DataSource, spec: DataSpec, isNetwork: Boolean, bytes: Int) =
        if (spec.isOwn(isNetwork)) Unit else add(bytes)

    override fun onTransferEnd(source: DataSource, spec: DataSpec, isNetwork: Boolean) = if (spec.isOwn(isNetwork)) Unit else end()
}
