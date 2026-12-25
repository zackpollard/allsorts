package org.everyfin

/** What is known of the car on whose screen the app is. Dart has the same words in `CarState`, and says what they mean. */
enum class CarState {
    AWAY,
    GONE,
    UNKNOWN,
    PARKED,
    DRIVING,
    MOVING,
    STILL,
    ;

    val word = name.lowercase()

    /** Whether the app is on the screen of a car. */
    val isInCar get() = this != AWAY && this != GONE

    /** Whether anybody may see a picture that moves. As long as nobody knows, there is none. */
    val maySee get() = !isInCar || this == PARKED
}

/** Who finds that out. */
interface CarNews {
    /** Dart gets this and every change of it. */
    val state: CarState

    /** Whether the page is over when the car is gone, though nobody has put the app away. */
    val takesPage get() = false

    /** Somebody sees the page from now on, or something covers it. */
    fun onSight(isSeen: Boolean)

    /** The page may be on another screen by now. */
    fun onChange() = Unit

    fun close()
}
