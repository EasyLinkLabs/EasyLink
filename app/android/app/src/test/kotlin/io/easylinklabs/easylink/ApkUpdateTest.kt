package io.easylinklabs.easylink

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ApkUpdateTest {
    @get:Rule val temp = TemporaryFolder()

    private val current = ApkIdentity("io.easylinklabs.easylink", "0.7.0", 15, "cert-A")
    private val next = current.copy(versionName = "0.8.0", versionCode = 16)

    @Test fun allowsNewerMatchingPackageAndOnlyThatPackage() {
        assertNull(apkRejection(current, next, "0.8.0"))
        assertEquals("invalid", apkRejection(current, next.copy(packageName = "other"), "0.8.0"))
        assertEquals("invalid", apkRejection(current, next, "0.8.1"))
        assertEquals("invalid", apkRejection(current, next.copy(versionName = ".."), ".."))
        assertEquals("invalid", apkRejection(current, next.copy(versionCode = 15), "0.8.0"))
        assertEquals("invalid", apkRejection(current, next.copy(versionCode = 14), "0.8.0"))
    }

    @Test fun distinguishesPreviewKeyChangesFromInvalidSignatures() {
        assertEquals("signerMismatch", apkRejection(current, next.copy(signer = "cert-B"), "0.8.0"))
        for (missing in listOf(null, "")) {
            assertEquals("invalid", apkRejection(current, next.copy(signer = missing), "0.8.0"))
            assertEquals("invalid", apkRejection(current.copy(signer = missing), next, "0.8.0"))
        }
    }

    @Test fun onlyAcceptsPrivateCachePackages() {
        val cache = temp.newFolder("cache")
        val download = temp.newFolder("cache", "updates")
        val apk = temp.newFile("cache/updates/download.apk")
        assertEquals(apk.canonicalFile, checkedUpdateFile(cache, apk))
        val outside = temp.newFile("cache-extra.apk")
        val link = Files.createSymbolicLink(File(cache, "link.apk").toPath(), apk.toPath()).toFile()
        val outsideLink = Files.createSymbolicLink(File(cache, "outside.apk").toPath(), outside.toPath()).toFile()
        for (source in listOf(File("download.apk"), File(download, "deleted.apk"), outside, link,
                outsideLink, temp.newFile("cache/data.txt"), File(download, "../updates/download.apk"))) {
            assertThrows(IllegalArgumentException::class.java) { checkedUpdateFile(cache, source) }
        }
    }
}
