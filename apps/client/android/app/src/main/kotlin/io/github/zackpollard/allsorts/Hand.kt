package io.github.zackpollard.allsorts

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger

/** What there is only on a device that people hold. A TV is not even asked for it. */
class Hand(app: Context, private val front: Front, messenger: BinaryMessenger) {
    private val surroundings = Surroundings(app, front, messenger)
    private val screen = ScreenCare(app, front, messenger)

    /** A page has come or gone. */
    fun onPage() = surroundings.tell()

    /** Turned, folded, or in a window by now. */
    fun onChange() {
        front.renew()
        screen.tell()
    }

    /** Below Android 11, Flutter has just put the bars back to how it knows them. */
    fun onResume() = front.renew()

    fun close() = surroundings.close()
}
