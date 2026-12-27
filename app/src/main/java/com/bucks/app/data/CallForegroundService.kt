package com.bucks.app.data

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.bucks.app.MainActivity
import com.bucks.app.R

/**
 * Keeps an active voice/video call alive with a silent ongoing notification while the user switches to another app.
 * Requires FOREGROUND_SERVICE_MICROPHONE + RECORD_AUDIO granted before starting on Android 14+.
 */
class CallForegroundService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        val peer = intent?.getStringExtra(EXTRA_PEER)?.takeIf { it.isNotBlank() } ?: "Ongoing call"
        val callId = intent?.getStringExtra(EXTRA_CALL_ID).orEmpty()
        ensureChannel()
        val open = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            if (callId.isNotBlank()) putExtra(Push.EXTRA_ROUTE, "call/$callId")
        }
        val pi = PendingIntent.getActivity(this, NOTIF_ID, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val n = NotificationCompat.Builder(this, CH_ONGOING)
            .setSmallIcon(R.drawable.ic_stat_bucks)
            .setColor(0xFF811FF0.toInt())
            .setContentTitle(peer)
            .setContentText("Bucks call in progress · Tap to return")
            .setContentIntent(pi)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setSilent(true)
            .build()
        val hasMic = ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        if (!hasMic) {
            stopSelf()
            return START_NOT_STICKY
        }
        val started = runCatching {
            if (Build.VERSION.SDK_INT >= 30) startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            else startForeground(NOTIF_ID, n)
        }.isSuccess
        if (!started) stopSelf()
        return START_NOT_STICKY
    }

    private fun ensureChannel() {
        val nm = getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CH_ONGOING) != null) return
        val ch = NotificationChannel(CH_ONGOING, "Ongoing call", NotificationManager.IMPORTANCE_LOW).apply {
            description = "Shown silently while a Bucks voice or video call is active in the background."
            setSound(null, null)
            enableVibration(false)
        }
        nm.createNotificationChannel(ch)
    }

    companion object {
        private const val CH_ONGOING = "bucks_call_ongoing"
        private const val NOTIF_ID = 0x5199
        private const val ACTION_STOP = "com.bucks.app.CALL_FGS_STOP"
        private const val EXTRA_PEER = "peer"
        private const val EXTRA_CALL_ID = "call_id"

        fun start(ctx: Context, callId: String, peerName: String) {
            if (ContextCompat.checkSelfPermission(ctx, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
            val i = Intent(ctx, CallForegroundService::class.java).apply {
                putExtra(EXTRA_CALL_ID, callId)
                putExtra(EXTRA_PEER, peerName)
            }
            runCatching { ContextCompat.startForegroundService(ctx, i) }
        }

        fun stop(ctx: Context) {
            runCatching { ctx.stopService(Intent(ctx, CallForegroundService::class.java)) }
        }
    }
}
