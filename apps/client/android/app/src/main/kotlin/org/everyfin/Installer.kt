package org.everyfin

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageInstaller.SessionParams
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.security.MessageDigest

/** They see to new versions of what they have installed. Android 13 and newer know by themselves what a shop is. */
private val SHOPS = setOf(
    "com.android.vending",
    "com.amazon.venezia",
    "com.sec.android.app.samsungapps",
    "org.fdroid.fdroid",
)

/** How long after it was fetched a new version still counts as one that somebody is waiting for. */
private const val AWAITED_MS = 15 * 60 * 1000L

private fun findNewVersion(context: Context) = File(context.cacheDir, "new_version.apk")

fun isShop(installer: String?) = installer in SHOPS

/** By the names of `InstallProblem` in Dart. */
fun problemOf(status: Int) = when (status) {
    PackageInstaller.STATUS_FAILURE_ABORTED -> "declined"
    PackageInstaller.STATUS_FAILURE_STORAGE -> "noRoom"
    PackageInstaller.STATUS_FAILURE_INVALID -> "wrongFile"
    PackageInstaller.STATUS_FAILURE_CONFLICT -> "otherKey"
    PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "tooOld"
    else -> "failed"
}

/** Puts the version that Dart has fetched in the place of this one. All of it is for a thread of its own. */
class Installer(private val app: Context, private val front: Front, messenger: BinaryMessenger) {
    private val packages = app.packageManager
    private val sessions = packages.packageInstaller
    private val file = findNewVersion(app)

    init {
        val aside = messenger.makeBackgroundTaskQueue()
        MethodChannel(messenger, "client/installer", StandardMethodCodec.INSTANCE, aside).setMethodCallHandler { call, result ->
            when (call.method) {
                "findFile" -> result.success(if (isOnItsOwn()) file.path else null)
                "isPermitted" -> result.success(isPermitted())
                "findPermitPlace" -> result.success(findPermitPlace())
                "openPermitPage" -> result.success(openPermitPage())
                "getRoom" -> result.success(app.cacheDir.usableSpace)
                "inspect" -> result.success(inspect())
                "install" -> install(result)
                "callBack" -> {
                    callBack()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        InstallReceiver.onAnswer = null
    }

    private fun isOnItsOwn() = !app.isForDevelopment && !isFromShop() && !isForCarScreen()

    /** The file that everybody gets has no door for the screen of a car, and would take away the one that is here. */
    private fun isForCarScreen(): Boolean {
        val door = Intent(Intent.ACTION_MAIN).addCategory("android.intent.category.CAR_LAUNCHER").setPackage(app.packageName)
        return packages.queryIntentActivities(door, 0).isNotEmpty()
    }

    private fun isFromShop(): Boolean {
        if (Build.VERSION.SDK_INT < 30) {
            @Suppress("DEPRECATION")
            return isShop(packages.getInstallerPackageName(app.packageName))
        }

        val source = packages.getInstallSourceInfo(app.packageName)
        val isStore = Build.VERSION.SDK_INT >= 33 && source.packageSource == PackageInstaller.PACKAGE_SOURCE_STORE
        return isStore || isShop(source.installingPackageName)
    }

    private fun isPermitted() = if (Build.VERSION.SDK_INT >= 26) {
        packages.canRequestPackageInstalls()
    } else {
        @Suppress("DEPRECATION")
        Settings.Secure.getInt(app.contentResolver, Settings.Secure.INSTALL_NON_MARKET_APPS, 0) == 1
    }

    private val isFireTv get() = packages.hasSystemFeature("amazon.hardware.fire_tv")

    /** By the names of `PermitPlace` in Dart. */
    private fun findPermitPlace() = when {
        Build.VERSION.SDK_INT < 26 -> "everyApp"
        isFireTv -> "fireTv"
        packages.hasSystemFeature(PackageManager.FEATURE_LEANBACK) -> "list"
        else -> "ownPage"
    }

    /** The first page that this device has, from the one that is meant to the way to it. */
    private fun openPermitPage() = listOfNotNull(
        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.fromParts("package", app.packageName, null)),
        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES),
        if (isFireTv) Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS) else null,
        Intent(Settings.ACTION_SECURITY_SETTINGS),
        Intent(Settings.ACTION_SETTINGS),
    ).any(front::open)

    /** The newer way to ask for signatures leaves those of a file out on some versions of Android. */
    @Suppress("DEPRECATION")
    private fun inspect(): Map<String, Any> {
        val own = packages.getPackageInfo(app.packageName, PackageManager.GET_SIGNATURES)
        val found: PackageInfo? = packages.getPackageArchiveInfo(file.path, PackageManager.GET_SIGNATURES)
        val minSdk = found?.applicationInfo?.minSdkVersion ?: Int.MAX_VALUE
        return mapOf(
            "sha256" to findSum(),
            "version" to found?.versionName.orEmpty(),
            "isThisApp" to (found?.packageName == own.packageName),
            "hasOwnKey" to (found?.signatures?.toSet() == own.signatures?.toSet()),
            "fitsSystem" to (minSdk <= Build.VERSION.SDK_INT),
        )
    }

    private fun findSum(): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val block = ByteArray(1 shl 16)
            generateSequence { input.read(block).takeIf { it >= 0 } }.forEach { digest.update(block, 0, it) }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    /** Whoever wants a new version has said so, and Android 12 and newer need not ask them again. Others always do. */
    private fun install(result: MethodChannel.Result) {
        callBack()
        val wish = SessionParams(SessionParams.MODE_FULL_INSTALL)
        wish.setAppPackageName(app.packageName)
        wish.setSize(file.length())
        if (Build.VERSION.SDK_INT >= 31) {
            wish.setRequireUserAction(SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = sessions.createSession(wish)
        InstallReceiver.onAnswer = { answer -> if (answer.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, 0) == id) hear(answer, result) }
        sessions.openSession(id).use { session ->
            session.openWrite(file.name, 0, file.length()).use { output ->
                file.inputStream().use { it.copyTo(output) }
                session.fsync(output)
            }
            session.commit(InstallReceiver.newAnswer(app, id).intentSender)
        }
    }

    private fun hear(answer: Intent, result: MethodChannel.Result) {
        val status = answer.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        @Suppress("DEPRECATION")
        val question = answer.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION && question != null && front.open(question)) {
            return
        }

        InstallReceiver.onAnswer = null
        result.success(problemOf(status))
    }

    private fun callBack() = sessions.mySessions.forEach { sessions.abandonSession(it.sessionId) }
}

/** Hears from the system what became of a new version. Nobody else can tell it anything. */
class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) reopen(context) else onAnswer?.invoke(intent)
    }

    /**
     * This is the new version, and somebody is waiting for it. Android 10 and newer let nothing open by itself, and say
     * nothing about it.
     */
    private fun reopen(context: Context) {
        val age = System.currentTimeMillis() - findNewVersion(context).lastModified()
        if (age in 0..AWAITED_MS) {
            // By the door that is on the home screen, or the system would take it for another page than the one from there.
            context.packageManager.getLaunchIntentForPackage(context.packageName)?.let(context::startActivity)
        }
    }

    companion object {
        @Volatile
        var onAnswer: ((Intent) -> Unit)? = null

        /** The system writes into it how things stand, for which it has to be changeable. */
        fun newAnswer(context: Context, id: Int): PendingIntent {
            val changeable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            val address = Intent(context, InstallReceiver::class.java)
            return PendingIntent.getBroadcast(context, id, address, PendingIntent.FLAG_UPDATE_CURRENT or changeable)
        }
    }
}
