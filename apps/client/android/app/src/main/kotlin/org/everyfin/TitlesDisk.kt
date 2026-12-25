package org.everyfin

import android.app.usage.StorageStatsManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.os.storage.StorageManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

/** Where titles can be kept, and how much room there is. Beside the page, because a disk may take its time. */
class TitlesDisk(private val app: Context, messenger: BinaryMessenger, private val onChange: () -> Unit) {
    private val storage = app.getSystemService(StorageManager::class.java)
    private val cards = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = onChange()
    }

    init {
        val queue = messenger.makeBackgroundTaskQueue()
        MethodChannel(messenger, "client/disk", StandardMethodCodec.INSTANCE, queue).setMethodCallHandler { call, result ->
            when (call.method) {
                "places" -> result.success(listOf(findOwn()) + findCards())
                "room" -> result.success(findRoom(call.arguments()!!))
                else -> result.notImplemented()
            }
        }
        val changes = IntentFilter().apply {
            addAction(Intent.ACTION_MEDIA_MOUNTED)
            addAction(Intent.ACTION_MEDIA_UNMOUNTED)
            addAction(Intent.ACTION_MEDIA_REMOVED)
            addAction(Intent.ACTION_MEDIA_BAD_REMOVAL)
            addDataScheme("file")
        }
        app.registerReceiver(cards, changes)
    }

    fun close() = app.unregisterReceiver(cards)

    private fun findOwn(): Map<String, Any?> {
        val disk = StatFs(app.filesDir.path)
        // What the phone was sold with, as its settings say it, and not without what the system takes.
        val total = if (Build.VERSION.SDK_INT >= 26) {
            app.getSystemService(StorageStatsManager::class.java).getTotalBytes(StorageManager.UUID_DEFAULT)
        } else {
            disk.totalBytes
        }
        return mapOf(
            "id" to "",
            "path" to File(app.filesDir, FOLDER).path,
            "free" to disk.availableBytes,
            "total" to total,
            "isCard" to false,
        )
    }

    /** The first folder is one of the phone itself. That of a card that is not there is null, or was a moment ago. */
    private fun findCards() = app.getExternalFilesDirs(null).filterNotNull().mapNotNull { folder ->
        val volume = askDevice { storage.getStorageVolume(folder) }
        if (volume?.uuid == null || !volume.isRemovable || Environment.getExternalStorageState(folder) != Environment.MEDIA_MOUNTED) {
            return@mapNotNull null
        }

        val disk = askDevice { StatFs(folder.path) } ?: return@mapNotNull null
        mapOf(
            "id" to volume.uuid,
            "path" to File(folder, FOLDER).path,
            "free" to disk.availableBytes,
            "total" to disk.totalBytes,
            "isCard" to true,
            "name" to volume.getDescription(app),
        )
    }

    /** Null where there is nothing any more. The folder itself may only come with the first file. */
    private fun findRoom(path: String) = File(path).parentFile?.takeIf(File::exists)?.let { askDevice { StatFs(it.path) } }?.availableBytes

    private companion object {
        const val FOLDER = "titles"
    }
}
