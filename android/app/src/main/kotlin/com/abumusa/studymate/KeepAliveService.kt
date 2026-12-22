package com.abumusa.studymate

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * "মেসেজ সাথে সাথে আনো": কিছু ফোন (যেমন MEIZU) অ্যাপ থেকে বের হওয়ার ১৫ সেকেন্ড পরেই অ্যাপ থামিয়ে দেয়,
 * তখন আসা মেসেজ হারিয়ে যায়। এই সার্ভিস চালু থাকলে ফোন অ্যাপকে থামায় না। কোনো কাজ করে না, তাই ব্যাটারি কম লাগে।
 * সেটিং: lib/study_chat/background_access.dart (Profile → চ্যাট বাবল)।
 */
class KeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val bn = prefs(this).getString("flutter.app_language", "en") == "bn"
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Message connection", NotificationManager.IMPORTANCE_MIN).apply {
                    setShowBadge(false) // আইকনের লাল চিহ্ন শুধু মেসেজের জন্য
                    lockscreenVisibility = Notification.VISIBILITY_SECRET
                }
            )
        }
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, RootActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        val n = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(com.abumusa.chat_bubbles.R.drawable.ic_stat_chat)
            .setContentTitle(if (bn) "মেসেজের জন্য প্রস্তুত" else "Ready for messages")
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .setShowWhen(false)
            .setSilent(true)
            .setOngoing(true)
            .setContentIntent(open)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(ID, n)
            }
        } catch (e: Exception) {
            Log.e(TAG, "foreground", e)
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    companion object {
        private const val TAG = "KeepAlive"
        private const val CHANNEL = "message_connection"
        private const val ID = 4243

        private fun prefs(ctx: Context) =
            ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

        /** সেটিং চালু থাকলে আর অ্যাপ লুকানো না থাকলে চলে, নইলে বন্ধ */
        fun sync(ctx: Context) {
            val i = Intent(ctx, KeepAliveService::class.java)
            try {
                if (prefs(ctx).getBoolean("flutter.chat_keep_alive", false) && !AppHide.isOn(ctx)) {
                    ContextCompat.startForegroundService(ctx, i)
                } else {
                    ctx.stopService(i)
                }
            } catch (e: Exception) {
                Log.e(TAG, "sync", e) // পেছন থেকে চালু করা না গেলে অ্যাপ পরের বার খুললে চালু হবে
            }
        }
    }
}

/** ফোন চালু হওয়া বা অ্যাপ আপডেটের পরে আবার চালু */
class KeepAliveReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            KeepAliveService.sync(ctx)
        }
    }
}
