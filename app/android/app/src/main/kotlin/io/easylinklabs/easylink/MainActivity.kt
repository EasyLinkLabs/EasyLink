package io.easylinklabs.easylink

import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

private const val EXPORT_REQUEST = 0x454C
private data class Export(val source: File, val reply: MethodChannel.Result)

class MainActivity : FlutterActivity() {
    private var multicastRequested = false
    private var foreground = false
    private var lock: WifiManager.MulticastLock? = null
    private var channel: MethodChannel? = null
    private var filesChannel: MethodChannel? = null
    private var settingsChannel: MethodChannel? = null
    private var pendingExport: Export? = null

    private var shares: ShareBridge? = null
    private var vault: DeviceVault? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            shares?.enqueue(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        shares?.enqueue(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        vault = DeviceVault(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        shares = ShareBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        settingsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "io.easylinklabs.easylink/settings"
        ).also { bridge ->
            bridge.setMethodCallHandler { call, reply ->
                if (call.method != "open") {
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
        filesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "io.easylinklabs.easylink/files"
        ).also { bridge ->
            bridge.setMethodCallHandler { call, reply ->
                when (call.method) {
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
        try {
            val picker = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = receivedMime(source)
                putExtra(Intent.EXTRA_TITLE, source.name)
            }
            pendingExport = Export(source, reply)
            startActivityForResult(picker, EXPORT_REQUEST)
        } catch (_: Exception) {
            pendingExport = null
            reply.error("picker_unavailable", "Unable to open document picker", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != EXPORT_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val job = pendingExport ?: return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null || uri.scheme != "content" ||
            uri.authority?.substringAfterLast('@') == "$packageName.inbox") {
            pendingExport = null
            if (resultCode == RESULT_CANCELED) job.reply.success(false)
            else job.reply.error("destination", "Invalid destination", null)
            return
        }
        thread(name = "EasyLink-export") {
            val copied = try {
                receivedFile(applicationContext, job.source.name).inputStream().use { input ->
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
        vault?.close()
        vault = null
        shares?.close()
        shares = null
        settingsChannel?.setMethodCallHandler(null)
        settingsChannel = null
        channel?.setMethodCallHandler(null)
        channel = null
        filesChannel?.setMethodCallHandler(null)
        filesChannel = null
        pendingExport?.reply?.error("detached", "Activity closed", null)
        pendingExport = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
