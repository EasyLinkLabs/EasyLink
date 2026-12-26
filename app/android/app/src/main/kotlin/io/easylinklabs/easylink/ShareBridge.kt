package io.easylinklabs.easylink

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.ArrayDeque
import java.util.UUID
import java.util.concurrent.Executors

// Serialize provider access and cache cleanup off the UI thread. A batch is
// visible in Flutter only after every content URI has been copied successfully.
internal class ShareBridge(
    private val context: Context,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "io.easylinklabs.easylink/share")
    private val main = Handler(Looper.getMainLooper())
    private val pending = ArrayDeque<Intent>()
    private val folder = File(context.cacheDir, "shares/${UUID.randomUUID()}")
    // Written by the import worker, consulted by the thumbnail worker.
    private val imported = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    private val external = mutableSetOf<String>() // subset from ACTION_SEND
    private val descriptors = mutableMapOf<String, android.os.ParcelFileDescriptor>()
    // Session-only references. A ticket neither holds a descriptor open nor
    // takes a persistable grant. Only the provider can authorize a later read.
    private sealed interface Origin {
        val uri: Uri
        val name: String
    }
    private data class Direct(
        override val uri: Uri, override val name: String, val device: Long, val inode: Long,
        val size: Long, val modified: Long,
    ) : Origin
    private class Copied(
        override val uri: Uri, override val name: String, val identity: MotionCopy,
    ) : Origin
    private val origins = mutableMapOf<String, Origin>()
    private val motionTickets = android.util.LruCache<String, Origin>(512)

    fun thumbnailSource(key: String): File? {
        if (key !in imported) return null
        // Reopen independently so decoding never seeks the sender's descriptor.
        // fileThumbnail checks the reopened device/inode/length before use.
        return if (key.startsWith("/proc/self/fd/")) {
            File("/proc/self/fd", key.removePrefix("/proc/self/fd/").substringBefore('/'))
        } else checkedInboxFile(folder, File(key))
    }

    private fun releaseSource(key: String) {
        origins.remove(key)
        val descriptor = descriptors.remove(key)
        if (descriptor != null) runCatching { descriptor.close() } else File(key).delete()
    }

    // Confirm that Rust can reopen this exact regular file independently of
    // the provider's current offset. Pipes and non-reopenable grants fall back.
    private fun direct(uri: Uri, name: String, expected: Direct? = null): String? {
        if (descriptors.size >= 96) return null
        val fd = try {
            context.contentResolver.openFileDescriptor(uri, "r")
        } catch (_: Exception) { null } ?: return null
        var retained = false
        try {
            val stat = android.system.Os.fstat(fd.fileDescriptor)
            if (!android.system.OsConstants.S_ISREG(stat.st_mode) || stat.st_size <= 0) return null
            val origin = Direct(uri, name, stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime)
            if (expected != null && expected != origin) return null
            val path = "/proc/self/fd/${fd.fd}"
            java.io.FileInputStream(path).use {
                if (it.channel.size() != stat.st_size) return null
                it.channel.position(0)
            }
            val key = "$path/${stat.st_dev}/${stat.st_ino}/${stat.st_size}/$name"
            descriptors[key] = fd
            if (expected == null) origins[key] = origin
            retained = true
            return key
        } catch (_: Exception) {
            return null
        } finally {
            if (!retained) runCatching { fd.close() }
        }
    }

    private var overflow = false
    private var closed = false

    init {
        worker.execute {
            // Handles interrupted sessions (including process death). The
            // singleTask activity also clears its own directory on teardown.
            val stale = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
            folder.parentFile?.listFiles()?.filter { it.lastModified() < stale }
                ?.forEach { it.deleteRecursively() }
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> {
                    val intent = pending.pollFirst()
                    when {
                        intent != null -> background(result) { importBatch(uris(intent)) }
                        overflow -> {
                            overflow = false
                            result.error("busy", null, null)
                        }
                        else -> result.success(null)
                    }
                }
                "staleBytes" -> background(result) {
                    folder.parentFile?.listFiles()?.filter { it != folder && it.isDirectory && runCatching { UUID.fromString(it.name) }.isSuccess }?.sumOf { dir ->
                        if (call.arguments == true) dir.deleteRecursively()
                        dir.listFiles()?.sumOf { it.length() } ?: 0L
                    } ?: 0L
                }
                "rememberMotion" -> background(result) {
                    val path = call.arguments as? String ?: return@background null
                    val source = origins[path] ?: return@background null
                    if (path !in imported) return@background null
                    val ticket = UUID.randomUUID().toString()
                    motionTickets.put(ticket, source)
                    ticket
                }
                "reopenMotion" -> background(result) {
                    val ticket = call.arguments as? String ?: return@background null
                    val source = motionTickets.get(ticket) ?: return@background null
                    if (context.checkUriPermission(source.uri, Process.myPid(), Process.myUid(),
                            Intent.FLAG_GRANT_READ_URI_PERMISSION) != PackageManager.PERMISSION_GRANTED) {
                        return@background null
                    }
                    val path = when (source) {
                        is Direct -> direct(source.uri, source.name, source)
                        is Copied -> context.contentResolver.openInputStream(source.uri)?.use {
                            restoreMotionCopy(folder, source.name, source.identity, it, RESERVE)
                                ?.absolutePath
                        }
                    } ?: return@background null
                    imported.add(path)
                    path
                }
                "release" -> background(result) {
                    (call.arguments as? List<*>)?.filterIsInstance<String>()?.forEach { path ->
                        if (imported.remove(path)) {
                            external.remove(path)
                            releaseSource(path)
                        }
                    }
                    null
                }
                else -> result.notImplemented()
            }
        }
    }

    fun enqueue(intent: Intent) {
        if (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE) return
        if (pending.size < 4) pending.add(intent) else overflow = true
        channel.invokeMethod("available", null)
    }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
        pending.clear()
        worker.execute {
            imported.clear()
            motionTickets.evictAll()
            descriptors.keys.toList().forEach(::releaseSource)
            folder.deleteRecursively()
        }
    }

    private fun background(reply: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val value = block()
                main.post { if (!closed) reply.success(value) }
            } catch (e: Exception) {
                val code = (e as? ShareRejected)?.code ?: "unreadable"
                main.post { if (!closed) reply.error(code, null, null) }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun uris(intent: Intent): List<Uri> {
        val items: List<Uri> = when {
            intent.action == Intent.ACTION_SEND_MULTIPLE ->
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            else -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        }
        if (items.isNotEmpty()) {
            if (items.size > MAX_FILES) throw ShareRejected("too_many")
            return items
        }
        val clip = requireNotNull(intent.clipData)
        if (clip.itemCount > MAX_FILES) throw ShareRejected("too_many")
        return List(clip.itemCount) { requireNotNull(clip.getItemAt(it).uri) }
    }

    // Document picker results may contain both data and ClipData. Process once,
    // returning paths only. External ACTION_SEND keeps its stricter limits.
    fun pick(intent: Intent, reply: MethodChannel.Result) = background(reply) {
        val clip = intent.clipData
        val sources = if (clip != null && clip.itemCount > 0) {
            if (clip.itemCount > 512) throw ShareRejected("too_many")
            List(clip.itemCount) { requireNotNull(clip.getItemAt(it).uri) }.distinct()
        } else listOfNotNull(intent.data)
        importBatch(sources, picked = true)
    }

    private fun importBatch(sources: List<Uri>, picked: Boolean = false): List<String> {
        require(sources.isNotEmpty())
        if (imported.size + sources.size > 512 ||
            (!picked && external.size + sources.size > MAX_FILES)) {
            throw ShareRejected("too_many")
        }
        check(folder.mkdirs() || folder.isDirectory)
        val batch = mutableListOf<String>()
        try {
            var budget = if (picked) Long.MAX_VALUE else MAX_BYTES - external.sumOf { descriptors[it]?.statSize ?: File(it).length() }
            for (uri in sources) {
                // Never let an external Intent read a file through this app's
                // own privileges, even if it supplies an EXTRA_STREAM directly.
                require(uri.scheme == "content" && !uri.authority.isNullOrBlank())
                require(uri.authority?.substringAfterLast('@') != "${context.packageName}.inbox")
                val authority = requireNotNull(uri.authority).substringAfterLast('@')
                val provider = context.packageManager.resolveContentProvider(authority, 0)
                require(provider?.applicationInfo?.uid != Process.myUid())
                require(context.checkUriPermission(uri, Process.myPid(), Process.myUid(),
                    Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED)
                val resolver = context.contentResolver
                val display = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
                val destination = createShareFile(folder, display.orEmpty())
                if (picked || uri.authority in setOf("media", "com.android.providers.media.documents", "com.android.externalstorage.documents")) {
                    val key = direct(uri, destination.name)
                    if (key != null) {
                        destination.delete()
                        batch.add(key)
                        if (!picked) {
                            val bytes = requireNotNull(descriptors[key]).statSize
                            if (bytes !in 1L..budget) throw ShareRejected("too_large")
                            budget -= bytes
                        }
                        continue
                    }
                }
                batch.add(destination.absolutePath)
                val free = folder.usableSpace - RESERVE
                if (free < 0) throw ShareRejected("space")
                requireNotNull(resolver.openInputStream(uri)).use { source ->
                    destination.outputStream().use { output ->
                        if (destination.extension.lowercase() in MOTION_EXTENSIONS) {
                            val copy = copyMotionSource(source, output, budget, free)
                            origins[destination.absolutePath] = Copied(uri, destination.name, copy)
                            budget -= copy.size
                        } else {
                            budget -= copyBounded(source, output, budget, free)
                        }
                    }
                }
            }
        } catch (e: Exception) {
            batch.forEach(::releaseSource)
            throw e
        }
        if (!picked) external.addAll(batch)
        imported.addAll(batch)
        return batch
    }

    companion object {
        private val worker = Executors.newSingleThreadExecutor()
        private val MOTION_EXTENSIONS = setOf("jpg", "jpeg", "heic", "heif", "avif", "mov", "mp4")
        private const val MAX_FILES = 100
        private const val MAX_BYTES = 2L * 1024 * 1024 * 1024
        private const val RESERVE = 64L * 1024 * 1024
    }
}
