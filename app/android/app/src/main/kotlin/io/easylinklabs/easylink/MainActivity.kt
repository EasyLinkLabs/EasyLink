package io.easylinklabs.easylink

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
private class Export(val source: File, val reply: MethodChannel.Result, val apkVersion: String? = null) {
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
                    "folder" -> reply.success(folderPrefs.getString("title", null))
                    "chooseFolder" -> chooseFolder(reply)
                    "resetFolder" -> { replaceFolder(null); reply.success(null) }
                    "copyToFolder" -> copyToFolder(call.arguments as? String, reply)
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
        if (old != null && old != uri?.toString()) {
            runCatching { contentResolver.releasePersistableUriPermission(Uri.parse(old), flags) }
        }
        return title
    }

    private fun copyToFolder(name: String?, reply: MethodChannel.Result) {
        val target = folderPrefs.getString("uri", null) ?: return reply.success(true)
        copyWorker.execute {
            val ok = runCatching {
                val source = receivedFile(applicationContext, requireNotNull(name))
                val tree = Uri.parse(target)
                val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
                val dest = requireNotNull(DocumentsContract.createDocument(contentResolver, parent, receivedMime(source), source.name))
                try {
                    source.inputStream().use { input ->
                        requireNotNull(contentResolver.openOutputStream(dest)).use { output ->
                            check(input.copyTo(output) == source.length())
                        }
                    }
                } catch (failure: Exception) {
                    runCatching { DocumentsContract.deleteDocument(contentResolver, dest) }
                    throw failure
                }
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
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                if (media) putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }, PICK_REQUEST)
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
                val source = if (job.apkVersion == null) receivedFile(applicationContext, job.source.name)
                    else checkedUpdateFile(cacheDir, job.source)
                source.inputStream().use { input ->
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
