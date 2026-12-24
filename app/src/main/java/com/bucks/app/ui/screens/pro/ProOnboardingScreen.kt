package com.bucks.app.ui.screens.pro

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.ProPlan
import com.bucks.app.data.ProState
import com.bucks.app.data.createProOrder
import com.bucks.app.data.verifyProPayment
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.findActivity
import com.bucks.app.ui.pro.RazorpayBridge
import com.bucks.app.ui.screens.manage.licenceDay
import com.bucks.app.ui.theme.accent
import com.bucks.app.ui.theme.status
import kotlinx.coroutines.launch

/**
 * Single unified Bucks Pro model:
 *  - Free for everyone up to the first 100 orders (shop orders + driver tasks + vehicle bookings).
 *  - Monthly subscription applies after 100 orders: ₹499/mo · ₹2,499/6 mo (Save 16%) · ₹4,499/12 mo (Save 25%).
 * Unlocks listing businesses/services AND attaching vehicles for delivery/rides.
 */
@Composable
fun ProOnboardingScreen(
    vm: BucksViewModel,
    onBack: () -> Unit,
    onProducts: () -> Unit,
    onServices: () -> Unit,
    onBucksId: () -> Unit,
    onAttachBike: () -> Unit = {},
    gateReason: String? = null,
    @Suppress("UNUSED_PARAMETER") initialTrack: String = "BUSINESS",
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val status = ProState.status
    val access = ProState.access
    val active = access.isPro
    val paidActive = access.paidActive
    val validTillIso = status?.validTill
    val trackPlans = ProState.plansFor("BUSINESS")
    var selectedCode by remember(trackPlans) {
        mutableStateOf(
            trackPlans.firstOrNull { it.months == 6 }?.code
                ?: trackPlans.firstOrNull()?.code
                ?: "PRO_6M"
        )
    }
    val selectedPlan = trackPlans.firstOrNull { it.code == selectedCode } ?: trackPlans.firstOrNull()
    var busy by remember { mutableStateOf(false) }
    var statusMsg by remember { mutableStateOf<String?>(null) }
    var errorMsg by remember { mutableStateOf<String?>(null) }
    var showRenew by remember { mutableStateOf(false) }

    LaunchedEffect(vm.social.me?.id) {
        if (vm.social.me != null) ProState.refresh()
    }
    DisposableEffect(Unit) {
        onDispose { RazorpayBridge.clear() }
    }

    fun openPaymentLink(plan: ProPlan) {
        val url = plan.paymentLinkUrl
        val bucksId = vm.social.me?.shortCode?.takeIf { it.isNotBlank() }
        if (bucksId != null) {
            runCatching {
                (ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
                    .setPrimaryClip(ClipData.newPlainText("Bucks ID", bucksId))
            }
        }
        runCatching {
            ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            errorMsg = null
            statusMsg = if (bucksId != null) {
                "Opened razorpay.me/@buckstech/${plan.rupees} · Bucks ID ($bucksId) copied to paste in payment note."
            } else {
                "Opened razorpay.me/@buckstech/${plan.rupees}."
            }
        }.onFailure {
            errorMsg = "Couldn't open browser for $url"
        }
    }

    fun startPayment(plan: ProPlan) {
        val activity = ctx.findActivity()
        if (activity == null) {
            openPaymentLink(plan)
            return
        }
        if (vm.social.me == null) {
            errorMsg = "Please sign in with your phone number first."
            return
        }
        busy = true
        errorMsg = null
        statusMsg = "Connecting to Razorpay…"
        scope.launch {
            runCatching { Backend.createProOrder(plan.code) }
                .onSuccess { order ->
                    statusMsg = "Opening Razorpay Checkout…"
                    RazorpayBridge.startCheckout(
                        activity = activity,
                        order = order,
                        onPaid = { oid, pid, sig ->
                            statusMsg = "Verifying payment…"
                            scope.launch {
                                runCatching { Backend.verifyProPayment(oid, pid, sig) }
                                    .onSuccess { res ->
                                        ProState.markActive(
                                            "BUSINESS",
                                            res.planCode ?: plan.code,
                                            res.planLabel ?: plan.label,
                                            res.validTill
                                        )
                                        busy = false
                                        statusMsg = null
                                        showRenew = false
                                        vm.toast("Bucks Pro activated! Businesses & vehicles unlocked.")
                                    }
                                    .onFailure { e ->
                                        busy = false
                                        statusMsg = null
                                        errorMsg = e.message ?: "Payment received, verifying on server. Check back in a minute."
                                    }
                            }
                        },
                        onFail = { _, msg ->
                            busy = false
                            statusMsg = null
                            errorMsg = msg
                        }
                    )
                }
                .onFailure {
                    busy = false
                    openPaymentLink(plan)
                }
        }
    }

    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar("Bucks Pro", onBack = onBack)
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState())
                .padding(horizontal = Gutter)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (!gateReason.isNullOrBlank() && !active) {
                Surface(
                    shape = RoundedCornerShape(16.dp),
                    color = MaterialTheme.colorScheme.secondaryContainer,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Icon(Icons.Rounded.Lock, null, tint = MaterialTheme.colorScheme.onSecondaryContainer, modifier = Modifier.size(20.dp))
                        Text(gateReason, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSecondaryContainer)
                    }
                }
            }

            // Unified Bucks Pro Hero Card
            Column(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp))
                    .background(Brush.linearGradient(listOf(Color(0xFF18181B), Color(0xFF3A0A8C), Color(0xFF6D28D9))))
                    .padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.WorkspacePremium, null, tint = Color(0xFFFDE047), modifier = Modifier.size(26.dp))
                    Text(
                        when {
                            paidActive -> "Bucks Pro Active"
                            active -> "Bucks Pro · Free (${access.ordersUsed}/${access.freeOrdersLimit})"
                            else -> "100 Free Orders Used"
                        },
                        style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold),
                        color = Color.White,
                        modifier = Modifier.semantics { heading() }
                    )
                }
                Text(
                    when {
                        paidActive -> {
                            val valid = validTillIso?.let { licenceDay(it) } ?: "Active"
                            "Valid till $valid. Unlocks unlimited businesses, services & vehicles on your Bucks Pro ID."
                        }
                        active -> {
                            "Every account gets the first ${access.freeOrdersLimit} orders FREE (${access.ordersRemaining} left). Only after ${access.freeOrdersLimit} orders do you choose a monthly plan (from ₹499/mo)."
                        }
                        else -> {
                            "You have completed ${access.ordersUsed} free orders! Subscribe to Bucks Pro (from ₹499/mo) to continue listing businesses & attaching vehicles."
                        }
                    },
                    style = MaterialTheme.typography.bodyMedium,
                    color = Color.White.copy(alpha = 0.88f)
                )
                if (!paidActive) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 4.dp)) {
                        ProBenefit("First ${access.freeOrdersLimit} orders FREE — start right away")
                        ProBenefit("List Products or Services with 0% commission")
                        ProBenefit("Attach vehicles with custom base & per-km rates")
                        ProBenefit("Direct UPI & COD orders + 3 km ring alerts")
                        ProBenefit("After ${access.freeOrdersLimit} orders: ₹499/mo (save up to 25%)")
                    }
                }
            }

            // Free 100-order starter quota progress card
            if (!paidActive) {
                val limit = access.freeOrdersLimit.coerceAtLeast(1)
                val fraction = (access.ordersUsed.toFloat() / limit.toFloat()).coerceIn(0f, 1f)
                Surface(
                    shape = RoundedCornerShape(20.dp),
                    color = if (active) MaterialTheme.status.goodTint else MaterialTheme.colorScheme.secondaryContainer,
                    border = BorderStroke(1.5.dp, if (active) MaterialTheme.status.good else MaterialTheme.accent.colour),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(
                                if (active) Icons.Rounded.Verified else Icons.Rounded.CardMembership,
                                null,
                                tint = if (active) MaterialTheme.status.good else MaterialTheme.accent.colour,
                                modifier = Modifier.size(22.dp)
                            )
                            Text(
                                if (active) "Free Starter Tier · ${access.ordersRemaining} of ${access.freeOrdersLimit} left"
                                else "Free limit reached (${access.ordersUsed}/${access.freeOrdersLimit})",
                                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold),
                                color = if (active) MaterialTheme.status.good else MaterialTheme.colorScheme.onSecondaryContainer
                            )
                        }
                        LinearProgressIndicator(
                            progress = { fraction },
                            modifier = Modifier.fillMaxWidth().height(8.dp).clip(CircleShape),
                            color = if (active) MaterialTheme.status.good else MaterialTheme.colorScheme.error,
                            trackColor = MaterialTheme.colorScheme.surface.copy(alpha = 0.6f)
                        )
                        Text(
                            if (active) "${access.ordersUsed} of ${access.freeOrdersLimit} orders used · No payment required until you cross ${access.freeOrdersLimit} orders."
                            else "Choose a monthly package below to unlock unlimited orders, new listings & vehicles.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                    }
                }
            }

            if (active) {
                Text("Start earning", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 4.dp))
                ProActionRow(Icons.Rounded.Storefront, stringResource(R.string.pro_onb_business), stringResource(R.string.pro_onb_business_sub), onProducts)
                ProActionRow(Icons.Rounded.Handyman, stringResource(R.string.pro_onb_skill), stringResource(R.string.pro_onb_skill_sub), onServices)
                ProActionRow(Icons.Rounded.TwoWheeler, "Attach vehicle", "Set base & per-km rates · 3 km alerts", onAttachBike)
                ProActionRow(Icons.Rounded.QrCode2, stringResource(R.string.pro_onb_s3_cta), "View your Bucks Pro ID & quota status", onBucksId)

                if (!showRenew) {
                    GhostButton(
                        if (paidActive) "Extend with 6 or 12 month discount" else "View monthly plans (after ${access.freeOrdersLimit} orders)",
                        Modifier.padding(top = 6.dp)
                    ) { showRenew = true }
                }
            }

            // Single 3-package Razorpay selector (1 mo · 6 mo · 12 mo)
            if (!active || showRenew) {
                Text(
                    if (paidActive) "Extend & save (stacks on current validity)"
                    else "Monthly subscription plans (₹499/mo+)",
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.padding(top = 4.dp)
                )
                trackPlans.forEach { plan ->
                    val selected = plan.code == selectedCode
                    Surface(
                        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                            .clickable(enabled = !busy) { selectedCode = plan.code },
                        shape = RoundedCornerShape(18.dp),
                        color = if (selected) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.surface,
                        border = BorderStroke(
                            if (selected) 2.dp else 1.dp,
                            if (selected) MaterialTheme.accent.colour else MaterialTheme.colorScheme.outlineVariant
                        )
                    ) {
                        Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                            RadioButton(selected = selected, onClick = null)
                            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text(plan.label, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold))
                                    plan.badge?.let { b ->
                                        Surface(shape = CircleShape, color = MaterialTheme.status.goodTint) {
                                            Text(
                                                b,
                                                style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.Bold),
                                                color = MaterialTheme.status.good,
                                                modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp)
                                            )
                                        }
                                    }
                                }
                                Muted("₹${plan.perMonthRupees}/month · GST included")
                            }
                            Column(horizontalAlignment = Alignment.End) {
                                val fullTotal = 499 * plan.months
                                if (plan.months > 1 && fullTotal > plan.rupees) {
                                    Text(
                                        "₹$fullTotal",
                                        style = MaterialTheme.typography.labelSmall.copy(textDecoration = TextDecoration.LineThrough),
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                                Text(
                                    "₹${plan.rupees}",
                                    style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold)
                                )
                            }
                        }
                    }
                }

                statusMsg?.let {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(top = 4.dp)) {
                        CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                        Muted(it)
                    }
                }
                errorMsg?.let {
                    Surface(
                        shape = RoundedCornerShape(14.dp),
                        color = MaterialTheme.colorScheme.errorContainer,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onErrorContainer, modifier = Modifier.padding(12.dp))
                    }
                }

                if (selectedPlan != null) {
                    PrimaryButton(
                        text = if (busy) "Processing…" else "Pay ₹${selectedPlan.rupees} · razorpay.me/@buckstech",
                        enabled = !busy,
                        modifier = Modifier.padding(top = 4.dp),
                        onClick = { startPayment(selectedPlan) }
                    )
                    GhostButton(
                        text = "Open razorpay.me/@buckstech/${selectedPlan.rupees} directly",
                        enabled = !busy,
                        modifier = Modifier.padding(top = 2.dp),
                        onClick = { openPaymentLink(selectedPlan) }
                    )
                }
                Row(
                    Modifier.fillMaxWidth().padding(top = 2.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Rounded.VerifiedUser, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.width(6.dp))
                    Muted("No auto-debit · razorpay.me/@buckstech · UPI, Cards, NetBanking")
                }
            }
        }
    }
}

@Composable
private fun ProBenefit(text: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(
            Modifier.size(18.dp).clip(CircleShape).background(Color(0xFF22C55E).copy(alpha = 0.25f)),
            contentAlignment = Alignment.Center
        ) {
            Icon(Icons.Rounded.Check, null, Modifier.size(12.dp), tint = Color(0xFF86EFAC))
        }
        Text(text, style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.94f))
    }
}

@Composable
private fun ProActionRow(icon: ImageVector, title: String, sub: String?, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
            .background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .clickable(onClick = onClick)
            .padding(16.dp).heightIn(min = 48.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
            if (sub != null) Muted(sub, Modifier.padding(top = 2.dp))
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
