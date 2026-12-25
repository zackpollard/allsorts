package io.github.zackpollard.everyfin

import android.content.pm.PackageInstaller
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class InstallerTest {
    @Test
    fun `leaves new versions to the shop that the app is from`() {
        for (shop in listOf("com.android.vending", "com.amazon.venezia", "org.fdroid.fdroid")) {
            assertTrue(shop, isShop(shop))
        }
        // Nobody, a computer with a cable, a program that fetches files, and the version before this one.
        for (other in listOf(null, "com.android.shell", "com.esaba.downloader", "io.github.zackpollard.everyfin")) {
            assertFalse("$other", isShop(other))
        }
    }

    @Test
    fun `says what is in the way of a new version`() {
        val problems = mapOf(
            PackageInstaller.STATUS_FAILURE to "failed",
            PackageInstaller.STATUS_FAILURE_BLOCKED to "failed",
            PackageInstaller.STATUS_FAILURE_ABORTED to "declined",
            PackageInstaller.STATUS_FAILURE_INVALID to "wrongFile",
            PackageInstaller.STATUS_FAILURE_CONFLICT to "otherKey",
            PackageInstaller.STATUS_FAILURE_STORAGE to "noRoom",
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE to "tooOld",
            // Nobody could be asked.
            PackageInstaller.STATUS_PENDING_USER_ACTION to "failed",
        )

        assertEquals(problems, problems.mapValues { (status, _) -> problemOf(status) })
    }
}
