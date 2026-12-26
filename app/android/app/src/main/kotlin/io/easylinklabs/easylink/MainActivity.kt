package io.easylinklabs.easylink

import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

private const val INSTALL_SETTINGS = 0x454F
private const val PICK_REQUEST = 0x454E
private const val EXPORT_REQUEST = 0x454C
private const val APK_REQUEST = 0x454D
private class Export(val source: File, val reply: MethodChannel.Result, val apkVersion: String? = null, val saved: Uri? = null) {
    val requestCode = if (apkVersion == null) EXPORT_REQUEST else APK_REQUEST
}

class MainActivity : FlutterActivity() {
    private var multicastRequested = false
    private var notifications: MethodChannel.Result? = null
    private var foreground = false
    private var lock: WifiManager.MulticastLock? = null
    private var channel: MethodChannel? = null
    private var filesChannel: MethodChannel? = null
    private var updatesChannel: MethodChannel? = null
    private var settingsChannel: MethodChannel? = null
    private var pendingPick: MethodChannel.Result? = null
    private var awaitingInstallPermission = false
    private var pendingExport: Export? = null

    private var shares: ShareBridge? = null
    private var vault: DeviceVault? = null

    private var shortcut: String? = null
    private fun receiveIntent(intent: Intent) {
        when (intent.action) {
            "io.easylinklabs.easylink.camera", "io.easylinklabs.easylink.microphone" -> {
                shortcut = intent.action?.substringAfterLast('.')
                SessionService.bridge?.invokeMethod("shortcutAvailable", null)
            }
            else -> shares?.enqueue(intent)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        copyWorker.execute {
            folderPrefs.all.keys.filter { it.startsWith("pending:") }
                .forEach { discardPending(it.removePrefix("pending:")) }
        }
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            receiveIntent(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receiveIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        vault = DeviceVault(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        shares = ShareBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        settingsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "io.easylinklabs.easylink/settings"
        ).also { bridge ->
            bridge.setMethodCallHandler { call, reply ->
                if (call.method == "lastExit") {
                    val reason = if (android.os.Build.VERSION.SDK_INT >= 30) runCatching {
                        requireNotNull(getSystemService(android.app.ActivityManager::class.java))
                            .getHistoricalProcessExitReasons(packageName, 0, 1).firstOrNull()?.reason
                    }.getOrNull() else null
                    reply.success(reason)
                } else if (call.method != "open") {
                    reply.notImplemented()
                } else try {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", packageName, null)))
                    reply.success(null)
                } catch (_: Exception) {
                    reply.error("unavailable", "Unable to open app settings", null)
                }
            }
        }
        SessionService.bridge = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "easylink/tasks").also {
            it.setMethodCallHandler { call, reply ->
                when (call.method) {
                    "update" -> SessionService.update(this, call.arguments as Map<*, *>, foreground, reply)
                    "shortcut" -> {
                        val next = shortcut
                        shortcut = null
                        reply.success(next)
                    }
                    "thermal" -> {
                        val status = if (android.os.Build.VERSION.SDK_INT >= 29)
                            getSystemService(android.os.PowerManager::class.java)?.currentThermalStatus else null
                        reply.success(status)
                    }
                    "dim" -> {
                        val layout = window.attributes
                        layout.screenBrightness = if (call.arguments == true) 0.08f else -1f
                        window.attributes = layout
                        reply.success(null)
                    }
                    "permission" -> {
                        if (android.os.Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            if (notifications != null) reply.success(false)
                            else {
                                notifications = reply
                                requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 0x4550)
                            }
                        } else reply.success(getSystemService(android.app.NotificationManager::class.java)?.areNotificationsEnabled() == true)
                    }
                    else -> reply.notImplemented()
                }
            }
        }
        updatesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "easylink/updates"
        ).also { bridge ->
            bridge.setMethodCallHandler { call, reply ->
                when (call.method) {
                    "verifyAndSaveApk", "verifyAndInstallApk" ->
                        verifyUpdate(call.arguments as? Map<*, *>, reply, call.method == "verifyAndInstallApk")
                    else -> reply.notImplemented()
                }
            }
        }
        filesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "io.easylinklabs.easylink/files"
        ).also { bridge ->
            bridge.setMethodCallHandler { call, reply ->
                when (call.method) {
                    "folder" -> reply.success(folderPrefs.getString("title", if (android.os.Build.VERSION.SDK_INT < 29) "EasyLink" else null))
                    "chooseFolder" -> chooseFolder(reply)
                    "resetFolder" -> { replaceFolder(null); reply.success(null) }
                    "prepareDownloads" -> prepareDownloads(call.arguments as? List<*> ?: emptyList<Any>(), reply)
                    "finishDownload" -> finishDownload(call.argument<String>("id") ?: "", call.argument<Boolean>("publish") == true, reply)
                    "copyToFolder" -> copyToFolder(call.arguments as? Map<*, *>, reply)
                    "motionTarget" -> reply.success(motionTarget(android.os.Build.BRAND, android.os.Build.MANUFACTURER))
                    "motionSource" -> motionSource(call.arguments as? Map<*, *>, reply)
                    "motionRelease" -> motionRelease(call.argument<String>("path"), reply)
                    "motionPublish" -> motionPublish(call.argument<List<*>>("paths") ?: emptyList<Any>(),
                        call.argument<Boolean>("gallery") == true, reply)
                    "historyInfo" -> historyInfo(call.arguments as? Map<*, *>, reply)
                    "fileThumbnail" -> {
                        val args = call.arguments as? Map<*, *>
                        val imports = shares
                        thumbnailWorker.execute {
                            val image = runCatching {
                                fileThumbnail(applicationContext, folderPrefs, imports, args)
                            }.getOrNull()
                            runOnUiThread { if (filesChannel === bridge) reply.success(image) }
                        }
                    }
                    "receivedAction" -> receivedAction(call.arguments as? Map<*, *>, reply)
                    "share" -> shareFile(call.arguments as? String, reply)
                    "pick" -> pickDocuments(reply)
                    "pickMedia" -> pickDocuments(reply, true)
                    "keepScreenOn" -> {
                        val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                        reply.success(null)
                    }
                    "export" -> exportFile(call.arguments as? String, reply)
                    "open" -> openFile(call.arguments as? String, reply)
                    else -> reply.notImplemented()
                }
            }
        }
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.easylinklabs.easylink/discovery"
        ).also { bridge ->
            bridge.setMethodCallHandler { call, result ->
                if (call.method != "setMulticast") {
                    result.notImplemented()
                } else if (call.arguments !is Boolean) {
                    result.error("argument", "Expected true or false", null)
                } else {
                    multicastRequested = call.arguments == true
                    if (updateLock()) {
                        result.success(null)
                    } else {
                        multicastRequested = false
                        result.error("unavailable", "Wi-Fi multicast unavailable", null)
                    }
                }
            }
        }
    }

    private fun resolveSource(name: String?, reply: MethodChannel.Result): File? = try {
        receivedFile(applicationContext, requireNotNull(name))
    } catch (_: Exception) {
        reply.error("source_invalid", "Received file unavailable", null)
        null
    }

    private val folderPrefs by lazy { getSharedPreferences("destination", Context.MODE_PRIVATE) }
    private var folderReply: MethodChannel.Result? = null
    private val historyWorker = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val thumbnailWorker = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val copyWorker = java.util.concurrent.Executors.newSingleThreadExecutor()

    private fun shareFile(name: String?, reply: MethodChannel.Result) {
        val source = resolveSource(name, reply) ?: return
        try {
            val uri = Uri.Builder().scheme("content").authority("$packageName.inbox")
                .appendPath(source.name).build()
            startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                type = receivedMime(source)
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }, null))
            reply.success(true)
        } catch (_: Exception) { reply.error("share", "Share unavailable", null) }
    }

    private fun chooseFolder(reply: MethodChannel.Result) {
        if (folderReply != null) return reply.error("busy", "Picker active", null)
        folderReply = reply
        try {
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            }, 0x4550)
        } catch (_: Exception) {
            folderReply = null
            reply.error("folder", "Folder picker unavailable", null)
        }
    }

    private fun replaceFolder(uri: Uri?): String? {
        val old = folderPrefs.getString("uri", null)
        val title = uri?.let { DocumentsContract.getTreeDocumentId(it).substringAfter(':').ifBlank { it.lastPathSegment } }
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        if (uri != null) contentResolver.takePersistableUriPermission(uri, flags)
        folderPrefs.edit().putString("uri", uri?.toString()).putString("title", title).apply()
        if (old != null && old != uri?.toString() && !folderPrefs.contains("used:$old")) {
            runCatching { contentResolver.releasePersistableUriPermission(Uri.parse(old), flags) }
        }
        return title
    }

    // A journal entry carries only a random handle. Never accept a URI from the journal.
    // Resolve only app-issued handles. A missing grant or offline volume is not a deletion.
    private fun historyInfo(args: Map<*, *>?, reply: MethodChannel.Result) {
        val id = args?.get("id") as? String ?: return reply.success(null)
        val name = args["name"] as? String ?: return reply.success(null)
        if (folderPrefs.getString("name:$id", null) != name) return reply.success(null)
        val value = folderPrefs.getString("saved:$id", null) ?: return reply.success(null)
        historyWorker.execute {
            val result = runCatching {
                val uri = Uri.parse(value)
                val tree = DocumentsContract.isTreeUri(uri)
                val info = mutableMapOf<String, Any>()
                if (!tree && android.os.Build.VERSION.SDK_INT >= 29) {
                    val column = android.provider.MediaStore.MediaColumns.RELATIVE_PATH
                    contentResolver.query(uri, arrayOf(column), null, null, null)?.use {
                        if (it.moveToFirst()) {
                            it.getString(0)?.let { path -> info["folder"] = path.trimEnd('/') }
                        } else if (android.os.Environment.getExternalStorageState() == android.os.Environment.MEDIA_MOUNTED) {
                            info["missing"] = true
                        }
                    }
                } else if (tree) {
                    val parent = DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri))
                    contentResolver.query(parent, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use {
                        if (it.moveToFirst()) it.getString(0)?.let { title -> info["folder"] = title }
                    }
                    if (info.containsKey("folder")) {
                        contentResolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID), null, null, null)?.use {
                            if (!it.moveToFirst()) info["missing"] = true
                        }
                    }
                }
                if (args["preview"] == true && android.os.Build.VERSION.SDK_INT >= 29 &&
                    receivedMime(File(name)).startsWith("image/")) {
                    runCatching {
                        val bitmap = contentResolver.loadThumbnail(uri, android.util.Size(144,144), null)
                        try {
                            val out = java.io.ByteArrayOutputStream()
                            if (bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out)) info["image"] = out.toByteArray()
                        } finally { bitmap.recycle() }
                    }
                }
                info
            }.getOrNull()
            runOnUiThread { reply.success(result) }
        }
    }

    private fun receivedAction(args: Map<*, *>?, reply: MethodChannel.Result) {
        val id = args?.get("id") as? String ?: return reply.error("source_invalid", "Missing id", null)
        val name = args["name"] as? String ?: return reply.error("source_invalid", "Missing name", null)
        if (folderPrefs.getString("name:$id", null) != name) return reply.error("source_invalid", "Unknown file", null)
        val action = args["action"]
        val value = folderPrefs.getString("saved:$id", null)
        if (value == null) {
            when (action) {
                "open" -> openFile(name, reply)
                "share" -> shareFile(name, reply)
                "export" -> exportFile(name, reply)
                else -> reply.notImplemented()
            }
            return
        }
        val uri = Uri.parse(value)
        try {
            val file = File(name)
            when (action) {
                "export" -> {
                    if (pendingExport != null) return reply.error("busy", "Busy", null)
                    val job = Export(file, reply, saved = uri)
                    pendingExport = job
                    openPicker(job)
                    return
                }
                "share" -> startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                    type = receivedMime(file)
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }, null))
                "open" -> startActivity(Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, receivedMime(file))
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                })
                else -> return reply.notImplemented()
            }
            reply.success(true)
        } catch (_: Exception) { reply.error("source_invalid", "Unavailable", null) }
    }

    // A lease is valid only for one local Motion Photo job. Use the same
    // device/inode/size checks as outgoing transfers on descriptor reuse.
    private val motionLeases = mutableMapOf<String, android.os.ParcelFileDescriptor>()

    private fun motionSource(args: Map<*, *>?, reply: MethodChannel.Result) {
        val id = args?.get("id") as? String ?: return reply.success(null)
        val name = args["name"] as? String ?: return reply.success(null)
        if (folderPrefs.getString("name:$id", null) != name) return reply.success(null)
        historyWorker.execute {
            val result = runCatching {
                val value = folderPrefs.getString("saved:$id", null)
                    ?: return@runCatching receivedFile(applicationContext, name).absolutePath
                val fd = requireNotNull(contentResolver.openFileDescriptor(Uri.parse(value), "r"))
                try {
                    val stat = android.system.Os.fstat(fd.fileDescriptor)
                    require(android.system.OsConstants.S_ISREG(stat.st_mode) && stat.st_size > 0)
                    val key = "/proc/self/fd/${fd.fd}/${stat.st_dev}/${stat.st_ino}/${stat.st_size}/$name"
                    motionLeases[key] = fd
                    key
                } catch (e: Exception) {
                    fd.close()
                    throw e
                }
            }.getOrNull()
            runOnUiThread { reply.success(result) }
        }
    }

    private fun motionRelease(path: String?, reply: MethodChannel.Result) {
        historyWorker.execute {
            runCatching { motionLeases.remove(path)?.close() }
            runOnUiThread { reply.success(null) }
        }
    }

    // Publish new, explicitly requested derivatives only. All destination
    // URIs are freshly created, so failure cannot overwrite the original.
    private fun motionPublish(paths: List<*>, gallery: Boolean, reply: MethodChannel.Result) {
        // An explicit gallery save always targets Images. It must never
        // silently fall back to Downloads or the transfer folder.
        if (gallery && android.os.Build.VERSION.SDK_INT < 29) {
            return reply.error("unavailable_gallery", "Requires Android 10", null)
        }
        val tree = if (gallery) null else folderPrefs.getString("uri", null)
        if (tree == null && android.os.Build.VERSION.SDK_INT < 29) {
            return reply.error("destination", "Select a folder", null)
        }
        copyWorker.execute {
            val created = mutableListOf<Uri>()
            val result = runCatching {
                require(paths.size in 1..2)
                val files = paths.map {
                    val source = File(it as String).canonicalFile
                    val parent = requireNotNull(source.parentFile)
                    require(parent.parentFile == cacheDir.canonicalFile &&
                        parent.name.startsWith("EasyLinkMotion-") && source.isFile &&
                        source.extension.lowercase() in setOf("jpg", "heic", "avif", "mov"))
                    source
                }
                if (gallery) require(files.single().extension.lowercase() != "mov")
                val suffix = java.util.UUID.randomUUID().toString().take(8)
                val names = files.map { source ->
                    val name = if (files.size == 1) {
                        source.nameWithoutExtension.removeSuffix("_MP") + "-${suffix}_MP"
                    } else "${source.nameWithoutExtension}-$suffix"
                    val label = File("$name.${source.extension}")
                    val mime = when (source.extension.lowercase()) {
                        "heic" -> "image/heic"
                        "avif" -> "image/avif"
                        "mov" -> "video/quicktime"
                        else -> "image/jpeg"
                    }
                    val dest = makeDestination(label, tree, mime, gallery)
                    created.add(dest)
                    source.inputStream().use { input ->
                        requireNotNull(contentResolver.openOutputStream(dest)).use { out ->
                            check(input.copyTo(out, 65536) == source.length())
                        }
                    }
                    label.name
                }
                if (tree == null && android.os.Build.VERSION.SDK_INT >= 29) {
                    val ready = android.content.ContentValues().apply {
                        put(android.provider.MediaStore.MediaColumns.IS_PENDING, 0)
                    }
                    created.forEach { check(contentResolver.update(it, ready, null, null) == 1) }
                }
                names
            }.onFailure {
                created.forEach { dest ->
                    runCatching {
                        if (tree == null) contentResolver.delete(dest, null, null)
                        else DocumentsContract.deleteDocument(contentResolver, dest)
                    }
                }
            }.getOrNull()
            runOnUiThread {
                if (result == null) reply.error("destination", "Cannot publish file", null)
                else reply.success(result)
            }
        }
    }

    private fun makeDestination(source: File, target: String?, mime: String = receivedMime(source),
                                gallery: Boolean = false): Uri {
        if (target != null) {
            val tree = Uri.parse(target)
            val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
            return requireNotNull(DocumentsContract.createDocument(contentResolver, parent, mime, source.name))
        }
        require(android.os.Build.VERSION.SDK_INT >= 29)
        val values = android.content.ContentValues().apply {
            put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, source.name)
            put(android.provider.MediaStore.MediaColumns.MIME_TYPE, mime)
            put(android.provider.MediaStore.MediaColumns.RELATIVE_PATH,
                if (gallery) android.os.Environment.DIRECTORY_PICTURES else android.os.Environment.DIRECTORY_DOWNLOADS)
            put(android.provider.MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val collection = if (gallery) android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            else android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI
        return requireNotNull(contentResolver.insert(collection, values))
    }

    // The worker owns these descriptors until publication or cancellation.
    // Only opaque local handles cross the channel, never caller-supplied URIs.
    private data class Download(val uri: Uri, val fd: android.os.ParcelFileDescriptor, val name: String, val size: Long, val tree: String?)
    private val downloads = mutableMapOf<String, Download>()

    private fun discardPending(id: String) {
        downloads.remove(id)?.let { runCatching { it.fd.close() } }
        val key = "pending:$id"
        val uri = Uri.parse(folderPrefs.getString(key, null) ?: return)
        runCatching {
            if (DocumentsContract.isTreeUri(uri)) {
                // A provider may keep the same URI after rename. Never remove a published file.
                val name = DocumentsContract.Document.COLUMN_DISPLAY_NAME
                val partial = requireNotNull(contentResolver.query(uri, arrayOf(name), null, null, null)).use {
                    it.moveToFirst() && it.getString(0) == "easylink-$id.part"
                }
                if (partial) check(DocumentsContract.deleteDocument(contentResolver, uri))
                folderPrefs.edit().remove(key).apply()
                return@runCatching
            }
            val column = android.provider.MediaStore.MediaColumns.IS_PENDING
            val pending = requireNotNull(contentResolver.query(uri, arrayOf(column), null, null, null)).use {
                it.moveToFirst() && it.getInt(0) == 1
            }
            if (pending) check(contentResolver.delete(uri, null, null) == 1)
            folderPrefs.edit().remove(key).apply()
        }
    }

    private fun prepareDownloads(items: List<*>, reply: MethodChannel.Result) {
        val tree = folderPrefs.getString("uri", null)
        if (tree == null && android.os.Build.VERSION.SDK_INT < 29) {
            reply.success(null)
            return
        }
        copyWorker.execute {
            val result = items.map { value ->
                val item = value as? Map<*, *> ?: return@map null
                val id = item["id"] as? String ?: return@map null
                val name = item["name"] as? String ?: return@map null
                val size = (item["size"] as? Number)?.toLong() ?: return@map null
                if (File(name).name != name || name.isBlank() || id in downloads) return@map null
                runCatching {
                    val partial = "easylink-$id.part"
                    val dest = makeDestination(File(if (tree == null) name else partial), tree)
                    try {
                        check(folderPrefs.edit().putString("pending:$id", dest.toString()).commit())
                        if (tree != null) {
                            val columns = arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                                DocumentsContract.Document.COLUMN_FLAGS)
                            requireNotNull(contentResolver.query(dest, columns, null, null, null)).use {
                                check(it.moveToFirst())
                                val flags = it.getInt(1)
                                check(it.getString(0) == partial)
                                check(flags and DocumentsContract.Document.FLAG_SUPPORTS_RENAME != 0)
                                check(flags and DocumentsContract.Document.FLAG_SUPPORTS_DELETE != 0)
                            }
                        }
                        val fd = requireNotNull(contentResolver.openFileDescriptor(dest, "rw"))
                        downloads[id] = Download(dest, fd, name, size, tree)
                        val stat = android.system.Os.fstat(fd.fileDescriptor)
                        check(android.system.OsConstants.S_ISREG(stat.st_mode) && stat.st_size == 0L)
                        check(android.system.Os.lseek(fd.fileDescriptor, 0L, android.system.OsConstants.SEEK_SET) == 0L)
                        mapOf("fd" to fd.fd, "dev" to stat.st_dev, "ino" to stat.st_ino)
                    } catch (failure: Exception) {
                        if (tree != null) runCatching { DocumentsContract.deleteDocument(contentResolver, dest) }
                        discardPending(id)
                        throw failure
                    }
                }.getOrNull()
            }
            runOnUiThread { reply.success(result) }
        }
    }

    private fun finishDownload(id: String, publish: Boolean, reply: MethodChannel.Result) {
        copyWorker.execute {
            val ok = runCatching {
                if (!publish) {
                    discardPending(id)
                    return@runCatching
                }
                val entry = requireNotNull(downloads.remove(id))
                entry.fd.use { check(it.statSize == entry.size) }
                if (entry.tree != null) {
                    val saved = requireNotNull(DocumentsContract.renameDocument(contentResolver, entry.uri, entry.name))
                    check(folderPrefs.edit().putString("name:$id", entry.name)
                        .putString("saved:$id", saved.toString()).putBoolean("used:${entry.tree}", true)
                        .remove("pending:$id").commit())
                    return@runCatching
                }
                check(folderPrefs.edit().putString("name:$id", entry.name)
                    .putString("saved:$id", entry.uri.toString()).commit())
                val values = android.content.ContentValues().apply {
                    put(android.provider.MediaStore.MediaColumns.IS_PENDING, 0)
                }
                check(contentResolver.update(entry.uri, values, null, null) == 1)
                folderPrefs.edit().remove("pending:$id").apply()
            }.isSuccess
            if (!ok) discardPending(id)
            runOnUiThread { reply.success(ok) }
        }
    }

    private fun copyToFolder(args: Map<*, *>?, reply: MethodChannel.Result) {
        val id = args?.get("id") as? String ?: return reply.success(false)
        val name = args["name"] as? String ?: return reply.success(false)
        val target = folderPrefs.getString("uri", null)
        folderPrefs.edit().putString("name:$id", name).apply()
        copyWorker.execute {
            val ok = runCatching {
                val source = receivedFile(applicationContext, name)
                if (target == null && android.os.Build.VERSION.SDK_INT < 29) return@runCatching
                val dest = makeDestination(source, target)
                try {
                    val digest = java.security.MessageDigest.getInstance("SHA-256")
                    java.security.DigestInputStream(source.inputStream(), digest).use { input ->
                        requireNotNull(contentResolver.openOutputStream(dest)).use { output ->
                            check(input.copyTo(output, 65536) == source.length())
                        }
                    }
                    val expected = digest.digest()
                    requireNotNull(contentResolver.openInputStream(dest)).use { input ->
                        val buf = ByteArray(65536)
                        while (true) {
                            val count = input.read(buf)
                            if (count < 0) break
                            digest.update(buf, 0, count)
                        }
                    }
                    check(expected.contentEquals(digest.digest()))
                    if (target == null && android.os.Build.VERSION.SDK_INT >= 29) {
                        val ready = android.content.ContentValues().apply { put(android.provider.MediaStore.MediaColumns.IS_PENDING, 0) }
                        check(contentResolver.update(dest, ready, null, null) == 1)
                    }
                    val prefs = folderPrefs.edit().putString("saved:$id", dest.toString())
                    if (target != null) prefs.putBoolean("used:$target", true)
                    check(prefs.commit())
                } catch (failure: Exception) {
                    folderPrefs.edit().remove("saved:$id").apply()
                    runCatching {
                        if (target == null) contentResolver.delete(dest, null, null)
                        else DocumentsContract.deleteDocument(contentResolver, dest)
                    }
                    throw failure
                }
                check(source.delete())
            }.isSuccess
            runOnUiThread { reply.success(ok) }
        }
    }

    private fun openFile(name: String?, reply: MethodChannel.Result) {
        val source = resolveSource(name, reply) ?: return
        try {
            val uri = Uri.Builder().scheme("content").authority("$packageName.inbox")
                .appendPath(source.name).build()
            startActivity(Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, receivedMime(source))
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
            reply.success(true)
        } catch (_: Exception) {
            reply.error("open", "No viewer available", null)
        }
    }

    // Only flat, received files can be copied out of the private documents directory.
    private fun exportFile(name: String?, reply: MethodChannel.Result) {
        if (pendingExport != null) return reply.error("busy", "Export in progress", null)
        val source = resolveSource(name, reply) ?: return
        val job = Export(source, reply)
        pendingExport = job
        openPicker(job)
    }

    private fun verifyUpdate(args: Map<*, *>?, reply: MethodChannel.Result, install: Boolean) {
        if (pendingExport != null) return reply.error("busy", "Export in progress", null)
        val source = args?.get("path") as? String ?: return reply.success("invalid")
        val version = args["version"] as? String ?: return reply.success("invalid")
        val job = Export(File(source), reply, version)
        pendingExport = job
        verifyUpdateFile(job, install)
    }

    private fun verifyUpdateFile(job: Export, install: Boolean) {
        thread(name = "EasyLink-verify") {
            val rejection = verifyApk(applicationContext, job.source, requireNotNull(job.apkVersion))
            runOnUiThread {
                if (pendingExport !== job) return@runOnUiThread
                if (rejection != null || !foreground || isFinishing) {
                    pendingExport = null
                    job.reply.success(rejection ?: "cancelled")
                } else if (install) {
                    launchInstaller(job)
                } else openPicker(job)
            }
        }
    }

    private fun launchInstaller(job: Export) {
        try {
            if (android.os.Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                awaitingInstallPermission = true
                startActivityForResult(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")), INSTALL_SETTINGS)
                return
            }
            val uri = androidx.core.content.FileProvider.getUriForFile(
                this, "$packageName.updates", job.source)
            startActivity(Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
        } catch (_: Exception) {
            awaitingInstallPermission = false
            pendingExport = null
            job.reply.success("unavailable")
            return
        }
        pendingExport = null
        job.reply.success("launched")
    }

    private fun openPicker(job: Export) {
        try {
            val picker = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                if (job.apkVersion == null) {
                    type = receivedMime(job.source)
                    putExtra(Intent.EXTRA_TITLE, job.source.name)
                } else {
                    type = "application/vnd.android.package-archive"
                    putExtra(Intent.EXTRA_TITLE, "EasyLink-${job.apkVersion}.apk")
                }
            }
            startActivityForResult(picker, job.requestCode)
        } catch (_: Exception) {
            pendingExport = null
            job.reply.error("picker_unavailable", "Unable to open document picker", null)
        }
    }

    private fun pickDocuments(reply: MethodChannel.Result, media: Boolean = false) {
        if (pendingPick != null) return reply.error("busy", null, null)
        pendingPick = reply
        try {
            // Photo Picker can expose a synthetic DISPLAY_NAME such as 34451.jpg.
            // Ask the document provider for the named original, with access only
            // to the user's selection. A numeric document name may be legitimate.
            val documents = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                if (media) putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            }
            try {
                startActivityForResult(documents, PICK_REQUEST)
            } catch (missing: ActivityNotFoundException) {
                if (!media) throw missing
                val fallback = ActivityResultContracts.PickMultipleVisualMedia().createIntent(
                    this, PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)
                )
                fallback.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                startActivityForResult(fallback, PICK_REQUEST)
            }
        } catch (_: Exception) {
            pendingPick = null
            reply.error("unavailable", null, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 0x4550) {
            val result = folderReply ?: return
            folderReply = null
            val folder = data?.data
            if (resultCode != RESULT_OK || folder == null) return result.success(null)
            try { result.success(replaceFolder(folder)) }
            catch (_: Exception) { result.error("folder", "Folder not writable", null) }
            return
        }
        if (requestCode == INSTALL_SETTINGS) {
            if (!awaitingInstallPermission) return
            awaitingInstallPermission = false
            val job = pendingExport ?: return
            // OEM settings screens do not agree on RESULT_OK. Check the actual grant.
            val allowed = try {
                android.os.Build.VERSION.SDK_INT >= 26 && packageManager.canRequestPackageInstalls()
            } catch (_: Exception) { false }
            if (allowed) {
                verifyUpdateFile(job, true)
            } else {
                pendingExport = null
                job.reply.success("denied")
            }
            return
        }
        if (requestCode == PICK_REQUEST) {
            val reply = pendingPick ?: return
            pendingPick = null
            val importer = shares
            when {
                resultCode == RESULT_CANCELED -> reply.success(null)
                resultCode != RESULT_OK || data == null || importer == null ->
                    reply.error("unreadable", null, null)
                else -> importer.pick(data, reply)
            }
            return
        }
        if (requestCode != EXPORT_REQUEST && requestCode != APK_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val job = pendingExport?.takeIf { it.requestCode == requestCode } ?: return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null || uri.scheme != "content" ||
            uri.authority?.substringAfterLast('@') == "$packageName.inbox") {
            pendingExport = null
            if (resultCode == RESULT_CANCELED) {
                if (job.apkVersion == null) job.reply.success(false) else job.reply.success("cancelled")
            } else job.reply.error("destination", "Invalid destination", null)
            return
        }
        thread(name = "EasyLink-export") {
            // The picker can remain open for a long time. Revalidate the source
            // immediately before copying to the user-selected document.
            val rejection = job.apkVersion?.let { verifyApk(applicationContext, job.source, it) }
            val copied = rejection == null && try {
                check(uri != job.saved)
                val stream = when {
                    job.saved != null -> requireNotNull(contentResolver.openInputStream(job.saved))
                    job.apkVersion != null -> checkedUpdateFile(cacheDir, job.source).inputStream()
                    else -> receivedFile(applicationContext, job.source.name).inputStream()
                }
                stream.use { input ->
                    checkNotNull(contentResolver.openOutputStream(uri)).use { output ->
                        input.copyTo(output, 64 * 1024)
                    }
                }
                true
            } catch (_: Exception) {
                false
            }
            runOnUiThread {
                if (pendingExport === job) {
                    pendingExport = null
                    when {
                        rejection != null -> job.reply.success(rejection)
                        !copied -> job.reply.error("copy_failed", "Could not save file", null)
                        job.apkVersion != null -> job.reply.success("saved")
                        else -> job.reply.success(true)
                    }
                }
            }
        }
    }

    // Acquire at most one Wi-Fi lock while the user is discovering peers.
    private fun updateLock(): Boolean {
        if (!foreground || !multicastRequested) {
            lock?.release()
            lock = null
            return true
        }
        if (lock != null) return true
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            ?: return false
        return try {
            lock = wifi.createMulticastLock("EasyLink:discovery").apply { acquire() }
            true
        } catch (_: SecurityException) {
            false
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode == 0x4550) {
            notifications?.success(grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED)
            notifications = null
        } else super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onStart() {
        super.onStart()
        foreground = true
        updateLock()
    }

    override fun onStop() {
        foreground = false
        updateLock()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        multicastRequested = false
        updateLock()
        vault?.close()
        vault = null
        notifications?.success(false)
        notifications = null
        SessionService.bridge?.setMethodCallHandler(null)
        SessionService.bridge = null
        SessionService.shutdown(this)
        copyWorker.execute { downloads.keys.toList().forEach { discardPending(it) } }
        historyWorker.execute {
            motionLeases.values.forEach { runCatching { it.close() } }
            motionLeases.clear()
        }
        historyWorker.shutdown()
        thumbnailWorker.shutdownNow()
        copyWorker.shutdown()
        shares?.close()
        shares = null
        settingsChannel?.setMethodCallHandler(null)
        settingsChannel = null
        channel?.setMethodCallHandler(null)
        channel = null
        updatesChannel?.setMethodCallHandler(null)
        updatesChannel = null
        filesChannel?.setMethodCallHandler(null)
        filesChannel = null
        window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        pendingPick?.error("detached", null, null)
        pendingPick = null
        awaitingInstallPermission = false
        pendingExport?.reply?.error("detached", "Activity closed", null)
        pendingExport = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
