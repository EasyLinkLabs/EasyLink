package io.easylinklabs.easylink

import java.io.DataInput
import java.io.DataOutput
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.DigestInputStream
import java.security.MessageDigest
import java.text.Normalizer

private val reserved = Regex("(?i)^(con|prn|aux|nul|com[1-9]|lpt[1-9]) *(\\.|$)")
private val illegal = Regex("""[\p{Cc}\p{Cf}\p{Cs}<>:"/\\|?*]""")

// The provider's display name is arbitrary text, never a path. Keep a short
// extension and leave space for a collision suffix on 255-byte filesystems.
internal fun createShareFile(folder: File, display: String): File {
    val safe = Normalizer.normalize(display.take(1024), Normalizer.Form.NFC)
        .replace(illegal, "_").trim { it <= ' ' || it == '.' }.ifBlank { "file" }
    val name = if (reserved.containsMatchIn(safe)) "_$safe" else safe
    val extension = name.substringAfterLast('.', "").let {
        if (it.isNotEmpty() && it.toByteArray().size <= 24) ".$it" else ""
    }
    val stem = name.removeSuffix(extension)
    var end = minOf(stem.length, 200)
    while (end > 0 && (stem.take(end).toByteArray().size > 200 || stem[end - 1].isHighSurrogate())) end--
    val base = stem.take(end).trimEnd(' ', '.').ifEmpty { "file" }
    var index = 0
    while (true) {
        val suffix = if (index == 0) "" else " ($index)"
        val file = File(folder, "$base$suffix$extension")
        if (file.createNewFile()) return file
        index++
    }
}

internal class ShareRejected(val code: String) : Exception()

// A stream-only provider has no stable device/inode to compare when a user
// reopens a sent photo. Identify the bytes during the existing copy, never
// with a second pass over the selection.
internal class MotionCopy(val size: Long, private val digest: ByteArray) {
    fun write(output: DataOutput) {
        output.writeLong(size)
        output.write(digest)
    }

    companion object {
        fun read(input: DataInput) =
            MotionCopy(input.readLong(), ByteArray(32).also(input::readFully))
    }

    fun matches(other: MotionCopy) =
        size == other.size && MessageDigest.isEqual(digest, other.digest)
}

internal fun copyMotionSource(
    source: InputStream,
    output: OutputStream,
    budget: Long,
    free: Long,
): MotionCopy {
    val hash = MessageDigest.getInstance("SHA-256")
    val bytes = copyBounded(DigestInputStream(source, hash), output, budget, free)
    return MotionCopy(bytes, hash.digest())
}

// Recreate a short-lived preview lease from the original provider only. A
// recycled URI or a same-name, same-size replacement must not be accepted.
internal fun restoreMotionCopy(
    folder: File, name: String, expected: MotionCopy, input: InputStream, reserve: Long,
): File? {
    if (expected.size <= 0 || (!folder.mkdirs() && !folder.isDirectory)) return null
    val free = folder.usableSpace - reserve
    if (free < expected.size) return null
    val file = createShareFile(folder, name)
    var matched = false
    try {
        val actual = file.outputStream().use { copyMotionSource(input, it, expected.size, free) }
        matched = expected.matches(actual)
        return if (matched) file else null
    } finally {
        if (!matched) file.delete()
    }
}

// A content provider can omit its size or return more than it announced.
internal fun copyBounded(
    source: InputStream,
    output: OutputStream,
    budget: Long,
    free: Long,
): Long {
    val buffer = ByteArray(64 * 1024)
    var written = 0L
    while (true) {
        val count = source.read(buffer)
        if (count < 0) return written
        check(count > 0)
        written += count
        if (written > budget) throw ShareRejected("too_large")
        if (written > free) throw ShareRejected("space")
        output.write(buffer, 0, count)
    }
}
