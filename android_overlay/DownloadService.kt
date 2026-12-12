package com.gary.m3u8_downloader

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
import android.os.IBinder
import android.os.PowerManager

/**
 * 前景服務：下載期間讓 App 行程保持存活，
 * 並持有 CPU / Wi-Fi 鎖，鎖定螢幕或切到其他 App 都不會中斷。
 * 實際下載仍在 Flutter（Dart）端執行。
 */
class DownloadService : Service() {
    companion object {
        private const val CHANNEL = "m3u8dl_download"
        private const val DONE_CHANNEL = "m3u8dl_done"
        private const val NOTIF_ID = 1001
        private var doneCounter = 2000

        @Volatile
        var running = false

        fun start(ctx: Context, title: String, text: String, progress: Int, detail: String = "") {
            val i = Intent(ctx, DownloadService::class.java)
                .putExtra("title", title)
                .putExtra("text", text)
                .putExtra("progress", progress)
                .putExtra("detail", detail)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ctx.startForegroundService(i)
            } else {
                ctx.startService(i)
            }
        }

        fun update(ctx: Context, title: String, text: String, progress: Int, detail: String = "") {
            if (!running) return
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(NOTIF_ID, buildProgress(ctx, title, text, progress, detail))
        }

        fun stop(ctx: Context) {
            ctx.stopService(Intent(ctx, DownloadService::class.java))
        }

        fun notifyDone(ctx: Context, title: String, text: String) {
            ensureChannels(ctx)
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(ctx, DONE_CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(ctx)
            }
            b.setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle(title)
                .setContentText(text)
                .setAutoCancel(true)
                .setContentIntent(openAppIntent(ctx))
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(doneCounter++, b.build())
        }

        private fun openAppIntent(ctx: Context): PendingIntent {
            val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName) ?: Intent()
            return PendingIntent.getActivity(
                ctx, 0, launch,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
        }

        private fun ensureChannels(ctx: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "下載進度", NotificationManager.IMPORTANCE_LOW)
            )
            nm.createNotificationChannel(
                NotificationChannel(DONE_CHANNEL, "下載完成", NotificationManager.IMPORTANCE_DEFAULT)
            )
        }

        fun buildProgress(
            ctx: Context, title: String, text: String, progress: Int, detail: String = ""
        ): Notification {
            ensureChannels(ctx)
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(ctx, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(ctx)
            }
            b.setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(openAppIntent(ctx))
            if (detail.isNotEmpty()) {
                b.setStyle(Notification.BigTextStyle().bigText(detail))
            }
            if (progress >= 0) {
                b.setProgress(100, progress, false)
            } else {
                b.setProgress(0, 0, true)
            }
            return b.build()
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = buildProgress(
            this,
            intent?.getStringExtra("title") ?: "下載中",
            intent?.getStringExtra("text") ?: "",
            intent?.getIntExtra("progress", -1) ?: -1,
            intent?.getStringExtra("detail") ?: ""
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIF_ID, n)
        }
        running = true
        acquireLocks()
        return START_NOT_STICKY
    }

    @Suppress("DEPRECATION")
    private fun acquireLocks() {
        if (wakeLock == null) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "m3u8dl:download").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
        if (wifiLock == null) {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            wifiLock = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "m3u8dl:wifi").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
    }

    override fun onDestroy() {
        running = false
        try { wakeLock?.takeIf { it.isHeld }?.release() } catch (_: Exception) {}
        try { wifiLock?.takeIf { it.isHeld }?.release() } catch (_: Exception) {}
        wakeLock = null
        wifiLock = null
        super.onDestroy()
    }

    // Android 15+：dataSync 前景服務有時間上限，到時必須停止，否則系統會讓 App 當掉
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }
}
