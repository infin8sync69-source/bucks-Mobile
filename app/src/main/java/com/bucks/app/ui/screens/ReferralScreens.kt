package com.bucks.app.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.data.ReferralHub
import com.bucks.app.data.ReferralPreview
import com.bucks.app.data.ResilienceBackend
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.shareText
import com.bucks.app.ui.theme.status
import kotlinx.coroutines.launch

private enum class ReferralPersona(val label: String) {
    FRIEND("Friend"),
    SHOP("Shop / Service"),
    DRIVER("Auto / Cab"),
    DELIVERY("Delivery"),
}

private fun buildDraftMessage(
    persona: ReferralPersona,
    area: String,
    shortCode: String,
    uuid: String,
    includeUuid: Boolean,
): String {
    val place = area.substringBefore(',').trim().ifBlank { "your area" }
    val linkRef = if (includeUuid) uuid else shortCode.filterNot(Char::isWhitespace).ifBlank { uuid }
    val link = BucksQr.referralUrl(linkRef)
    val idLine = if (includeUuid) "Referral ID: $shortCode\nUUID: $uuid" else "Referral ID: $shortCode"
    val lead = when (persona) {
        ReferralPersona.FRIEND -> "Hey! I'm using Bucks for local shops, food & rides in $place — run by locals with 0% commission."
        ReferralPersona.SHOP -> "People in $place are searching on Bucks. List your shop or service free with 0% commission and keep 100% of orders."
        ReferralPersona.DRIVER -> "Drive on Bucks in $place with 0% commission and direct UPI from riders."
        ReferralPersona.DELIVERY -> "Earn 100% of delivery fees on Bucks near $place — go online anytime."
    }
    return "$lead\n\n$idLine\nJoin here: $link"
}

private fun copyPlain(ctx: Context, label: String, text: String) {
    (ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
        .setPrimaryClip(ClipData.newPlainText(label, text))
}

private fun shareViaWhatsApp(ctx: Context, message: String) {
    val wa = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, message)
        setPackage("com.whatsapp")
    }
    if (runCatching { ctx.startActivity(wa) }.isFailure) shareText(ctx, message)
}

/**
 * Secure Referral Hub (attribution only — no rewards active):
 *   - Purple hero card showing permanent Referral QR (`bucks:ref:<uuid>`), copyable Bucks ID, expandable full UUID, and funnel counts.
 *   - Interactive 4-persona Draft Invite Composer for WhatsApp / SMS / Telegram / Share Sheet.
 *   - Post-signup "Add referral ID" entry (auto-hidden once claimed or past 7 days).
 *   - Privacy-safe recent referrals list (first name + coarse area only).
 */
@Composable
fun ReferralHubScreen(vm: BucksViewModel, onBack: () -> Unit) {
    val ctx = LocalContext.current
    val me = vm.social.me
    var hub by remember { mutableStateOf<ReferralHub?>(null) }
    var showUuid by remember { mutableStateOf(false) }
    var showClaimSheet by remember { mutableStateOf(false) }
    var pendingRef by remember { mutableStateOf<String?>(null) }
    var pendingSource by remember { mutableStateOf("MANUAL") }
    var persona by remember { mutableStateOf(ReferralPersona.FRIEND) }
    var includeUuid by remember { mutableStateOf(false) }
    var refreshKey by remember { mutableIntStateOf(0) }

    val myUuid = hub?.myUuid?.takeIf { it.isNotBlank() } ?: me?.id.orEmpty()
    val myCode = hub?.myShortCode?.takeIf { it.isNotBlank() } ?: me?.shortCode.orEmpty()
    val myArea = me?.area.orEmpty()

    var draft by remember(myUuid, myCode, myArea, persona, includeUuid) {
        mutableStateOf(
            if (myUuid.isBlank()) ""
            else buildDraftMessage(persona, myArea, pretty(myCode), myUuid, includeUuid)
        )
    }

    LaunchedEffect(me?.id, refreshKey) {
        if (me != null) {
            hub = ResilienceBackend.myReferralHub()
            com.bucks.app.ui.PendingReferral.take()?.let { incoming ->
                pendingRef = incoming.ref
                pendingSource = "LINK"
                if (hub?.alreadyClaimed != true && hub?.canClaim != false) {
                    showClaimSheet = true
                } else {
                    val hint = when (incoming.role) {
                        "DRIVER", "RIDER" -> "Head to Vehicles to add your ride & go online."
                        "BUSINESS", "SERVICE" -> "Head to My listings to launch your shop free."
                        else -> "Welcome via referral link."
                    }
                    vm.toast(hint)
                }
            }
        }
    }

    ContentColumn(Modifier.fillMaxSize()) {
        BucksTopBar(
            "Refer & invite",
            onBack = onBack,
            actions = {
                IconButton(onClick = {
                    scanQr(
                        ctx,
                        onResult = { raw ->
                            when (val s = BucksQr.parse(raw)) {
                                is BucksQr.Scanned.Referral -> { pendingRef = s.ref; pendingSource = "QR"; showClaimSheet = true }
                                is BucksQr.Scanned.BucksId -> { pendingRef = s.code; pendingSource = "QR"; showClaimSheet = true }
                                else -> if (BucksQr.looksLikeReferral(raw)) { pendingRef = raw.trim(); pendingSource = "QR"; showClaimSheet = true }
                                else vm.toast("That isn't a valid referral QR or ID.")
                            }
                        },
                        onError = { vm.toast(it) }
                    )
                }) {
                    Icon(Icons.Rounded.QrCodeScanner, "Scan referral QR")
                }
            }
        )

        if (me == null) {
            Column(Modifier.padding(Gutter)) { Muted("Sign in to view your referral ID and invite drafts.") }
            return@ContentColumn
        }

        val qr = remember(myUuid) { qrBitmap(BucksQr.forReferral(myUuid), 360) }

        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            // Royal-purple referral identity card
            Column(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp))
                    .background(Brush.linearGradient(listOf(Color(0xFF811FF0), Color(0xFF5B12C8), Color(0xFF4A0AA6))))
                    .border(1.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(24.dp))
                    .padding(18.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("REFERRAL ID", style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.ExtraBold), color = Color.White.copy(alpha = 0.78f))
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(
                                pretty(myCode),
                                style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace),
                                color = Color.White
                            )
                            IconButton(
                                onClick = { copyPlain(ctx, "Referral ID", myCode); vm.toast("Referral ID copied.") },
                                modifier = Modifier.size(32.dp)
                            ) { Icon(Icons.Rounded.ContentCopy, "Copy referral ID", Modifier.size(16.dp), tint = Color.White) }
                        }
                        Row(
                            Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                                if (showUuid) { copyPlain(ctx, "Referral UUID", myUuid); vm.toast("UUID copied.") }
                                else showUuid = true
                            }.padding(vertical = 2.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Text(
                                if (showUuid) myUuid else "${myUuid.take(8)}…${myUuid.takeLast(4)} · Show UUID",
                                style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
                                color = Color.White.copy(alpha = 0.78f),
                                maxLines = if (showUuid) 2 else 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                    Box(Modifier.size(86.dp).clip(RoundedCornerShape(14.dp)).background(Color.White).padding(5.dp)) {
                        Image(qr.asImageBitmap(), "Referral QR code", Modifier.fillMaxSize(), filterQuality = FilterQuality.None)
                    }
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Surface(Modifier.weight(1f), shape = RoundedCornerShape(12.dp), color = Color.White.copy(alpha = 0.14f)) {
                        Column(Modifier.padding(10.dp)) {
                            Text("${hub?.totalJoined ?: 0}", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold), color = Color.White)
                            Text("Joined", style = MaterialTheme.typography.labelSmall, color = Color.White.copy(alpha = 0.8f))
                        }
                    }
                    Surface(Modifier.weight(1f), shape = RoundedCornerShape(12.dp), color = Color.White.copy(alpha = 0.14f)) {
                        Column(Modifier.padding(10.dp)) {
                            Text("${hub?.totalQualified ?: 0}", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold), color = Color.White)
                            Text("Completed 1st order", style = MaterialTheme.typography.labelSmall, color = Color.White.copy(alpha = 0.8f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                Text(
                    "Secure attribution only · No rewards active right now.",
                    style = MaterialTheme.typography.labelSmall,
                    color = Color.White.copy(alpha = 0.76f)
                )
            }

            // Draft Invite Message Composer
            BucksCard {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Draft invite message", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold))
                    Row(
                        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        ReferralPersona.entries.forEach { p ->
                            Chip(p.label, selected = persona == p) { persona = p }
                        }
                    }
                    OutlinedTextField(
                        value = draft,
                        onValueChange = { draft = it.take(600) },
                        label = { Text("Message to share") },
                        minLines = 4,
                        maxLines = 8,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Row(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable { includeUuid = !includeUuid }.padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Checkbox(checked = includeUuid, onCheckedChange = { includeUuid = it })
                        Text("Include full UUID in message", style = MaterialTheme.typography.bodyMedium)
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        PrimaryButton("WhatsApp", Modifier.weight(1.2f)) {
                            shareViaWhatsApp(ctx, draft)
                        }
                        SmallButton("Share", Modifier.weight(0.9f), tonal = true) {
                            shareText(ctx, draft)
                        }
                        SmallButton("Copy", Modifier.weight(0.9f), tonal = true) {
                            copyPlain(ctx, "Invite message", draft)
                            vm.toast("Draft message copied.")
                        }
                    }
                }
            }

            // Post-signup referral claim entry (hidden once claimed or past 7 days)
            if (hub?.alreadyClaimed == true) {
                BucksCard(padding = 14) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Icon(Icons.Rounded.VerifiedUser, null, tint = MaterialTheme.status.good)
                        Column(Modifier.weight(1f)) {
                            Text("Referral recorded", style = MaterialTheme.typography.titleSmall)
                            val refLabel = listOfNotNull(hub?.claimedByName, hub?.claimedByArea?.takeIf { it.isNotBlank() }).joinToString(" · ")
                            Muted(if (refLabel.isNotBlank()) "Referred by $refLabel" else "Linked to your account")
                        }
                    }
                }
            } else if (hub?.canClaim != false) {
                Surface(
                    shape = RoundedCornerShape(18.dp),
                    color = MaterialTheme.colorScheme.surface,
                    border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).clickable(role = Role.Button) {
                        pendingRef = null; pendingSource = "MANUAL"; showClaimSheet = true
                    }
                ) {
                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(Icons.Rounded.PersonAddAlt1, null, tint = MaterialTheme.colorScheme.primary)
                        Column(Modifier.weight(1f)) {
                            Text("Have a referral ID?", style = MaterialTheme.typography.titleSmall)
                            Muted("Enter a UUID, Bucks ID, or scan a friend's QR (within 7 days).")
                        }
                        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }

            // Privacy-safe recent referrals list
            val recent = hub?.recent.orEmpty()
            if (recent.isNotEmpty()) {
                SectionTitle("Your referrals")
                BucksCard(padding = 0) {
                    recent.forEachIndexed { idx, entry ->
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            Avatar(initials(entry.displayName), size = 38)
                            Column(Modifier.weight(1f)) {
                                Text(entry.displayName, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                val sub = listOfNotNull(entry.area.ifBlank { null }, ago(entry.claimedAt).ifBlank { null }).joinToString(" · ")
                                if (sub.isNotBlank()) Muted(sub, maxLines = 1)
                            }
                            if (entry.status == "QUALIFIED") PillGood("1st order") else PillGrey("Joined")
                        }
                        if (idx < recent.lastIndex) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    }
                }
            }
        }
    }

    if (showClaimSheet) {
        AddReferralSheet(
            vm = vm,
            initialRef = pendingRef.orEmpty(),
            initialSource = pendingSource,
            onClaimed = { showClaimSheet = false; refreshKey++ },
            onDismiss = { showClaimSheet = false }
        )
    }
}

/**
 * Privacy-safe modal sheet to enter or scan a referral UUID / Bucks ID / campaign code.
 * Shows only first name + initial + coarse area before locking in (immutable, 1 per account).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddReferralSheet(
    vm: BucksViewModel,
    initialRef: String = "",
    initialSource: String = "MANUAL",
    onClaimed: () -> Unit,
    onDismiss: () -> Unit,
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var input by remember(initialRef) { mutableStateOf(initialRef) }
    var source by remember(initialSource) { mutableStateOf(initialSource) }
    var preview by remember { mutableStateOf<ReferralPreview?>(null) }
    var busy by remember { mutableStateOf(false) }
    var err by remember { mutableStateOf<String?>(null) }
    var alsoSync by remember { mutableStateOf(initialSource == "QR") }

    fun lookup(raw: String) {
        if (!BucksQr.looksLikeReferral(raw)) {
            preview = null
            err = "Enter a valid UUID, 8-char Bucks ID, or invite code."
            return
        }
        busy = true; err = null
        scope.launch {
            runCatching { ResilienceBackend.previewReferral(raw) }
                .onSuccess { res ->
                    preview = res.takeIf { it.valid }
                    err = if (res.valid) null else (res.reason ?: "Referral ID not found.")
                }
                .onFailure { e ->
                    preview = null
                    err = e.message ?: "Could not verify referral ID."
                }
            busy = false
        }
    }

    LaunchedEffect(initialRef) {
        if (initialRef.isNotBlank() && BucksQr.looksLikeReferral(initialRef)) lookup(initialRef)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = MaterialTheme.colorScheme.surface,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        Column(
            Modifier.fillMaxWidth().navigationBarsPadding().imePadding().padding(horizontal = Gutter).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text("Add referral ID", style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold))
            Muted("Paste a UUID, type an 8-character Bucks ID, or scan a friend's referral QR.")

            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = input,
                    onValueChange = { input = it.take(160); preview = null; err = null },
                    label = { Text("Referral UUID or ID") },
                    singleLine = true,
                    modifier = Modifier.weight(1f)
                )
                FilledTonalIconButton(
                    onClick = {
                        scanQr(
                            ctx,
                            onResult = { raw ->
                                source = "QR"
                                alsoSync = true
                                val extracted = when (val s = BucksQr.parse(raw)) {
                                    is BucksQr.Scanned.Referral -> s.ref
                                    is BucksQr.Scanned.BucksId -> s.code
                                    else -> raw.trim()
                                }
                                input = extracted
                                lookup(extracted)
                            },
                            onError = { vm.toast(it) }
                        )
                    },
                    modifier = Modifier.size(52.dp)
                ) { Icon(Icons.Rounded.QrCodeScanner, "Scan referral QR") }
            }

            if (preview == null) {
                SmallButton(if (busy) "Checking…" else "Verify ID", tonal = true, enabled = !busy && input.isNotBlank()) {
                    lookup(input)
                }
            }

            err?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }

            preview?.let { p ->
                Surface(
                    shape = RoundedCornerShape(16.dp),
                    color = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.45f),
                    border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.primary),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Avatar(initials(p.displayName ?: "?"), size = 40)
                        Column(Modifier.weight(1f)) {
                            Text(p.displayName ?: "Bucks member", style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold))
                            Muted(listOfNotNull(p.area.ifBlank { null }, "Verified Bucks referrer").joinToString(" · "))
                        }
                        Icon(Icons.Rounded.CheckCircle, null, tint = MaterialTheme.colorScheme.primary)
                    }
                }
                Row(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable { alsoSync = !alsoSync }.padding(vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Checkbox(checked = alsoSync, onCheckedChange = { alsoSync = it })
                    Text("Also send a Sync request", style = MaterialTheme.typography.bodyMedium)
                }
                PrimaryButton(if (busy) "Saving…" else "Apply referral ID", Modifier.fillMaxWidth(), enabled = !busy) {
                    busy = true; err = null
                    scope.launch {
                        runCatching { ResilienceBackend.claimReferral(input, source) }
                            .onSuccess { res ->
                                if (alsoSync && !res.referrerId.isNullOrBlank()) {
                                    runCatching { vm.social.syncWith(res.referrerId, res.displayName ?: "") }
                                }
                                vm.toast(if (res.alreadyClaimed) "Referral already recorded." else "Referral ID saved securely.")
                                onClaimed()
                            }
                            .onFailure { e ->
                                err = e.message ?: "Could not save referral ID."
                            }
                        busy = false
                    }
                }
                Muted("One referral per account · Attribution only (no rewards active).", modifier = Modifier.fillMaxWidth(), align = TextAlign.Center)
            }
        }
    }
}
