package io.easylinklabs.easylink

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.PowerManager
import io.flutter.plugin.common.MethodChannel

/** Lives only as long as a user-started task. Never restart capture after process death. */
class SessionService : Service() {
    companion object {
        private const val ID = 190
        private const val CHANNEL = "easylink.active"
        private var current: SessionService? = null
        private var desired: Map<*, *> = emptyMap<Any, Any>()
        private var pending = mutableListOf<MethodChannel.Result>()
        var bridge: MethodChannel? = null

        private fun finish(ok: Boolean) {
            val replies = pending
            pending = mutableListOf()
            replies.forEach { it.success(ok) }
        }

        fun update(context: Context, data: Map<*, *>, visible: Boolean, reply: MethodChannel.Result) {
            val mask = data["mask"] as? Int ?: 0
            if (mask == 0) {
                shutdown(context)
                reply.success(false)
                return
            }
            val previous = desired["mask"] as? Int ?: 0
            if (!visible && (current == null || mask and previous != mask)) {
                reply.success(false)
                return
            }
            desired = data
            pending.add(reply)
            val service = current
            if (service != null) {
                service.render()
                return
            }
            // startService is called only while the activity is visible. Promote
            // immediately in onStartCommand, with no sticky restart.
            try {
                if (context.startService(Intent(context, SessionService::class.java)) == null) shutdown(context)
            } catch (_: Exception) { shutdown(context) }
        }

        fun shutdown(context: Context) {
            desired = emptyMap<Any, Any>()
            current?.release()
            current = null
            finish(false)
            context.stopService(Intent(context, SessionService::class.java))
        }
    }

    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action != null) {
            if (current === this) bridge?.invokeMethod(intent.action!!, null) else stopSelf()
        } else {
            current = this
            render()
        }
        return START_NOT_STICKY
    }

    private fun release() {
        wake?.let { if (it.isHeld) it.release() }
        wifi?.let { if (it.isHeld) it.release() }
        wake = null
        wifi = null
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    private fun stopTasks() {
        bridge?.invokeMethod("stopAll", null)
        shutdown(this)
    }
    override fun onTimeout(startId: Int, fgsType: Int) = stopTasks()
    override fun onTaskRemoved(rootIntent: Intent?) = stopTasks()
    override fun onDestroy() {
        if (current === this) {
            current = null
            bridge?.invokeMethod("stopAll", null)
        }
        release()
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun render() {
        val data = desired
        val mask = data["mask"] as? Int ?: 0
        if (mask == 0) return shutdown(this)
        try {
            val manager = requireNotNull(getSystemService(NotificationManager::class.java))
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                manager.createNotificationChannel(NotificationChannel(CHANNEL, "EasyLink", NotificationManager.IMPORTANCE_LOW))
                Notification.Builder(this, CHANNEL)
            } else Notification.Builder(this)
            if (mask and 6 != 0) {
                check(manager.areNotificationsEnabled())
                if (Build.VERSION.SDK_INT >= 26) check(requireNotNull(manager.getNotificationChannel(CHANNEL)).importance != NotificationManager.IMPORTANCE_NONE)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            builder.setSmallIcon(android.R.drawable.stat_sys_upload)
                .setContentTitle("EasyLink").setContentText(data["text"] as String)
                .setContentIntent(PendingIntent.getActivity(this, ID,
                    Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), flags))
                .setOngoing(true).setOnlyAlertOnce(true)
            if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            for (key in listOf("stopMedia", "mute", "cameraOff", "cancelFiles")) {
                val title = data[key] as? String ?: continue
                val action = PendingIntent.getService(this, ID, Intent(this, SessionService::class.java).setAction(key), flags)
                builder.addAction(0, title, action)
            }
            val note = builder.build()
            if (Build.VERSION.SDK_INT >= 29) {
                var types = if (mask and 1 != 0) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
                if (Build.VERSION.SDK_INT >= 30) {
                    if (mask and 2 != 0) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                    if (mask and 4 != 0) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                }
                startForeground(ID, note, types)
            } else startForeground(ID, note)
            if (wake == null) {
                wake = requireNotNull(getSystemService(PowerManager::class.java))
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "EasyLink:active").apply { acquire() }
                wifi = requireNotNull(applicationContext.getSystemService(WifiManager::class.java))
                    .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "EasyLink:transfer").apply { acquire() }
            }
            finish(true)
        } catch (_: Exception) {
            bridge?.invokeMethod("unavailable", null)
            shutdown(this)
        }
    }
}
