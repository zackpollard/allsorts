package org.everyfin

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/** Where Android Auto tells every app whether it shows something in a car, what it says then, and that it says something else now. */
private const val CONNECTION = "androidx.car.app.connection"
private const val CONNECTION_STATE = "CarConnectionState"
private const val CONNECTION_CHANGE = "androidx.car.app.connection.action.CAR_CONNECTION_UPDATED"
private const val NOT_CONNECTED = 0

/** Has Android Auto say whether there is a car, while [isOn]: at once, whenever that changes, and when somebody wants to [ask] again. */
class CarConnection(private val app: Context, private val onAnswer: (isThere: Boolean) -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private val changes = object : BroadcastReceiver() {
        override fun onReceive(context: Context, change: Intent) = ask()
    }

    /** One thread, so that the answers come in the order of the questions. */
    private var questions: ExecutorService? = null

    var isOn: Boolean
        get() = questions != null
        set(value) {
            if (value == isOn) {
                return
            }

            if (value) {
                questions = Executors.newSingleThreadExecutor()
                listen()
                ask()
            } else {
                app.unregisterReceiver(changes)
                questions?.shutdown()
                questions = null
            }
        }

    private fun listen() {
        val filter = IntentFilter(CONNECTION_CHANGE)
        if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(changes, filter, Context.RECEIVER_EXPORTED)
        } else {
            app.registerReceiver(changes, filter)
        }
    }

    fun ask() {
        val asked = questions ?: return
        asked.execute {
            val isThere = mayBeThere()
            main.post {
                if (asked === questions) {
                    onAnswer(isThere)
                }
            }
        }
    }

    /** Only a clear answer that there is no car counts as one, and that Android Auto is not on this phone. */
    private fun mayBeThere(): Boolean {
        app.packageManager.resolveContentProvider(CONNECTION, 0) ?: return false

        return try {
            app.contentResolver.query(Uri.parse("content://$CONNECTION"), arrayOf(CONNECTION_STATE), null, null, null)
                ?.use { if (it.moveToFirst()) it.getInt(0) else null } != NOT_CONNECTED
        } catch (_: RuntimeException) {
            true
        }
    }
}
