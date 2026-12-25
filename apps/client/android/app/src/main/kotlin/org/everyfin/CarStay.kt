package org.everyfin

/**
 * What a phone knows of the car on whose screen it shows the app. Android Auto does so while that is parked and takes the app out of
 * sight once it is not, but never says why. So that somebody sees the page is one half, and that the phone lies still is the other.
 *
 * A car that waits at a light is as still as a parked one. So the picture only comes by itself where the phone has not moved since the
 * app came there, and nothing has covered it. After that somebody has to [ask] for it.
 */
class CarStay {
    private var isThere = false
    private var isSeen = false
    private var isStill = false

    /** Whether nothing speaks against a parked car, or somebody has said that it is one. */
    private var isTrusted = false

    /** Whether it matters how the phone lies. */
    val isWatched get() = isThere && isSeen

    val state
        get() = when {
            !isThere -> CarState.AWAY
            !isSeen -> CarState.UNKNOWN
            !isStill -> CarState.MOVING
            !isTrusted -> CarState.STILL
            else -> CarState.PARKED
        }

    /** The page is on the screen of a car from now on. */
    fun arrive() {
        isThere = true
        isStill = false
        isTrusted = true
    }

    fun leave() {
        isThere = false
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

    /** Somebody who sees the page wants the picture. */
    fun ask() {
        isTrusted = isTrusted || state == CarState.STILL
    }
}
