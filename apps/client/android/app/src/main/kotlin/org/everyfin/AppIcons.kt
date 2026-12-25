package org.everyfin

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
import android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DISABLED
import android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED

/**
 * The icons that the home screen can have, by the names of `AppIcon` in Dart. The manifest has a door to the app for each, and
 * one of them is open. The system keeps which one, so it is asked each time.
 */
class AppIcons(private val app: Context, private val front: Front) {
    private val packages = app.packageManager

    fun find() = findDoors().entries.first { it.value }.key.substringAfterLast('.')

    /** The new door opens before the old one closes, so that there is never none. */
    fun show(icon: String) {
        val doors = findDoors()
        val door = doors.keys.first { it.substringAfterLast('.') == icon }
        change(door, COMPONENT_ENABLED_STATE_ENABLED)
        reopen(door)
        (doors.keys - door).filter(doors::getValue).forEach { change(it, COMPONENT_ENABLED_STATE_DISABLED) }
    }

    /**
     * Android takes a page away together with the door that it came by. So another one takes its place beforehand, by the new
     * door, and the app in it goes on.
     */
    private fun reopen(door: String) {
        val page = front.page ?: return
        page.finishAndRemoveTask()
        page.startActivity(Intent.makeMainActivity(ComponentName(app, door)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Without the last word, the system would end the app for it. */
    private fun change(door: String, state: Int) =
        packages.setComponentEnabledSetting(ComponentName(app, door), state, PackageManager.DONT_KILL_APP)

    /** Whether each of them is open. */
    @Suppress("DEPRECATION")
    private fun findDoors() = packages
        .getPackageInfo(app.packageName, PackageManager.GET_ACTIVITIES or PackageManager.MATCH_DISABLED_COMPONENTS)
        .activities.orEmpty()
        .filter { it.targetActivity == MainActivity::class.java.name }
        .associate { it.name to isOpen(it) }

    private fun isOpen(door: ActivityInfo) = when (val state = packages.getComponentEnabledSetting(ComponentName(app, door.name))) {
        COMPONENT_ENABLED_STATE_DEFAULT -> door.enabled
        else -> state == COMPONENT_ENABLED_STATE_ENABLED
    }
}
