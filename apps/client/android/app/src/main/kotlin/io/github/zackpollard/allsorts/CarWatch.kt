package io.github.zackpollard.allsorts

import android.car.Car
import android.car.drivingstate.CarUxRestrictions
import android.car.drivingstate.CarUxRestrictionsManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Whether the app is on the own screen of a car. A car that a phone is connected to shows the lists of the phone, and no page. */
fun isInCar(app: Context) = app.packageManager.hasSystemFeature(PackageManager.FEATURE_AUTOMOTIVE)

/** Older cars tell apps in another way, that no one here could try. Of them nobody knows. */
private val canAsk get() = Build.VERSION.SDK_INT >= 30

private const val UNKNOWN = "unknown"
private const val PARKED = "parked"

/** The car wants only what is made for driving on its screen while it drives. Null as long as it has not said. */
fun readCar(isRestricted: Boolean?) = when (isRestricted) {
    null -> UNKNOWN
    true -> "driving"
    false -> PARKED
}

/**
 * Whether the car is parked. It says so itself, in what it allows on its screen: Google wants no app to work that out from the
 * gear or the speed. As long as nobody knows, there is no picture. [onChange] hears of it before Dart does. The names are those
 * of `android_car.dart`.
 */
class CarWatch(private val app: Context, messenger: BinaryMessenger, private val onChange: (isParked: Boolean) -> Unit) {
    private val channel = MethodChannel(messenger, "client/car")
    private var state = UNKNOWN
    private var car: Car? = null
    private var restrictions: CarUxRestrictionsManager? = null

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "describe") result.success(state) else result.notImplemented()
        }
        onChange(false)
        if (canAsk) {
            connect()
        }
    }

    /** The service of the car can end and come back, and until then nobody knows. */
    @RequiresApi(30)
    private fun connect() {
        Car.createCar(app, null, Car.CAR_WAIT_TIMEOUT_DO_NOT_WAIT) { car, isReady ->
            this.car = car
            // Asked for by its class it is there from Android 14 on only.
            restrictions =
                if (isReady) car.getCarManager(Car.CAR_UX_RESTRICTION_SERVICE) as? CarUxRestrictionsManager else null
            restrictions?.registerListener(::hear)
            look()
        }
    }

    /** Asks once more: a page can hear that something covers it before the news of why has come. */
    fun look() = hear(restrictions?.currentCarUxRestrictions)

    private fun hear(now: CarUxRestrictions?) {
        val next = readCar(now?.isRequiresDistractionOptimization)
        if (next == state) {
            return
        }

        state = next
        onChange(next == PARKED)
        channel.invokeMethod("change", next)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        restrictions?.unregisterListener()
        car?.disconnect()
    }
}
