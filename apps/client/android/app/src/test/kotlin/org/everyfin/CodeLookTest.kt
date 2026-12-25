package org.everyfin

import java.util.Random
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

private const val WIDTH = 640
private const val HEIGHT = 480

/** Points of the picture for each square of the code, for somebody who stands three metres in front of a TV of 55 inches. */
private const val SQUARE = 4.0

/** So many points of the picture are as wide as they are far away. */
private const val FOCUS = 1500.0

/** Around a code, in squares. */
private const val MARGIN = 4

/** So many pictures come in the time that it takes to say "scan". */
private const val PICTURES = 6

class CodeLookTest {
    /** What a TV shows. `android_host_test.dart` sees to it that this is so. */
    private val shown = javaClass.getResource("/code.txt")!!.readText().trim().lines()
    private val rows = shown.drop(1)

    @Test
    fun `reads the code of a TV, however the phone is held`() {
        for (roll in listOf(0, 7, 90, 180, 270)) {
            assertEquals("$roll degrees", shown.first(), read { shoot(roll = roll) })
        }
    }

    @Test
    fun `reads it from the side of the couch, with the phone upright and lying`() {
        for (roll in listOf(0, 90)) {
            assertEquals("$roll degrees", shown.first(), read { shoot(side = 50, roll = roll, square = 5.0) })
        }
    }

    @Test
    fun `reads it in the dark`() {
        assertEquals(shown.first(), read { shoot(side = 20, light = 0.2) })
    }

    @Test
    fun `finds nothing where there is none, or not enough of one`() {
        assertNull(read { shoot(light = 0.0) })
        assertNull(read { shoot(square = 1.0) })
    }

    @Test
    fun `finds the code in lines that are longer than the picture is wide`() {
        val spare = 32
        val look = CodeLook()
        val pictures = List(PICTURES) {
            val picture = shoot()
            ByteArray((WIDTH + spare) * HEIGHT) { at ->
                val (x, y) = at % (WIDTH + spare) to at / (WIDTH + spare)
                if (x < WIDTH) picture[y * WIDTH + x] else 0
            }
        }

        assertEquals(shown.first(), pictures.firstNotNullOfOrNull { look.read(it, WIDTH + spare, WIDTH, HEIGHT) })
    }

    @Test
    fun `looks at the largest picture that does not take too long`() {
        assertEquals(1920 to 1080, sizeToRead(listOf(4000 to 3000, 640 to 480, 1920 to 1080, 1280 to 960)))
        assertEquals(2560 to 1440, sizeToRead(listOf(4000 to 3000, 2560 to 1440)))
    }

    @Test
    fun `shows what it looks at, and no more`() {
        assertEquals(1280 to 720, sizeToShow(listOf(4000 to 2250, 1440 to 1080, 1280 to 720, 640 to 360), 1920 to 1080))
        assertEquals(4000 to 3000, sizeToShow(listOf(4000 to 3000), 1920 to 1080))
    }

    @Test
    fun `comes closer as far as the camera can, and goes by the light in the middle`() {
        assertEquals(listOf(2f, 1.5f, 1f), listOf(8f, 1.5f, 1f).map(::zoomFor))
        assertEquals(listOf(1000, 750, 3000, 2250), middleOf(4000, 3000, 2f))
        assertEquals(listOf(1600, 1200, 2400, 1800), litPartOf(listOf(1000, 750, 3000, 2250)))
    }

    @Test
    fun `turns the picture as the phone is held`() {
        assertEquals(listOf(1, 0, 3, 2), (0..3).map { quartersFor(90, it) })
        assertEquals("a tablet that is made to lie", listOf(0, 3, 2, 1), (0..3).map { quartersFor(0, it) })
        assertEquals("a camera that was put in the other way", 3, quartersFor(270, 0))
    }

    private fun read(shoot: () -> ByteArray): String? {
        val look = CodeLook()
        return (1..PICTURES).firstNotNullOfOrNull { look.read(shoot(), WIDTH, WIDTH, HEIGHT) }
    }

    private val random = Random(5)

    /**
     * A picture of the code from [side] degrees beside it, with the phone turned by [roll]. A code is white where there is no
     * square, and the wall around it is dark. Has the blur of a hand and the noise of a small chip.
     */
    private fun shoot(side: Int = 0, roll: Int = 0, light: Double = 1.0, square: Double = SQUARE): ByteArray {
        val (sideCos, sideSin) = cos(Math.toRadians(side.toDouble())) to sin(Math.toRadians(side.toDouble()))
        val (rollCos, rollSin) = cos(Math.toRadians(roll.toDouble())) to sin(Math.toRadians(roll.toDouble()))
        val far = FOCUS / square
        val whole = rows.size + 2 * MARGIN
        val (moveX, moveY) = random.nextDouble() to random.nextDouble()

        fun seenAt(x: Double, y: Double): Double {
            val right = (x * rollCos + y * rollSin) / FOCUS
            val down = (-x * rollSin + y * rollCos) / FOCUS
            val along = right * far / (sideCos - right * sideSin)
            val column = along + whole / 2.0
            val row = down * (far + along * sideSin) + whole / 2.0
            if (column < 0 || row < 0 || column >= whole || row >= whole) {
                return 0.08
            }

            val isDark = rows.getOrNull(floor(row).toInt() - MARGIN)?.getOrNull(floor(column).toInt() - MARGIN) == '1'
            return if (isDark) 0.03 else 1.0
        }

        val parts = listOf(0.25, 0.75)
        val sharp = DoubleArray(WIDTH * HEIGHT) { at ->
            val (x, y) = at % WIDTH - WIDTH / 2 + moveX to at / WIDTH - HEIGHT / 2 + moveY
            parts.sumOf { partX -> parts.sumOf { partY -> seenAt(x + partX, y + partY) } } / (parts.size * parts.size)
        }
        val soft = blur(blur(sharp, 1), WIDTH)
        return ByteArray(WIDTH * HEIGHT) { at ->
            (soft[at] * light * 220 + 12 + random.nextGaussian() * 4).toInt().coerceIn(0, 255).toByte()
        }
    }

    /** Mixes each point with those that are one and two [step]s away. */
    private fun blur(picture: DoubleArray, step: Int): DoubleArray {
        val shares = (-2..2).map { exp(-it * it / 0.98) }
        return DoubleArray(picture.size) { at ->
            shares.withIndex().sumOf { (index, share) ->
                share * picture[(at + (index - 2) * step).coerceIn(picture.indices)]
            } / shares.sum()
        }
    }
}
