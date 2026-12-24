package io.github.zackpollard.allsorts

import android.app.Activity
import android.os.Build
import android.view.Display

/** The kinds of HDR by the names that Jellyfin has for them. */
private val HDR_NAMES = mapOf(
    Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION to "DOVI",
    Display.HdrCapabilities.HDR_TYPE_HDR10 to "HDR10",
    Display.HdrCapabilities.HDR_TYPE_HLG to "HLG",
    Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS to "HDR10Plus",
)

/** The one that the app is on. */
@Suppress("DEPRECATION")
val Activity.screen: Display get() = windowManager.defaultDisplay

/** The kinds of HDR that this shows right now. A TV can have fewer of them at some sizes and rates. */
@Suppress("DEPRECATION")
fun Display.findHdr(): List<String> {
    val types = if (Build.VERSION.SDK_INT >= 34) mode.supportedHdrTypes else hdrCapabilities?.supportedHdrTypes
    return types.orEmpty().toList().mapNotNull(HDR_NAMES::get)
}

fun Display.Mode.toScreenMode() = ScreenMode(modeId, physicalWidth, physicalHeight, refreshRate)

fun Display.findModes() = supportedModes.map { it.toScreenMode() }

private fun IntArray?.orEmpty() = this ?: IntArray(0)
