package io.easylinklabs.easylink

import java.io.File
import java.io.InputStream
import java.io.OutputStream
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
