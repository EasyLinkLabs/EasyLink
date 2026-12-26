package io.easylinklabs.easylink

import java.io.ByteArrayOutputStream
import java.io.File
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class MotionHistoryTest {
    @get:Rule val temp = TemporaryFolder()
    private val file get() = File(temp.root, "sent-motion-v1")
    private val a = "a".repeat(32)
    private val b = "b".repeat(32)
    private val photo = Direct("content://documents/123", "IMG.jpg", 123, 456, 789, 1000)
    private val clip = Direct("content://documents/456", "IMG.mov", 123, 457, 888, 1001)
    private val permissions = object : MotionGrants {
        val active = mutableSetOf<String>()
        val acquired = mutableListOf<String>()
        val released = mutableListOf<String>()
        val denied = mutableSetOf<String>()
        var releaseBlocked = false
        var interruptAfterTake = false
        var limit = 512
        override val freeSlots get() = (limit - active.size).coerceAtLeast(0)
        override fun readable() = active.toSet()
        override fun take(uri: String): Boolean {
            if (uri in denied) return false
            acquired.add(uri)
            active.add(uri)
            if (interruptAfterTake) error("process ended")
            return true
        }
        override fun release(uri: String): Boolean {
            if (releaseBlocked) return false
            released.add(uri)
            return active.remove(uri)
        }
    }
    private fun open() = MotionHistory(file, permissions)

    @Test fun restartRestoresBothOriginalsWithoutTakingAnotherGrant() {
        val pair = listOf(photo, clip)
        assertEquals(listOf(a), open().sync(setOf(a), mapOf(a to pair)))
        val cold = open()
        assertEquals(listOf(a), cold.sync(setOf(a), emptyMap()))
        assertEquals(pair, cold.resolve(a))
        assertNull(cold.resolve("content://documents/123"))
        assertNull(cold.resolve(b))
        assertEquals(listOf(photo.uri, clip.uri), permissions.acquired)
        assertTrue(permissions.released.isEmpty())
        assertFalse(temp.root.resolve(photo.name).exists())
    }

    @Test fun verifiedStreamIdentitySurvivesCacheRemovalAndProcessRestart() {
        val original = ByteArray(110000) { it.toByte() }
        val identity = copyMotionSource(original.inputStream(), ByteArrayOutputStream(), Long.MAX_VALUE, Long.MAX_VALUE)
        open().sync(setOf(a), mapOf(a to listOf(Copied(photo.uri, photo.name, identity))))
        val restored = open().resolve(a)!!.single() as Copied
        assertEquals(photo.uri, restored.uri)
        assertTrue(file.length() < 1024)
        val folder = temp.newFolder("reopen")
        fun restore(bytes: ByteArray) =
            restoreMotionCopy(folder, restored.name, restored.identity, bytes.inputStream(), 0)
        assertNull(restore(original.clone().apply { this[15] = 1 }))
        assertArrayEquals(original, restore(original)!!.readBytes())
    }

    @Test fun lastReferenceFreesOnlyTheReadGrantOwnedByHistory() {
        val folder = "content://documents/tree/Downloads"
        permissions.active.add(folder)
        permissions.active.add(clip.uri)
        open().sync(setOf(a, b), mapOf(a to listOf(photo), b to listOf(photo, clip)))
        assertEquals(listOf(photo.uri), permissions.acquired)
        open().sync(setOf(a), emptyMap())
        assertTrue(permissions.released.isEmpty())
        open().sync(emptySet(), emptyMap())
        assertEquals(setOf(folder, clip.uri), permissions.active)
        assertEquals(listOf(photo.uri), permissions.released)
        assertFalse(file.exists())
    }

    @Test fun quotaPrefersTheNewSelectionAndNeverKeepsAHalfOrDropsAnotherGrant() {
        val folder = "content://documents/tree/Downloads"
        permissions.limit = 2
        permissions.active.add(folder)
        open().sync(setOf(a), mapOf(a to listOf(photo)))
        val both = linkedSetOf(b, a)
        assertEquals(listOf(a), open().sync(both, mapOf(b to listOf(photo, clip))))
        assertEquals(setOf(folder, photo.uri), permissions.active)
        assertEquals(listOf(b), open().sync(both, mapOf(b to listOf(clip))))
        assertEquals(setOf(folder, clip.uri), permissions.active)
        assertEquals(listOf(photo.uri), permissions.released)
        assertEquals(listOf(b), open().sync(both, emptyMap()))
    }

    @Test fun deniedOrRevokedHalfNeverLeavesAPartialPair() {
        permissions.denied.add(clip.uri)
        val bind = mapOf(a to listOf(photo, clip))
        assertTrue(open().sync(setOf(a), bind).isEmpty())
        assertNull(open().resolve(a))
        assertTrue(permissions.active.isEmpty())
        permissions.denied.clear()
        open().sync(setOf(a), bind)
        permissions.active.remove(photo.uri)
        assertTrue(open().sync(setOf(a), emptyMap()).isEmpty())
        assertNull(open().resolve(a))
        assertTrue(permissions.active.isEmpty())
        assertEquals(listOf(photo.uri, photo.uri, clip.uri), permissions.acquired)
    }

    @Test fun failedReleaseIsRetriedAndInterruptedGrantIsReconciled() {
        permissions.interruptAfterTake = true
        assertThrows(IllegalStateException::class.java) {
            open().sync(setOf(a), mapOf(a to listOf(photo, clip)))
        }
        permissions.interruptAfterTake = false
        permissions.releaseBlocked = true
        assertTrue(open().sync(setOf(a), emptyMap()).isEmpty())
        assertNull(open().resolve(a))
        permissions.releaseBlocked = false
        open().sync(emptySet(), emptyMap())
        assertTrue(permissions.active.isEmpty())
        assertFalse(file.exists())
    }

    @Test fun replacedLinkAndCorruptMetadataCannotReopenUnrelatedFiles() {
        val invalid = photo.copy(uri = "file:///private/live.jpg")
        open().sync(setOf(a), mapOf(a to listOf(invalid), b to listOf(photo)))
        assertTrue(permissions.acquired.isEmpty())
        open().sync(setOf(a), mapOf(a to listOf(photo)))
        open().sync(setOf(a), mapOf(a to listOf(clip)))
        assertEquals(listOf(clip), open().resolve(a))
        assertEquals(setOf(clip.uri), permissions.active)
        file.writeBytes(file.readBytes().copyOf(12))
        assertNull(open().resolve(a))
        assertEquals(listOf(photo.uri), permissions.released)
    }
}
