package com.vroq.vroq_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps the app process in the foreground while an export or a media tool
 * job runs, so Android does not stop it when the user switches apps. It
 * does no work itself: the bridges run Media3 and call [update] with the
 * progress, which is shown in a notification with a Cancel action.
 *
 * Android 15+ uses the "mediaProcessing" type, Android 14 "dataSync".
 * Without notification permission the service still runs; only the
 * notification is hidden.
 */
class ExportService : Service() {
    companion object {
        private const val CHANNEL_ID = "vroq_export"
        private const val NOTIFICATION_ID = 0x7623
        private const val ACTION_CANCEL = "com.vroq.vroq_mobile.EXPORT_CANCEL"
        private const val EXTRA_TITLE = "title"
        private const val MIN_UPDATE_MS = 500L

        /** Called on the main thread when the notification's Cancel is tapped. */
        @Volatile
        var onCancel: (() -> Unit)? = null

        /** True from [start] to [stop]: one export or tool job at a time. */
        @Volatile
        var active = false
            private set

        /** Notification heading; null means "Exporting". Cleared by [stop]. */
        @Volatile
        var label: String? = null

        private var lastUpdate = 0L
        private var lastPercent = -1

        fun start(context: Context, title: String) {
            active = true
            lastPercent = -1
            val intent = Intent(context, ExportService::class.java).putExtra(EXTRA_TITLE, title)
            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (ignored: Exception) {
                // Not allowed right now (e.g. app in background): the job
                // still runs, just without the foreground guarantee.
            }
        }

        fun stop(context: Context) {
            active = false
            onCancel = null
            label = null
            context.stopService(Intent(context, ExportService::class.java))
            NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID)
        }

        /** Shows [percent] (0..100) in the notification, at most twice a second. */
        fun update(context: Context, title: String, percent: Int) {
            val now = System.currentTimeMillis()
            if (percent == lastPercent || now - lastUpdate < MIN_UPDATE_MS) return
            lastUpdate = now
            lastPercent = percent
            notifyIfAllowed(context, build(context, title, percent))
        }

        @SuppressLint("MissingPermission")
        private fun notifyIfAllowed(context: Context, n: Notification) {
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                return
            }
            try {
                NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, n)
            } catch (ignored: Exception) {
            }
        }

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel(CHANNEL_ID) != null) return
            val name = if (java.util.Locale.getDefault().language == "tr") "Dışa aktarma" else "Export"
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, name, NotificationManager.IMPORTANCE_LOW).apply {
                    setShowBadge(false)
                },
            )
        }

        private fun build(context: Context, title: String, percent: Int): Notification {
            ensureChannel(context)
            val tr = java.util.Locale.getDefault().language == "tr"
            val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?.let {
                    PendingIntent.getActivity(
                        context, 0, it,
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                    )
                }
            val cancel = PendingIntent.getService(
                context, 1,
                Intent(context, ExportService::class.java).setAction(ACTION_CANCEL),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            return NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_sys_upload)
                .setContentTitle(label ?: if (tr) "Dışa aktarılıyor" else "Exporting")
                .setContentText(if (percent >= 0) "$title · $percent%" else title)
                .setProgress(100, percent.coerceAtLeast(0), percent < 0)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setContentIntent(open)
                .addAction(0, if (tr) "İptal" else "Cancel", cancel)
                .build()
        }
    }

    private val main = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_CANCEL) {
            main.post { onCancel?.invoke() }
            return START_NOT_STICKY
        }
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "VROQ"
        val type = when {
            Build.VERSION.SDK_INT >= 35 -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
            Build.VERSION.SDK_INT >= 29 -> ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            else -> 0
        }
        try {
            ServiceCompat.startForeground(this, NOTIFICATION_ID, build(this, title, -1), type)
        } catch (e: Exception) {
            // E.g. the foreground start was refused: run as a normal service.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Android 15 limits how long a mediaProcessing service may run.
        main.post { onCancel?.invoke() }
        stopSelf()
    }

    override fun onDestroy() {
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
