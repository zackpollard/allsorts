package io.github.zackpollard.allsorts

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.media.session.MediaSessionManager
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.Executors

/** A car waits no longer than this, and a pipe that nobody fills would stay open. */
private const val PICTURE_LIMIT_MS = 10_000L

/** What Dart calls a picture, see `media_tree_host.dart`. So it is no way to any file, nor to another server. */
private val NAME = Regex("""[0-9A-Za-z-]+(\.[0-9A-Za-z]+)+""")

/** Whether [path] is the name of a picture, and nothing more than that. */
fun isPicture(path: List<String>) = path.size == 1 && NAME.matches(path.single())

/**
 * The pictures in the lists, for a car: it takes none that lies on a server. They come from Dart, which has them on the disk or gets
 * them. Only who may also steer the music gets any, and nobody can begin the app with this.
 */
class Pictures : ContentProvider() {
    private val main = Handler(Looper.getMainLooper())

    /** Whoever reads slowly holds up nobody else. */
    private val writers = Executors.newCachedThreadPool()

    override fun onCreate() = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r" || !isPicture(uri.pathSegments) || !mayLook()) {
            throw FileNotFoundException("No such picture")
        }

        // Android has few threads for those who ask from outside, and the lists need them too. So nobody waits here.
        val (reader, writer) = ParcelFileDescriptor.createReliablePipe()
        val name = uri.pathSegments.single()
        main.post {
            var isAnswered = false
            val answer = { picture: ByteArray? ->
                if (!isAnswered) {
                    isAnswered = true
                    writers.execute { fill(writer, picture) }
                }
            }
            Outside.of(context!!).loadPicture(name, answer)
            main.postDelayed({ answer(null) }, PICTURE_LIMIT_MS)
        }
        return reader
    }

    private fun fill(writer: ParcelFileDescriptor, picture: ByteArray?) {
        if (picture == null) {
            return writer.closeWithError("No such picture")
        }

        try {
            ParcelFileDescriptor.AutoCloseOutputStream(writer).use { it.write(picture) }
        } catch (_: IOException) {
            // Somebody has scrolled on.
        }
    }

    private fun mayLook(): Boolean {
        val uid = Binder.getCallingUid()
        if (uid == Process.myUid()) {
            return true
        }

        // Android has made sure that this is its name.
        val name = callingPackage ?: return false
        return mayComeIn(isTrusted(name, uid), isCar(context!!, name), name, Build.VERSION.SDK_INT)
    }

    /** Before Android 9 it cannot be asked, and no car needs a picture. */
    private fun isTrusted(name: String, uid: Int) = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
        context!!.getSystemService(MediaSessionManager::class.java)
            .isTrustedForMediaControl(MediaSessionManager.RemoteUserInfo(name, Binder.getCallingPid(), uid))

    override fun getType(uri: Uri) = "image/*"

    override fun query(uri: Uri, columns: Array<String>?, where: String?, values: Array<String>?, order: String?) = null

    override fun insert(uri: Uri, values: ContentValues?) = null

    override fun update(uri: Uri, values: ContentValues?, where: String?, whereValues: Array<String>?) = 0

    override fun delete(uri: Uri, where: String?, values: Array<String>?) = 0

    companion object {
        /** Where the picture is that Dart calls [name]. */
        fun find(app: Context, name: String): Uri = Uri.Builder().scheme("content").authority("${app.packageName}.pictures").appendPath(name).build()
    }
}
