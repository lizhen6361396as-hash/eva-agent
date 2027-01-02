package io.github.ccch1mneyyy.dsh_app.digitalhuman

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
import android.util.Log
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings

/**
 * Keeps the process up while the digital human is on screen, the same way the pet overlay
 * rides on the app's foreground service. Non-sticky: without Dart there is nothing to show.
 */
class DigitalHumanOverlayService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            DigitalHumanOverlay.hide()
            stopSelf()
            return START_NOT_STICKY
        }
        ensureChannel(this)
        val notification = notification(this)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            running = true
        } catch (e: Exception) {
            Log.w("DshDigitalHuman", "digital human service could not go foreground", e)
            running = false
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    companion object {
        private const val ACTION_STOP = "io.github.ccch1mneyyy.dsh_app.DIGITAL_HUMAN_STOP"
        private const val CHANNEL_ID = "eva-digital-human"
        private const val NOTIFICATION_ID = 3095

        @Volatile
        var running = false
            private set

        fun ensure(context: Context, on: Boolean) {
            if (on == running) return
            try {
                if (on) {
                    context.startForegroundService(Intent(context, DigitalHumanOverlayService::class.java))
                    running = true
                } else {
                    context.stopService(Intent(context, DigitalHumanOverlayService::class.java))
                    running = false
                }
            } catch (e: Exception) {
                // A vendor policy may refuse a background start; the window still lives with the process.
                Log.w("DshDigitalHuman", "digital human service ${if (on) "start" else "stop"} refused", e)
                running = false
            }
        }

        private fun ensureChannel(context: Context) {
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    AppStrings.get(context, R.string.digital_human_channel),
                    NotificationManager.IMPORTANCE_MIN,
                ).apply { setShowBadge(false) },
            )
        }

        private fun notification(context: Context): Notification {
            val open = PendingIntent.getActivity(
                context,
                NOTIFICATION_ID,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val hide = PendingIntent.getService(
                context,
                NOTIFICATION_ID + 1,
                Intent(context, DigitalHumanOverlayService::class.java).setAction(ACTION_STOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            return Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_dsh)
                .setContentTitle(AppStrings.APP_NAME)
                .setContentText(AppStrings.get(context, R.string.digital_human_running))
                .setOngoing(true)
                .setContentIntent(open)
                .addAction(
                    Notification.Action.Builder(
                        null,
                        AppStrings.get(context, R.string.digital_human_stop),
                        hide,
                    ).build(),
                )
                .build()
        }
    }
}
