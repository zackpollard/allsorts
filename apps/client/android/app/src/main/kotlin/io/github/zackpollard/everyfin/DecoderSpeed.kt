package io.github.zackpollard.everyfin

private val RATES = listOf(120, 60, 50, 30, 24)

/** Every processor keeps up with a DVD. For anything larger Android has to say so. */
private const val SMALL_WIDTH = 720

/**
 * How many pictures of one size a decoder decodes a second, by what Android says of it. 0 for none. A processor [takes]
 * everything, and says apart from that how many it [manages].
 *
 * Makers write down speeds for sizes that the same decoder does not take, and Android throws when it is asked about one of
 * those. Then it is this one size that cannot be decoded, and nothing is said of any other.
 */
fun findRate(width: Int, isChip: Boolean, takes: (rate: Int) -> Boolean, manages: () -> Double?) = runCatching {
    val fastest = RATES.firstOrNull(takes) ?: return@runCatching 0
    if (isChip || width <= SMALL_WIDTH) {
        return@runCatching fastest
    }

    val managed = manages() ?: 0.0
    RATES.firstOrNull { it <= minOf(managed, fastest.toDouble()) } ?: 0
}.getOrDefault(0)

/** Whether a decoder has the largest of its [sizes], which are width, height and rate, just as fast with its sides swapped. */
fun isUprightShown(sizes: List<Triple<Int, Int, Int>>, rateOf: (width: Int, height: Int) -> Int): Boolean {
    val (width, height, rate) = sizes.firstOrNull { it.third > 0 } ?: return false
    return rateOf(height, width) >= rate
}
