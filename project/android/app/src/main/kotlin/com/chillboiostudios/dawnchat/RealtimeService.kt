package com.chillboiostudios.dawnchat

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
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Foreground service keeping the process — and with it the realtime
 * websocket — alive while the app is backgrounded.
 *
 * Android otherwise suspends the process within seconds of backgrounding
 * (aggressive OEM builds even sooner), blackholing every realtime event
 * until the user returns. The socket itself lives in the Flutter isolate;
 * this service only needs to exist for the OS to keep the process running.
 * The notification is the mandatory foreground-service disclosure, kept at
 * minimum importance so it stays silent and out of the status bar.
 */
class RealtimeService : Service() {
    companion object {
        private const val ACTION_START = "dawnchat.realtime.START"
        private const val ACTION_STOP = "dawnchat.realtime.STOP"
        private const val NOTIFICATION_ID = 68
        private const val CHANNEL_ID = "dawnchat_realtime"

        fun start(context: Context) {
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, RealtimeService::class.java).setAction(ACTION_START),
                )
            } catch (_: IllegalStateException) {}
        }

        fun stop(context: Context) {
            try {
                context.startService(
                    Intent(context, RealtimeService::class.java).setAction(ACTION_STOP),
                )
            } catch (_: IllegalStateException) {}
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Background connection",
                NotificationManager.IMPORTANCE_MIN,
            ),
        )
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                buildNotification(),
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                } else {
                    0
                },
            )

            ACTION_STOP -> {
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
                stopSelf(startId)
            }
        }
        // Killed foreground services get recreated by the OS — a process
        // restart is exactly what a keepalive service wants.
        return START_STICKY
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this,
            0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("DawnChat")
            .setContentText("Connected — messages arrive instantly.")
            .setContentIntent(open)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setForegroundServiceBehavior(
                NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE,
            )
            .build()
    }
}
