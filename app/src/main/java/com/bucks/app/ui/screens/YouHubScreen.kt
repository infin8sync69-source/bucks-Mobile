package com.bucks.app.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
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
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.outlined.Settings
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Features
import com.bucks.app.data.ProfileRow
import com.bucks.app.ui.BucksIdCardInfo
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.screens.manage.*
import com.bucks.app.ui.shareText
import com.bucks.app.ui.theme.status

/**
 * You Pro Hub (opened from Home's top-left profile icon, mirroring iOS `YouHubView`):
 * Bucks Pro ID card with QR and "Public profile" switch, 3 quick tiles (My listings, Orders, Payment QR),
 * onboarding card before becoming a Pro, grouped shortcuts for vehicles, skills, business, jobs, invites,
 * Fleet/Vehicle jobs, Activity, Settings, Help, and Log out.
 */
@Composable
fun YouHubScreen(
    vm: BucksViewModel,
    onBack: () -> Unit,
    onPublicProfile: () -> Unit,
    onActivity: () -> Unit,
    onSettings: () -> Unit,
    onOpen: (String) -> Unit,
    onLogout: () -> Unit,
) {
    val s by vm.state.collectAsState()
    val me = vm.social.me
    val name = me?.name?.ifBlank { null } ?: s.user?.name?.ifBlank { null } ?: stringResource(R.string.you_title)
    val area = me?.area?.ifBlank { null } ?: s.user?.area.orEmpty()
    val licences = rememberMyLicences(me?.id).orEmpty()
    val onboarded = vm.myListings.listings.isNotEmpty() || vm.myListings.vehicles.isNotEmpty() || licences.isNotEmpty()
    val upfrontLicence = licences.minWithOrNull(
        compareBy({ when (it.state) { "EXPIRED" -> 0; "GRACE" -> 1; else -> 2 } }, { it.validTill ?: "9" })
    )
    val primaryLicence = licences.firstOrNull { it.state != "EXPIRED" } ?: licences.firstOrNull()
    val isPro = com.bucks.app.data.ProState.isPro
    val openActivityCount = activityItems(vm).size
    var showAddresses by remember { mutableStateOf(false) }
    var showQrSheet by remember { mutableStateOf(false) }
    var qrSheetScanTab by remember { mutableStateOf(false) }

    LaunchedEffect(me?.id) {
        if (me != null) {
            if (vm.myListings.listings.isEmpty() && vm.myListings.vehicles.isEmpty()) vm.myListings.refresh()
            com.bucks.app.data.ProState.refresh()
        }
    }

    ContentColumn(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = Gutter, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            GlassBackButton(onBack)
            Text(
                "You Hub",
                style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.ExtraBold),
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f).padding(start = 12.dp)
            )
            GlassIconButton(Icons.Rounded.QrCodeScanner, "Scan or show QR") {
                qrSheetScanTab = true
                showQrSheet = true
            }
        }

        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            me?.let { row ->
                YouProLicenceCard(
                    me = row,
                    name = name,
                    area = area,
                    primaryLicence = upfrontLicence ?: primaryLicence,
                    extraLicenceCount = (licences.size - 1).coerceAtLeast(0),
                    onCard = { onOpen(Routes.BUCKS_ID) },
                    onShowQr = {
                        qrSheetScanTab = false
                        showQrSheet = true
                    },
                    onPublicProfile = onPublicProfile,
                )
            }

            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    QuickHubTile(Icons.Rounded.Storefront, stringResource(R.string.you_tile_business), Modifier.weight(1f)) { onOpen(Routes.MY_LISTINGS) }
                    QuickHubTile(Icons.Rounded.TwoWheeler, stringResource(R.string.you_tile_vehicles), Modifier.weight(1f)) { onOpen(Routes.MY_VEHICLES) }
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    val actLabel = stringResource(R.string.you_tile_activity) + if (openActivityCount > 0) " ($openActivityCount)" else ""
                    QuickHubTile(Icons.Rounded.ShoppingBag, actLabel, Modifier.weight(1f), onClick = onActivity)
                    QuickHubTile(Icons.Rounded.QrCode2, stringResource(R.string.you_tile_pay_qr), Modifier.weight(1f)) { onOpen(Routes.PAYMENT_QR) }
                }
            }

            val proAccess = com.bucks.app.data.ProState.access
            // Notification starts only after completing 100 orders without a paid subscription.
            if (!proAccess.paidActive && proAccess.subscriptionRequired) {
                Surface(
                    shape = RoundedCornerShape(18.dp),
                    color = MaterialTheme.colorScheme.secondaryContainer,
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).clickable(role = Role.Button) { onOpen(Routes.PRO_ONBOARD) }
                ) {
                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(Icons.Rounded.NotificationsActive, null, tint = MaterialTheme.colorScheme.onSecondaryContainer)
                        Column(Modifier.weight(1f)) {
                            Text("${proAccess.freeOrdersLimit} orders milestone reached", style = MaterialTheme.typography.titleSmall)
                            Muted("${proAccess.ordersUsed} orders completed · Bucks Pro subscription notification applies from here")
                        }
                        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSecondaryContainer)
                    }
                }
            }

            if (!onboarded) {
                BucksCard {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            stringResource(R.string.you_earn_title),
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold),
                            modifier = Modifier.weight(1f)
                        )
                        Surface(shape = CircleShape, color = MaterialTheme.status.goodTint) {
                            Text(
                                stringResource(R.string.you_earn_suggested),
                                style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.Bold),
                                color = MaterialTheme.status.good,
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp)
                            )
                        }
                    }
                    Muted(
                        stringResource(R.string.you_earn_body),
                        Modifier.padding(top = 4.dp)
                    )
                    Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(
                            onClick = { onOpen(Routes.PRO_ONBOARD) },
                            shape = CircleShape,
                            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp)
                        ) {
                            Text(
                                stringResource(R.string.you_row_create_biz),
                                style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold)
                            )
                        }
                        if (isPro) {
                            OutlinedButton(
                                onClick = { onOpen(Routes.vehicleEdit(null, "BIKE")) },
                                shape = CircleShape,
                                contentPadding = PaddingValues(horizontal = 14.dp, vertical = 10.dp)
                            ) { Text(stringResource(R.string.you_row_attach_bike), style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold)) }
                        }
                    }
                }
            }

            HubGroupCard {
                HubMenuRow("My Pro profile (CV)", badge = "Work & skills") { onOpen(Routes.PRO_PROFILE) }
                Divider()
                HubMenuRow(stringResource(R.string.you_row_create_biz), badge = if (isPro) stringResource(R.string.you_row_create_biz_sub) else "PRO") { onOpen(Routes.PRO_ONBOARD) }
                Divider()
                HubMenuRow(stringResource(R.string.you_row_attach_bike), badge = if (isPro) stringResource(R.string.you_row_attach_bike_sub) else "PRO") {
                    onOpen(Routes.vehicleEdit(null, "BIKE"))
                }
                Divider()
                HubMenuRow("Saved addresses") { showAddresses = true }
                // Posts saved from the share drawer (social wave 1), once Save is switched on.
                if (com.bucks.app.data.SocialWave.saves) HubMenuRow(stringResource(R.string.sw_saved_title), icon = Icons.Rounded.Bookmark) { onOpen(Routes.SAVED) }
                Divider()
                HubMenuRow(stringResource(R.string.you_row_licence), badge = primaryLicence?.planLabel, badgeGood = true) { onOpen(Routes.BUCKS_ID) }
                Divider()
                HubMenuRow(stringResource(R.string.you_row_invites), count = vm.myListings.pendingCount) { onOpen(Routes.INVITES) }
                Divider()
                HubMenuRow("Refer & invite", icon = Icons.Rounded.PersonAddAlt1) { onOpen(Routes.REFERRALS) }
                Divider()
                HubMenuRow(stringResource(R.string.you_row_recommend)) { onOpen(Routes.RECOMMEND_SCAN) }
            }

            HubGroupCard {
                HubMenuRow("Settings", icon = Icons.Rounded.Settings) { onSettings() }
                Divider()
                HubMenuRow("Help and support", icon = Icons.Rounded.HelpOutline) { onOpen(Routes.HELP) }
                Divider()
                Row(
                    Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onLogout).padding(horizontal = 16.dp, vertical = 14.dp).heightIn(min = 26.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Icon(Icons.Rounded.Logout, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.error)
                    Text("Log out", style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium), color = MaterialTheme.colorScheme.error, modifier = Modifier.weight(1f))
                }
            }
        }
    }

    if (showAddresses) {
        com.bucks.app.ui.screens.commerce.AddressSheet(
            vm = vm,
            selectedId = null,
            onPick = null,
            onDismiss = { showAddresses = false }
        )
    }

    if (showQrSheet && me != null) {
        YouHubQrSheet(
            vm = vm,
            me = me,
            startOnScan = qrSheetScanTab,
            onOpenSync = { showQrSheet = false; onOpen(Routes.SYNC) },
            onOpenRecommend = { showQrSheet = false; onOpen(Routes.RECOMMEND_SCAN) },
            onOpenReferrals = { showQrSheet = false; onOpen(Routes.REFERRALS) },
            onDismiss = { showQrSheet = false },
        )
    }
}

@Composable
private fun YouProLicenceCard(
    me: ProfileRow,
    name: String,
    area: String,
    primaryLicence: com.bucks.app.data.LicenceRow?,
    extraLicenceCount: Int,
    onCard: () -> Unit,
    onShowQr: () -> Unit,
    onPublicProfile: () -> Unit,
) {
    val qr = remember(me.shortCode) { qrBitmap(BucksQr.forBucksId(me.shortCode), 280) }
    val proStatus = com.bucks.app.data.ProState.status
    val proAccess = com.bucks.app.data.ProState.access
    val limit = proAccess.freeOrdersLimit.coerceAtLeast(1)
    val remaining = proAccess.ordersRemaining.coerceAtLeast(0)
    val remainingFraction = (remaining.toFloat() / limit.toFloat()).coerceIn(0f, 1f)
    val statusText = when {
        proAccess.paidActive -> "Active · ${proStatus?.planLabel ?: "Bucks Pro"}"
        proAccess.subscriptionRequired -> "0 left · Renewal notice"
        primaryLicence != null -> "${primaryLicence.planLabel} · ${primaryLicence.state.lowercase().replaceFirstChar { it.uppercase() }}"
        else -> "$remaining left · Active"
    }
    val sub = buildString {
        if (primaryLicence != null) {
            append(primaryLicence.subject.ifBlank { primaryLicence.planLabel })
            append(" · ")
            append(prettyLicenceCode(primaryLicence.code))
            if (extraLicenceCount > 0) append(" +$extraLicenceCount")
        } else {
            append(if (proAccess.paidActive) "Bucks Pro Licence" else "Starter Licence")
            if (area.isNotBlank()) append(" · $area")
        }
    }
    val validityValue = if (proAccess.paidActive) {
        "Till ${licenceDay(proStatus?.validTill)}"
    } else {
        "$remaining / $limit orders"
    }

    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp))
            .background(Brush.linearGradient(listOf(Color(0xFF811FF0), Color(0xFF5B12C8), Color(0xFF4A0AA6))))
            .border(1.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(24.dp))
            .clickable(role = Role.Button, onClick = onCard).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Rounded.WorkspacePremium, null, Modifier.size(18.dp), tint = Color(0xFFFDE047))
            Text(
                "BUCKS LICENCE",
                style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.ExtraBold),
                color = Color.White.copy(alpha = 0.88f),
                modifier = Modifier.weight(1f)
            )
            Box(Modifier.clip(CircleShape).background(Color.White.copy(alpha = 0.18f)).padding(horizontal = 10.dp, vertical = 4.dp)) {
                Text(statusText, style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.Bold), color = Color.White, maxLines = 1)
            }
        }

        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Avatar(initials(name).ifBlank { "?" }, size = 48, photoUrl = me.photoUrl)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(name, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold), color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(sub, style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.82f), maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(2.dp),
                modifier = Modifier.clip(RoundedCornerShape(12.dp)).clickable(role = Role.Button, onClick = onShowQr)
            ) {
                Box(Modifier.size(68.dp).clip(RoundedCornerShape(12.dp)).background(Color.White).padding(5.dp)) {
                    Image(qr.asImageBitmap(), "Sync QR code", Modifier.fillMaxSize(), filterQuality = FilterQuality.None)
                }
                Text("Sync QR", style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.SemiBold), color = Color.White.copy(alpha = 0.9f))
            }
        }

        Row(horizontalArrangement = Arrangement.spacedBy(20.dp)) {
            Column {
                Text("LICENCE ID", style = MaterialTheme.typography.labelSmall, color = Color.White.copy(alpha = 0.68f))
                Text(pretty(me.shortCode), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace), color = Color.White)
            }
            Column(Modifier.weight(1f)) {
                Text("VALIDITY", style = MaterialTheme.typography.labelSmall, color = Color.White.copy(alpha = 0.68f))
                Text(validityValue, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold), color = Color.White)
            }
        }

        if (!proAccess.paidActive) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                LinearProgressIndicator(
                    progress = { remainingFraction },
                    modifier = Modifier.fillMaxWidth().height(6.dp).clip(CircleShape),
                    color = if (remaining > 0) Color(0xFF86EFAC) else Color(0xFFFCA5A5),
                    trackColor = Color.White.copy(alpha = 0.22f)
                )
                Text(
                    if (proAccess.subscriptionRequired) "100 successful orders used · Tap to view renewal options"
                    else "Auto-deducts 1 on each successful order (${proAccess.ordersUsed} completed)",
                    style = MaterialTheme.typography.labelSmall,
                    color = Color.White.copy(alpha = 0.78f)
                )
            }
        }

        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Surface(
                shape = CircleShape,
                color = Color.White.copy(alpha = 0.18f),
                modifier = Modifier.clip(CircleShape).clickable(role = Role.Button, onClick = onShowQr)
            ) {
                Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Icon(Icons.Rounded.QrCodeScanner, null, Modifier.size(16.dp), tint = Color.White)
                    Text("Scan / QR", style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold), color = Color.White)
                }
            }
            Spacer(Modifier.weight(1f))
            Surface(shape = CircleShape, color = Color.White, modifier = Modifier.clip(CircleShape).clickable(role = Role.Button, onClick = onPublicProfile)) {
                Text(
                    stringResource(R.string.you_public_profile),
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold),
                    color = Color(0xFF4A0AA6),
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun YouHubQrSheet(
    vm: BucksViewModel,
    me: ProfileRow,
    startOnScan: Boolean,
    onOpenSync: () -> Unit,
    onOpenRecommend: () -> Unit,
    onOpenReferrals: () -> Unit,
    onDismiss: () -> Unit,
) {
    val ctx = LocalContext.current
    val qr = remember(me.shortCode) { qrBitmap(BucksQr.forBucksId(me.shortCode), 480) }
    val bar = remember(me.shortCode) { barcodeBitmap(BucksQr.forBucksId(me.shortCode)) }
    val copiedMsg = stringResource(R.string.g8_bucks_id_copied)
    val shareMsg = stringResource(R.string.g8_bucks_id_share, pretty(me.shortCode))
    var scanTab by remember { mutableStateOf(startOnScan) }
    var typedCode by remember { mutableStateOf("") }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = MaterialTheme.colorScheme.surface,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        Column(
            Modifier.fillMaxWidth().navigationBarsPadding().imePadding().padding(horizontal = Gutter).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Text("Scan or get scanned", style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold))
            Row(
                Modifier.fillMaxWidth().clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(4.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                val activeBg = MaterialTheme.colorScheme.surface
                listOf(false to "My QR", true to "Scan QR").forEach { (isScan, label) ->
                    val on = scanTab == isScan
                    Box(
                        Modifier.weight(1f).heightIn(min = 40.dp).clip(CircleShape)
                            .background(if (on) activeBg else Color.Transparent)
                            .clickable { scanTab = isScan },
                        contentAlignment = Alignment.Center
                    ) {
                        Text(label, style = MaterialTheme.typography.labelLarge.copy(fontWeight = if (on) FontWeight.Bold else FontWeight.Medium))
                    }
                }
            }

            if (!scanTab) {
                Box(Modifier.size(210.dp).clip(RoundedCornerShape(18.dp)).background(Color.White).padding(10.dp)) {
                    Image(qr.asImageBitmap(), stringResource(R.string.g8_cd_bucks_id_qr), Modifier.fillMaxSize(), filterQuality = FilterQuality.None)
                }
                Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Color.White).padding(horizontal = 14.dp, vertical = 8.dp)) {
                    Image(bar.asImageBitmap(), stringResource(R.string.g8_cd_bucks_id_barcode), Modifier.fillMaxWidth().height(54.dp), contentScale = ContentScale.FillBounds, filterQuality = FilterQuality.None)
                }
                Text(pretty(me.shortCode), style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace))
                Muted("Show this QR or barcode so someone nearby can scan and sync with you.", align = TextAlign.Center)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SmallButton(stringResource(R.string.g8_copy_id), Modifier.weight(1f), tonal = true) {
                        (ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Bucks ID", me.shortCode))
                        vm.toast(copiedMsg)
                    }
                    SmallButton(stringResource(R.string.g8_share), Modifier.weight(1f), tonal = true) { shareText(ctx, shareMsg) }
                }
            } else {
                Box(
                    Modifier.size(84.dp).clip(RoundedCornerShape(22.dp)).background(MaterialTheme.colorScheme.primaryContainer),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(Icons.Rounded.QrCodeScanner, null, Modifier.size(42.dp), tint = MaterialTheme.colorScheme.onPrimaryContainer)
                }
                Muted("Scan a friend's Bucks ID QR or barcode to sync instantly.", align = TextAlign.Center)
                PrimaryButton("Open scanner", Modifier.fillMaxWidth()) {
                    scanQr(
                        ctx,
                        onResult = { raw ->
                            when (val parsed = BucksQr.parse(raw)) {
                                is BucksQr.Scanned.BucksId -> { vm.social.syncWithCode(parsed.code); onDismiss() }
                                is BucksQr.Scanned.Referral -> onOpenReferrals()
                                is BucksQr.Scanned.Recommendation -> onOpenRecommend()
                                else -> if (BucksQr.looksLikeBucksId(raw)) { vm.social.syncWithCode(raw.trim().uppercase()); onDismiss() }
                                else vm.toast("That isn't a Bucks ID code.")
                            }
                        },
                        onError = { vm.toast(it) }
                    )
                }
                OutlinedTextField(
                    value = typedCode,
                    onValueChange = { typedCode = it.uppercase().filter { ch -> ch.isLetterOrDigit() }.take(8) },
                    label = { Text("Bucks ID") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SmallButton("Sync", Modifier.weight(1f), enabled = BucksQr.looksLikeBucksId(typedCode)) {
                        vm.social.syncWithCode(typedCode)
                        onDismiss()
                    }
                    GhostButton("Open Sync page", Modifier.weight(1f), onClick = onOpenSync)
                }
            }
        }
    }
}

@Composable
private fun QuickHubTile(icon: ImageVector, title: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Surface(
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surface,
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        modifier = modifier.heightIn(min = 78.dp).clip(RoundedCornerShape(18.dp)).clickable(role = Role.Button, onClick = onClick)
    ) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(icon, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface)
            Text(title, style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold), color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun HubGroupCard(content: @Composable ColumnScope.() -> Unit) {
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.surface,
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(content = content)
    }
}

@Composable
private fun HubMenuRow(title: String, badge: String? = null, badgeGood: Boolean = false, count: Int = 0, icon: ImageVector? = null, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 54.dp).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        if (icon != null) Icon(icon, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
        Text(title, style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium), color = MaterialTheme.colorScheme.onSurface, modifier = Modifier.weight(1f))
        if (!badge.isNullOrBlank()) {
            Surface(shape = CircleShape, color = if (badgeGood) MaterialTheme.status.goodTint else MaterialTheme.colorScheme.surfaceVariant) {
                Text(
                    badge,
                    style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.Bold),
                    color = if (badgeGood) MaterialTheme.status.good else MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp)
                )
            }
        } else if (count > 0) {
            Surface(shape = CircleShape, color = MaterialTheme.colorScheme.surfaceVariant) {
                Text("$count", style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.Bold), modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp))
            }
        }
        Icon(Icons.Rounded.ChevronRight, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
