package org.everyfin

/**
 * What a phone knows of the car on whose screen it shows the app. Android Auto does so while that is parked and takes the app out of
 * sight once it is not, but never says why. So that somebody sees the page is one half, and that the phone lies still is the other.
 *
 * A car that waits at a light is as still as a parked one. So the picture only comes by itself where the phone has not moved since the
 * app came there, and nothing has covered it. After that somebody has to [ask] for it.
 *
 * Android Auto can also end the screen while the car is there. Then the sound goes on, and a page that lands on the phone by that
 * shows no picture either before somebody asks. Only when Android Auto says that there is no car any more, that is over.
 */
class CarStay {
    /** Whether the page is on another screen than that of the phone, or was when that ended. */
    private var isElsewhere = false

    /** Whether that screen is no more. */
    private var isGone = false

    /** What Android Auto says. Any other screen counts as that of a car until it has said that it has none. */
    private var isConnected: Boolean? = null
    private var wasInCar = false
    private var isStill = false

    /** Whether nothing speaks against a parked car, or somebody has said that it is one. */
    private var isTrusted = false

    var isSeen = false
        private set

    val state
        get() = when {
            !isElsewhere -> CarState.AWAY
            isConnected == false -> if (wasInCar) CarState.GONE else CarState.AWAY
            !isSeen -> CarState.UNKNOWN
            isGone -> CarState.STILL
            !isStill -> CarState.MOVING
            !isTrusted -> CarState.STILL
            else -> CarState.PARKED
        }

    /** Whether it matters how the phone lies. */
    val isWatched get() = state.isInCar && isSeen && !isGone

    /** Whether it matters what Android Auto says, and what becomes of the screen. */
    val isOpen get() = isElsewhere && !(isGone && isConnected == false)

    /** The page is on another screen than before, and on that of the phone if it [isHome]. */
    fun arrive(isHome: Boolean) {
        val wasInCar = state.isInCar
        if (isHome && isGone && wasInCar) {
            return
        }

        isElsewhere = !isHome
        isGone = false
        isConnected = null
        this.wasInCar = false
        isStill = false
        isTrusted = !wasInCar
    }

    /** The screen that the page is on has ended. Android may only say so once the page is on the phone. */
    fun lose() {
        isGone = true
        wasInCar = wasInCar || isConnected != false
    }

    fun hear(isConnected: Boolean) {
        if (isConnected) {
            wasInCar = true
            isTrusted = isTrusted && this.isConnected != false
        }
        this.isConnected = isConnected
    }

    /** Nobody knows where the car goes while the page is covered. */
    fun see(isSeen: Boolean) {
        this.isSeen = isSeen
        if (!isSeen) {
            isStill = false
            isTrusted = false
        }
    }

    /** The phone lies still from now on, or no longer. */
    fun feel(isStill: Boolean, hasMoved: Boolean) {
        this.isStill = isStill
        if (hasMoved) {
            isTrusted = false
        }
    }

    /** Somebody who sees the page wants the picture. On the phone that ends all of this. */
    fun ask() {
        if (state == CarState.STILL) {
            isElsewhere = !isGone
            isTrusted = true
        }
    }
}
