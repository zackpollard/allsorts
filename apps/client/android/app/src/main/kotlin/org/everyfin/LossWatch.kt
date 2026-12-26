package org.everyfin

/** The sound is gone for a moment whenever the device changes where it goes. */
private const val COMEBACK_MS = 3_000L

/** What is missing from a video. It [mayComeBack] when that is up to a receiver, and not to the file. */
data class Loss(val reason: String, val mayComeBack: Boolean = false, val isAboutFile: Boolean = true)

/** Only [REFUSE] is about the file itself. */
enum class Verdict { WHOLE, WAIT, FAIL, REFUSE }

/** Tells how long to wait for what is missing. */
class LossWatch {
    private var since: Long? = null
    var isWaiting = false
        private set

    /**
     * [isBegun] once the video plays: whatever is missing from then on was there before. While the screen is busy changing
     * its rate, nothing can come back.
     */
    fun judge(now: Long, loss: Loss?, isBegun: Boolean, isScreenBusy: Boolean): Verdict {
        val verdict = when {
            loss == null -> Verdict.WHOLE
            !isBegun && !loss.mayComeBack -> if (loss.isAboutFile) Verdict.REFUSE else Verdict.FAIL
            now - (since ?: now) >= COMEBACK_MS -> Verdict.FAIL
            else -> Verdict.WAIT
        }
        isWaiting = verdict == Verdict.WAIT
        since = if (isWaiting && !isScreenBusy) since ?: now else null
        return verdict
    }
}
