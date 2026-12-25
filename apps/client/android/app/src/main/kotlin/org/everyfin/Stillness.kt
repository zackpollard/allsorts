package org.everyfin

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import kotlin.math.sqrt

/** All that a phone feels in this time is taken together: that levels out an engine that idles, and leaves what a road does. */
private const val STEP_NS = 200_000_000L
private const val STEP = 0.2f

/** How many pulls a second. Android asks for a permission only from 200 on. */
private const val PULL_US = 20_000

/** After this long without a word from the sensor nobody knows anything. Some phones have a switch for all of them. */
private const val SILENCE_MS = 1_000L

/**
 * The phone lies still when all of 8 s is this near to its middle, in m/s². In 26 hours of phones on the road that others have
 * recorded, none was that smooth while the car went faster than a walk. One that waited at a light often was. See docs/design.md.
 */
private const val STILL = 0.08f
private const val STILL_STEPS = 40

/** From this speed on, in m/s, it has set off. What people do in a parked car goes to and fro, and adds up to nothing. */
private const val SET_OFF = 0.4f

/** What is as old as this counts for a third only, in steps. Else what a sensor is off by would add up as well. */
private const val FORGET_STEPS = 20

/** It is also shaken when more than half of the last 3 s is this far from how it lay. */
private const val SHAKEN = 0.15f
private const val SHAKEN_STEPS = 15

/** So slowly the rest itself follows, because a sensor changes as it gets warm. In steps. */
private const val FOLLOW_STEPS = 100

/** What pulls at the phone, in m/s². The earth always does. */
data class Pull(val x: Float, val y: Float, val z: Float) {
    val size get() = sqrt(x * x + y * y + z * z)

    operator fun plus(other: Pull) = Pull(x + other.x, y + other.y, z + other.z)

    operator fun minus(other: Pull) = Pull(x - other.x, y - other.y, z - other.z)

    operator fun times(share: Float) = Pull(x * share, y * share, z * share)
}

private val NOTHING = Pull(0f, 0f, 0f)

/**
 * Tells from the pulls on a phone whether it lies still in something that stands. No car sets off without pushing what is in it, and
 * no road is without bumps. It cannot tell a car that waits at a light from a parked one, nor a hand that takes the phone from a
 * car that sets off.
 */
class Stillness {
    private val steps = ArrayDeque<Pull>()
    private val isFar = ArrayDeque<Boolean>()
    private var rest: Pull? = null
    private var speed = NOTHING

    private var beganNs = 0L
    private var lastNs = 0L
    private var sum = NOTHING
    private var count = 0

    val isStill get() = rest != null

    /** Whether it was not still at some time since the start, or nobody knows. A start is what comes before the first eight seconds. */
    var hasMoved = false
        private set

    fun feel(pull: Pull, atNs: Long) {
        if (atNs - lastNs > SILENCE_MS * 1_000_000) {
            forget()
        }
        if (count > 0 && atNs - beganNs >= STEP_NS) {
            take(sum * (1f / count))
            sum = NOTHING
            count = 0
        }
        if (count == 0) {
            beganNs = atNs
        }
        lastNs = atNs
        sum += pull
        count++
    }

    fun forget() {
        wake()
        sum = NOTHING
        count = 0
    }

    private fun wake() {
        hasMoved = hasMoved || isStill || steps.isNotEmpty()
        rest = null
        steps.clear()
        isFar.clear()
        speed = NOTHING
    }

    private fun take(step: Pull) {
        when (val rest = rest) {
            null -> settle(step)
            else -> compare(step, rest)
        }
    }

    private fun settle(step: Pull) {
        steps += step
        if (steps.size < STILL_STEPS) {
            return
        }

        val middle = steps.reduce(Pull::plus) * (1f / steps.size)
        if (steps.all { (it - middle).size < STILL }) {
            rest = middle
        } else {
            hasMoved = true
        }
        steps.removeFirst()
    }

    private fun compare(step: Pull, rest: Pull) {
        val off = step - rest
        speed = speed * (1 - 1f / FORGET_STEPS) + off * STEP
        isFar += off.size > SHAKEN
        if (isFar.size > SHAKEN_STEPS) {
            isFar.removeFirst()
        }
        when {
            speed.size > SET_OFF || isFar.count { it } > SHAKEN_STEPS / 2 -> wake()
            off.size < STILL -> this.rest = rest + off * (1f / FOLLOW_STEPS)
        }
    }
}

/** Asks the phone itself while [isOn], and says when that is still or no longer. Each time begins anew. It needs no permission. */
class StillnessWatch(app: Context, private val onChange: () -> Unit) : SensorEventListener {
    private val main = Handler(Looper.getMainLooper())
    private var stillness = Stillness()
    private val silence = Runnable { change { stillness.forget() } }

    /** The screen of a car can count as a device of its own, with other sensors or none, and Android then has all of the app ask that. */
    private val sensors by lazy {
        val phone = if (Build.VERSION.SDK_INT >= 34) app.createDeviceContext(Context.DEVICE_ID_DEFAULT) else app
        phone.getSystemService(SensorManager::class.java)
    }

    val isStill get() = stillness.isStill
    val hasMoved get() = stillness.hasMoved

    var isOn = false
        set(value) {
            if (value == field) {
                return
            }

            field = value
            stillness = Stillness()
            main.removeCallbacks(silence)
            if (value) {
                // A phone without one is never still.
                sensors.registerListener(this, sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER), PULL_US, main)
            } else {
                sensors.unregisterListener(this)
            }
        }

    override fun onSensorChanged(event: SensorEvent) {
        val (x, y, z) = event.values
        change { stillness.feel(Pull(x, y, z), event.timestamp) }
        main.removeCallbacks(silence)
        main.postDelayed(silence, SILENCE_MS)
    }

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit

    private fun change(how: () -> Unit) {
        val before = isStill
        how()
        if (isStill != before) {
            onChange()
        }
    }
}
