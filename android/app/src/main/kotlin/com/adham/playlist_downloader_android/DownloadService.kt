package com.adham.playlist_downloader_android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

class DownloadService : Service() {
    private lateinit var backend: DownloaderBackend
    private var activeTitle = "Preparing downloads"
    private var activePhase = "Starting…"
    private var activeProgress = -1

    override fun onCreate() {
        super.onCreate()
        backend = (application as DownloaderApplication).backend
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_CANCEL -> {
                backend.cancel()
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                stopSelf()
                return START_NOT_STICKY
            }
        }
        startForeground(
            NOTIFICATION_ID,
            buildNotification(),
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            } else {
                0
            },
        )
        backend.setServiceListener(::handleBackendEvent)
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int) {
        backend.cancel()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun handleBackendEvent(type: String, data: Map<String, Any?>) {
        when (type) {
            "queue_started" -> {
                val rawItems = data["items"] as? List<*> ?: emptyList<Any?>()
                activeTitle = "Downloading ${rawItems.size} ${if (rawItems.size == 1) "video" else "videos"}"
                activePhase = "Preparing…"
                activeProgress = 0
            }
            "items_added" -> {
                val total = (data["total"] as? Number)?.toInt() ?: 1
                activeTitle = "Downloading $total ${if (total == 1) "video" else "videos"}"
            }
            "item_removed" -> {
                val remaining = (data["items"] as? List<*>)?.size ?: 0
                if (remaining == 0) return
                activeTitle = "Downloading $remaining ${if (remaining == 1) "video" else "videos"}"
            }
            "item_update" -> {
                val status = data["status"]?.toString()
                val video = data["video"] as? Map<*, *>
                if (status == "active") {
                    activeTitle = video?.get("title")?.toString() ?: "Downloading video"
                    activePhase = data["phase"]?.toString() ?: "Downloading…"
                    activeProgress = ((data["progress"] as? Number)?.toDouble() ?: 0.0).toInt()
                } else if (status == "failed") {
                    activePhase = "A video failed"
                } else if (status == "completed" || status == "skipped") {
                    activePhase = "Saved"
                }
            }
            "cancel_requested" -> {
                activePhase = "Cancelling…"
            }
            "queue_done" -> {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return
            }
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildNotification())
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val cancelIntent = Intent(this, DownloadService::class.java).apply { action = ACTION_CANCEL }
        val cancelPendingIntent = PendingIntent.getService(
            this,
            1,
            cancelIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_download)
            .setContentTitle(activeTitle)
            .setContentText(activePhase)
            .setContentIntent(contentIntent)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Cancel", cancelPendingIntent)
        if (activeProgress >= 0) {
            builder.setProgress(100, activeProgress.coerceIn(0, 100), activeProgress >= 100)
        } else {
            builder.setProgress(0, 0, true)
        }
        return builder.build()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Downloads",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Shows playlist download progress"
            setShowBadge(false)
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(channel)
    }

    override fun onDestroy() {
        backend.setServiceListener(null)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val CHANNEL_ID = "downloads"
        private const val NOTIFICATION_ID = 4101
        private const val ACTION_CANCEL = "com.adham.playlist_downloader.CANCEL"
        private const val ACTION_STOP = "com.adham.playlist_downloader.STOP"

        fun start(context: Context) {
            val intent = Intent(context, DownloadService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }
    }
}
