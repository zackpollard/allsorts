package io.github.zackpollard.allsorts

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger

/** What there is only on a device that people hold. A TV is not even asked for it. */
class Hand(app: Context, front: Front, messenger: BinaryMessenger) {
    private val surroundings = Surroundings(app, front, messenger)

    /** A page has come or gone. */
    fun onPage() = surroundings.tell()

    fun close() = surroundings.close()
}
