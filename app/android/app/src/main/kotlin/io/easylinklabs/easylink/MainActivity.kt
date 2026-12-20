package io.easylinklabs.easylink

import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.util.PathUtils
import java.io.File
import java.net.URLConnection
import kotlin.concurrent.thread

private const val EXPORT_REQUEST = 0x454C
private data class Export(val source: File, val reply: MethodChannel.Result)

class MainActivity : FlutterActivity() {
    private var multicastRequested = false
    private var foreground = false
    private var lock: WifiManager.MulticastLock? = null
    private var channel: MethodChannel? = null
    private var filesChannel: MethodChannel? = null
    private var pendingExport: Export? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        filesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "io.easylinklabs.easylink/files"
        ).also { bridge ->
            bridge.setMethodCallHandler { call, reply ->
                if (call.method == "export") exportFile(call.arguments as? String, reply)
                else reply.notImplemented()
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

    // Only flat, received files can be copied out of the private documents directory.
    private fun exportFile(path: String?, reply: MethodChannel.Result) {
        if (pendingExport != null) return reply.error("busy", "Export in progress", null)
        try {
            val docs = File(PathUtils.getDataDirectory(applicationContext)).canonicalFile
            val source = path?.let { File(it) }?.takeIf { it.isAbsolute }?.canonicalFile
            if (source == null || source.parentFile != File(docs, "EasyLink") || !source.isFile) {
                return reply.error("invalid_file", "Received file unavailable", null)
            }
            val picker = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = URLConnection.guessContentTypeFromName(source.name) ?: "application/octet-stream"
                putExtra(Intent.EXTRA_TITLE, source.name)
            }
            pendingExport = Export(source, reply)
            startActivityForResult(picker, EXPORT_REQUEST)
        } catch (_: Exception) {
            pendingExport = null
            reply.error("picker", "Unable to open document picker", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != EXPORT_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val job = pendingExport ?: return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null || uri.scheme != "content") {
            pendingExport = null
            if (resultCode == RESULT_CANCELED) job.reply.success(false)
            else job.reply.error("destination", "Invalid destination", null)
            return
        }
        thread(name = "EasyLink-export") {
            val copied = try {
                check(job.source.canonicalFile == job.source)
                job.source.inputStream().use { input ->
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
                    if (copied) job.reply.success(true)
                    else job.reply.error("copy_failed", "Could not save file", null)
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
        channel?.setMethodCallHandler(null)
        channel = null
        filesChannel?.setMethodCallHandler(null)
        filesChannel = null
        pendingExport?.reply?.error("detached", "Activity closed", null)
        pendingExport = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
