package io.easylinklabs.easylink

import java.io.ByteArrayOutputStream
import java.io.FileNotFoundException
import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ShareFilesTest {
    @Test fun largeDocumentUsesBoundedReadsEvenWithoutSizeMetadata() {
        val size = 96L * 1024 * 1024 + 7
        var remaining = size
        var written = 0L
        val source = object : java.io.InputStream() {
            override fun read(): Int = error("unexpected single-byte read")
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                assertTrue(b.size <= 64 * 1024)
                if (remaining == 0L) return -1
                val n = minOf(remaining, len.toLong()).toInt()
                remaining -= n
                return n
            }
        }
        val sink = object : java.io.OutputStream() {
            override fun write(b: Int) = error("unexpected single-byte write")
            override fun write(b: ByteArray, off: Int, len: Int) { written += len }
        }
        assertEquals(size, copyBounded(source, sink, Long.MAX_VALUE, size))
        assertEquals(size, written)
    }

    @get:Rule val temp = TemporaryFolder()

    @Test fun streamedMotionReopensOnlyTheSameBytesAndCleansFailedLeases() {
        val root = temp.newFolder("shares")
        val original = ByteArray(128 * 1024 + 37) { it.toByte() }
        val first = createShareFile(root, "live.jpg")
        val remembered = first.outputStream().use {
            copyMotionSource(original.inputStream(), it, Long.MAX_VALUE, root.usableSpace)
        }
        assertArrayEquals(original, first.readBytes())
        assertTrue(first.delete()) // The send queue no longer owns its temporary file.
        val other = createShareFile(root, "live.jpg").apply { writeText("keep") }
        fun reopen(bytes: ByteArray) =
            restoreMotionCopy(root, "live.jpg", remembered, bytes.inputStream(), 0)
        val lease = requireNotNull(reopen(original))
        assertNotEquals(other, lease)
        assertArrayEquals(original, lease.readBytes())
        assertTrue(lease.delete())
        assertEquals(null, reopen(original.copyOf().apply { this[lastIndex] = 0 }))
        assertEquals(null, reopen(original.copyOf(120)))
        assertThrows(ShareRejected::class.java) { reopen(original + 0.toByte()) }
        assertEquals(listOf(other), root.listFiles()!!.toList())
        assertEquals("keep", other.readText())
    }

    @Test fun sanitizesExternalNamesAndDoesNotOverwrite() {
        val folder = temp.root.canonicalFile
        for (name in listOf("../private", "C:\\Users\\secret", "file\u202etxt", "CON.jpg",
                "\u0000", "..", "   ", "foo. ", "📷".repeat(250) + ".jpg")) {
            val file = createShareFile(folder, name)
            assertEquals(folder, file.canonicalFile.parentFile)
            assertFalse(file.name.contains('\\'))
            assertFalse(file.name.contains('\u202e'))
            assertFalse(file.name.startsWith('.'))
            assertFalse(file.name.endsWith('.'))
            assertNotEquals("CON.jpg", file.name)
            assertTrue(file.name.toByteArray().size in 1..255)
        }
        val first = createShareFile(folder, "图片.jpg")
        first.writeText("keep")
        assertEquals("图片 (1).jpg", createShareFile(folder, "图片.jpg").name)
        assertEquals("keep", first.readText())
    }

    @Test fun onlyDirectCompletedInboxFilesCanBeOpened() {
        val inbox = temp.newFolder("inbox").canonicalFile
        val good = inbox.resolve("report.pdf").apply { writeText("ok") }
        assertEquals(good, checkedInboxFile(inbox, good))
        val outside = temp.newFile("private")
        val incomplete = inbox.resolve(".easylink-part-1").apply { writeText("partial") }
        val nested = inbox.resolve("nested").apply { mkdir() }
        val child = nested.resolve("child").apply { writeText("nested") }
        for (file in listOf(outside, incomplete, nested, child, inbox.resolve("../private"))) {
            assertThrows(FileNotFoundException::class.java) { checkedInboxFile(inbox, file) }
        }
    }

    @Test fun acceptsSystemDataAliasesButRejectsLinksInsideTheInbox() {
        val root = temp.newFolder("data").canonicalFile
        val alias = temp.root.canonicalFile.resolve("android-user-0")
        Files.createSymbolicLink(alias.toPath(), root.toPath())
        val inbox = alias.resolve("EasyLink").apply { mkdir() }
        val file = inbox.resolve("合成.bin").apply { writeText("test") }
        val real = file.canonicalFile
        assertEquals(real, checkedInboxFile(inbox, file))
        assertEquals(real, checkedInboxFile(inbox, real))
        val link = inbox.resolve("linked")
        Files.createSymbolicLink(link.toPath(), real.toPath())
        assertThrows(FileNotFoundException::class.java) { checkedInboxFile(inbox, link) }
        val other = root.resolve("other")
        Files.createSymbolicLink(other.toPath(), inbox.toPath())
        assertThrows(FileNotFoundException::class.java) { checkedInboxFile(inbox, other.resolve(file.name)) }
        assertThrows(FileNotFoundException::class.java) { checkedInboxFile(other, other.resolve(file.name)) }
    }

    @Test fun copiesAStreamExactlyAtTheLimit() {
        val bytes = ByteArray(140_000) { it.toByte() }
        val size = bytes.size.toLong()
        val out = ByteArrayOutputStream()
        assertEquals(size, copyBounded(bytes.inputStream(), out, size, size))
        assertArrayEquals(bytes, out.toByteArray())
        assertEquals(0L, copyBounded(ByteArray(0).inputStream(), out, 0L, 0L))
    }

    @Test fun oversizedOrOutOfSpaceNeverWritesPastTheLimit() {
        val bytes = ByteArray(140_000)
        val out = ByteArrayOutputStream()
        val tooLarge = assertThrows(ShareRejected::class.java) {
            copyBounded(bytes.inputStream(), out, 70_000L, 200_000L)
        }
        assertEquals("too_large", tooLarge.code)
        assertTrue(out.size() <= 70_000)
        val noSpace = assertThrows(ShareRejected::class.java) {
            copyBounded(bytes.inputStream(), out, 200_000L, 0L)
        }
        assertEquals("space", noSpace.code)
    }
}
