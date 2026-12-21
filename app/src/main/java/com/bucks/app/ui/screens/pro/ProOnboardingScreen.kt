package com.bucks.app.ui.screens.pro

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
import com.bucks.app.data.claimProTrial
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
 * Bucks Pro Onboarding & Razorpay Checkout with two tracks:
 *  - Business Pro: 1 month FREE trial for new users, then ₹499/mo (6 mo ₹2,499 · Save 16%, 12 mo ₹4,499 · Save 25%).
 *  - 2-Wheeler Pro: ₹199/mo (6 mo ₹999 · Save 16%, 12 mo ₹1,799 · Save 25%).
 * Both licence validities appear directly on the user's Bucks Pro ID card.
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
    initialTrack: String = "BUSINESS",
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var track by remember(initialTrack) { mutableStateOf(if (initialTrack.equals("BIKE", ignoreCase = true)) "BIKE" else "BUSINESS") }
    val status = ProState.status
    val isBiz = track == "BUSINESS"
    val active = if (isBiz) ProState.isPro else ProState.isBikePro
    val validTillIso = if (isBiz) status?.validTill else status?.bikeValidTill
    val trialEligible = isBiz && !ProState.isPro && (status?.trialEligible != false)
    val trackPlans = ProState.plansFor(track)
    var selectedCode by remember(track, trackPlans) {
        mutableStateOf(
            trackPlans.firstOrNull { it.months == 6 }?.code
                ?: trackPlans.firstOrNull()?.code
                ?: if (isBiz) "PRO_6M" else "BIKE_6M"
        )
    }
    val selectedPlan = trackPlans.firstOrNull { it.code == selectedCode } ?: trackPlans.firstOrNull()
    var busy by remember { mutableStateOf(false) }
    var statusMsg by remember { mutableStateOf<String?>(null) }
    var errorMsg by remember { mutableStateOf<String?>(null) }
    var showRenew by remember(track) { mutableStateOf(false) }

    LaunchedEffect(vm.social.me?.id) {
        if (vm.social.me != null) ProState.refresh()
    }
    DisposableEffect(Unit) {
        onDispose { RazorpayBridge.clear() }
    }

    fun startFreeTrial() {
        if (vm.social.me == null) {
            errorMsg = "Please sign in with your phone number first."
            return
        }
        busy = true
        errorMsg = null
        statusMsg = "Activating your 1-month free Business Pro trial…"
        scope.launch {
            runCatching { Backend.claimProTrial() }
                .onSuccess { res ->
                    ProState.markActive("BUSINESS", res.planCode ?: "PRO_1M", res.planLabel ?: "1 month free", res.validTill, isTrial = true)
                    busy = false
                    statusMsg = null
                    vm.toast("1 month free Pro activated! Business listings unlocked.")
                }
                .onFailure { e ->
                    busy = false
                    statusMsg = null
                    errorMsg = e.message ?: "Could not activate free trial."
                }
        }
    }

    fun startPayment(plan: ProPlan) {
        val activity = ctx.findActivity()
        if (activity == null) {
            errorMsg = "Could not start payment screen."
            return
        }
        if (vm.social.me == null) {
            errorMsg = "Please sign in with your phone number first."
            return
        }
        busy = true
        errorMsg = null
        statusMsg = "Creating secure Razorpay order…"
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
                                            res.track.ifBlank { plan.track },
                                            res.planCode ?: plan.code,
                                            res.planLabel ?: plan.label,
                                            res.validTill
                                        )
                                        busy = false
                                        statusMsg = null
                                        showRenew = false
                                        vm.toast(if (plan.track == "BIKE") "2-Wheeler Pro activated!" else "Business Pro activated!")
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
                .onFailure { e ->
                    busy = false
                    statusMsg = null
                    errorMsg = e.message ?: "Could not connect to Razorpay gateway."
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
            // Track Switcher: Business Pro (₹499/mo · 1 mo free) | 2-Wheeler Pro (₹199/mo)
            Row(
                Modifier.fillMaxWidth().clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(4.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                TrackTab("Business Pro", selected = isBiz, active = ProState.isPro, Modifier.weight(1f)) { track = "BUSINESS"; errorMsg = null }
                TrackTab("2-Wheeler Pro", selected = !isBiz, active = ProState.isBikePro, Modifier.weight(1f)) { track = "BIKE"; errorMsg = null }
            }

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

            // Hero Card
            Column(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp))
                    .background(Brush.linearGradient(listOf(Color(0xFF18181B), Color(0xFF3A0A8C), Color(0xFF6D28D9))))
                    .padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(if (isBiz) Icons.Rounded.WorkspacePremium else Icons.Rounded.TwoWheeler, null, tint = Color(0xFFFDE047), modifier = Modifier.size(26.dp))
                    Text(
                        when {
                            active && isBiz -> "Business Pro Active"
                            active && !isBiz -> "2-Wheeler Pro Active"
                            isBiz -> "Bucks Business Pro"
                            else -> "2-Wheeler Delivery Pro"
                        },
                        style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold),
                        color = Color.White,
                        modifier = Modifier.semantics { heading() }
                    )
                }
                Text(
                    when {
                        active -> {
                            val valid = validTillIso?.let { licenceDay(it) } ?: "Active"
                            val trialTag = if (isBiz && status?.isTrial == true) " (Free trial)" else ""
                            "Valid till $valid$trialTag. Shown on your Bucks Pro ID licence card."
                        }
                        isBiz -> "List your business (Products / Services) with 0% commission. New users get 1 month FREE, then ₹499/mo."
                        else -> "Attach your 2-wheeler & receive 3 km delivery ring alerts. Starts at ₹199/mo with discounts on 6 & 12 months."
                    },
                    style = MaterialTheme.typography.bodyMedium,
                    color = Color.White.copy(alpha = 0.88f)
                )
                if (!active) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 4.dp)) {
                        if (isBiz) {
                            ProBenefit("List Products or Services with 0% commission")
                            ProBenefit("Direct UPI & COD orders from local buyers")
                            ProBenefit("In-app voice & video calls with customers")
                            ProBenefit("Validity recorded on your Bucks Pro Licence")
                        } else {
                            ProBenefit("Attach your 2-wheeler with custom base & per-km rates")
                            ProBenefit("Instant ring alerts for orders within 3 km")
                            ProBenefit("Go online/offline anytime from Home")
                            ProBenefit("Validity recorded on your Bucks Pro Licence")
                        }
                    }
                }
            }

            if (active) {
                Text("Start earning", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 4.dp))
                if (isBiz) {
                    ProActionRow(Icons.Rounded.Storefront, stringResource(R.string.pro_onb_business), stringResource(R.string.pro_onb_business_sub), onProducts)
                    ProActionRow(Icons.Rounded.Handyman, stringResource(R.string.pro_onb_skill), stringResource(R.string.pro_onb_skill_sub), onServices)
                } else {
                    ProActionRow(Icons.Rounded.TwoWheeler, "Attach 2-wheeler for delivery", "Set base price & per-km price · 3 km alerts", onAttachBike)
                }
                ProActionRow(Icons.Rounded.QrCode2, stringResource(R.string.pro_onb_s3_cta), "View your Bucks Pro ID & licence validity", onBucksId)

                if (!showRenew) {
                    GhostButton("Extend with 6 or 12 month discount", Modifier.padding(top = 6.dp)) { showRenew = true }
                }
            }

            // Free 1-month trial CTA for new Business Pro users
            if (trialEligible) {
                Surface(
                    shape = RoundedCornerShape(20.dp),
                    color = MaterialTheme.status.goodTint,
                    border = BorderStroke(1.5.dp, MaterialTheme.status.good),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(Icons.Rounded.CardGiftcard, null, tint = MaterialTheme.status.good, modifier = Modifier.size(22.dp))
                            Text("Start 1 Month Free", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold), color = MaterialTheme.status.good)
                        }
                        Text(
                            "New to Bucks Business Pro? Get 30 days completely free — no payment required. Extend anytime at ₹499/mo or save up to 25% on 6 & 12 months.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        Button(
                            onClick = { startFreeTrial() },
                            enabled = !busy,
                            shape = CircleShape,
                            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                        ) {
                            Text(if (busy) "Activating…" else "Activate 1 Month Free", fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }

            // Razorpay Plan Selector & Checkout CTA
            if (!active || showRenew) {
                Text(
                    if (active) "Extend & save (stacks on current validity)"
                    else if (isBiz) "Or subscribe / extend via Razorpay"
                    else "Choose a 2-Wheeler Pro plan",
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
                                val monthlyBase = if (isBiz) 499 else 199
                                val fullTotal = monthlyBase * plan.months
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
                        text = if (busy) "Processing…" else "Pay ₹${selectedPlan.rupees} via Razorpay",
                        enabled = !busy,
                        modifier = Modifier.padding(top = 4.dp),
                        onClick = { startPayment(selectedPlan) }
                    )
                }
                Row(
                    Modifier.fillMaxWidth().padding(top = 2.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Rounded.VerifiedUser, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.width(6.dp))
                    Muted("No auto-debit · Secured by Razorpay · UPI, Cards, NetBanking")
                }
            }
        }
    }
}

@Composable
private fun TrackTab(label: String, selected: Boolean, active: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Surface(
        modifier = modifier.heightIn(min = 42.dp).clip(CircleShape).clickable(onClick = onClick),
        shape = CircleShape,
        color = if (selected) MaterialTheme.colorScheme.surface else Color.Transparent,
        shadowElevation = if (selected) 1.dp else 0.dp
    ) {
        Row(
            Modifier.padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center
        ) {
            Text(
                label,
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium),
                color = if (selected) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant
            )
            if (active) {
                Spacer(Modifier.width(6.dp))
                Box(Modifier.size(7.dp).clip(CircleShape).background(MaterialTheme.status.good))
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
