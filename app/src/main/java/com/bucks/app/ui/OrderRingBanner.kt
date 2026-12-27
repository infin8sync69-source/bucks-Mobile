package com.bucks.app.ui

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.PendingShopOrder
import com.bucks.app.data.Push
import com.bucks.app.ui.components.Gutter
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.SmallButton
import com.bucks.app.ui.theme.CtaAccept

/**
 * Global floating ring banner for actionable `PLACED` shop orders (delivery, pickup, ship, or assigned).
 * Loops `R.raw.ride_request` + vibration until the merchant opens the order, snoozes for 30 s, or leaves the app
 * (when `CH_ORDER_RING` takes over).
 */
@Composable
fun OrderRingBanner(
    order: PendingShopOrder,
    extraCount: Int,
    onOpen: () -> Unit,
    onSnooze: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val ctx = LocalContext.current
    DisposableEffect(order.id) {
        Push.orderBannerActive = true
        val player = runCatching {
            MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                ctx.resources.openRawResourceFd(R.raw.ride_request)?.use { afd ->
                    setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                }
                isLooping = true
                prepare()
                start()
            }
        }.getOrNull()
        val vib = runCatching {
            val v: Vibrator = if (Build.VERSION.SDK_INT >= 31) {
                (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                ctx.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            val pattern = longArrayOf(0, 600, 300, 600, 1200)
            if (Build.VERSION.SDK_INT >= 26) v.vibrate(VibrationEffect.createWaveform(pattern, 0))
            else @Suppress("DEPRECATION") v.vibrate(pattern, 0)
            v
        }.getOrNull()
        onDispose {
            Push.orderBannerActive = false
            runCatching { player?.stop() }
            runCatching { player?.release() }
            runCatching { vib?.cancel() }
        }
    }

    val modeLabel = when (order.deliveryMode) {
        "PICKUP" -> "Pickup"
        "SHIP" -> "Ship"
        "SELF_DELIVERY" -> "Self-delivery"
        "STORE_RIDER" -> "Store rider"
        else -> "Delivery"
    }

    Surface(
        modifier = modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 8.dp),
        shape = RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(2.dp, CtaAccept),
        shadowElevation = 10.dp,
    ) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(
                    Modifier.size(42.dp).clip(CircleShape).background(CtaAccept.copy(alpha = 0.16f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Rounded.NotificationsActive, null, tint = CtaAccept, modifier = Modifier.size(22.dp))
                }
                Column(Modifier.weight(1f)) {
                    Text(
                        if (extraCount > 0) "New order (+$extraCount more) · ₹${order.subtotal}" else "New order · ₹${order.subtotal}",
                        style = MaterialTheme.typography.titleMedium,
                        maxLines = 1,
                    )
                    Muted("${order.listingTitle} · $modeLabel", maxLines = 1)
                }
            }
            Muted("${order.buyerName}: ${order.linesSummary}", maxLines = 2)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SmallButton("Open & accept", Modifier.weight(1f), onClick = onOpen)
                SmallButton("Snooze 30s", tonal = true, onClick = onSnooze)
            }
        }
    }
}
