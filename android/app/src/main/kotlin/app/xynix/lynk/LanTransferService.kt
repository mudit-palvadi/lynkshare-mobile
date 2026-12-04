package app.xynix.lynk

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps one Nearby LAN transfer alive while the app is backgrounded.
 *
 * The service owns a partial wakelock and a low-importance progress
 * notification. The Dart engine updates the notification and stops the
 * service when the transfer finishes or fails.
 */
class LanTransferService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    companion object {
        const val ACTION_START = "app.xynix.lynk.LAN_START"
        const val ACTION_UPDATE = "app.xynix.lynk.LAN_UPDATE"
        const val ACTION_STOP = "app.xynix.lynk.LAN_STOP"
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_PROGRESS = "progress"
        const val EXTRA_MAX = "max"
        const val EXTRA_INDETERMINATE = "indeterminate"

        private const val CHANNEL_ID = "lynk_lan_transfer"
        private const val NOTIFICATION_ID = 0x4C41
    }

    override fun onCreate() {
        super.onCreate()
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                acquireWakeLock()
                startForeground(NOTIFICATION_ID, buildNotification(intent))
            }
            ACTION_UPDATE -> {
                // Re-promoting also satisfies a repeated startForegroundService.
                startForeground(NOTIFICATION_ID, buildNotification(intent))
            }
            ACTION_STOP -> stopService()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun stopService() {
        releaseWakeLock()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock =
            power
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "LynkShare:LAN")
                .apply {
                    setReferenceCounted(false)
                    acquire()
                }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager =
            getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel =
            NotificationChannel(
                CHANNEL_ID,
                "Nearby LAN transfers",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Progress for direct Nearby LAN transfers"
                setShowBadge(false)
            }
        manager.createNotificationChannel(channel)
    }

    @Suppress("DEPRECATION")
    private fun buildNotification(intent: Intent): Notification {
        val title = intent.getStringExtra(EXTRA_TITLE) ?: "Nearby LAN transfer"
        val text = intent.getStringExtra(EXTRA_TEXT) ?: "Transferring files"
        val progress = intent.getIntExtra(EXTRA_PROGRESS, 0)
        val max = intent.getIntExtra(EXTRA_MAX, 0)
        val indeterminate =
            intent.getBooleanExtra(EXTRA_INDETERMINATE, max <= 0)

        val launch =
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
        val flags =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
        val pending = PendingIntent.getActivity(this, 0, launch, flags)

        val builder =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, CHANNEL_ID)
            } else {
                Notification.Builder(this)
            }
        return builder
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setContentIntent(pending)
            .setProgress(max.coerceAtLeast(0), progress.coerceAtLeast(0), indeterminate)
            .build()
    }
}
