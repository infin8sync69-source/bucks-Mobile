package com.bucks.app.ui.screens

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
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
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

    LaunchedEffect(me?.id) {
        if (me != null && vm.myListings.listings.isEmpty() && vm.myListings.vehicles.isEmpty()) vm.myListings.refresh()
    }

    ContentColumn(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = Gutter, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            GlassBackButton(onBack)
            Text(
                stringResource(R.string.you_title),
                style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.ExtraBold),
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f).padding(start = 12.dp)
            )
            GlassIconButton(Icons.Outlined.Settings, stringResource(R.string.gl_cd_settings), onClick = onSettings)
        }

        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            me?.let { row ->
                YouProIdCard(
                    me = row,
                    name = name,
                    area = area,
                    primaryLicence = primaryLicence,
                    onCard = { onOpen(Routes.BUCKS_ID) },
                    onPublicProfile = onPublicProfile,
                )
            }

            upfrontLicence?.let { lic ->
                Surface(
                    shape = RoundedCornerShape(18.dp),
                    color = MaterialTheme.colorScheme.surface,
                    border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).clickable(role = Role.Button) { onOpen(Routes.BUCKS_ID) }
                ) {
                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(Icons.Rounded.WorkspacePremium, null, tint = MaterialTheme.colorScheme.primary)
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(stringResource(R.string.you_pro_licence_card), style = MaterialTheme.typography.titleSmall)
                                LicencePill(lic)
                            }
                            val detail = listOfNotNull(
                                lic.subject.ifBlank { lic.planLabel },
                                licenceLine(lic, vehicle = lic.vehicleId != null).ifBlank { null }
                            ).joinToString(" · ") + if (licences.size > 1) stringResource(R.string.you_more_count, licences.size - 1) else ""
                            Muted(detail, maxLines = 2)
                        }
                        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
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
            val nearFreeLimit = !proAccess.paidActive && (proAccess.subscriptionRequired || proAccess.ordersUsed >= (proAccess.freeOrdersLimit - 20).coerceAtLeast(1))
            if (nearFreeLimit) {
                Surface(
                    shape = RoundedCornerShape(18.dp),
                    color = MaterialTheme.colorScheme.secondaryContainer,
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).clickable(role = Role.Button) { onOpen(Routes.PRO_ONBOARD) }
                ) {
                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(Icons.Rounded.Schedule, null, tint = MaterialTheme.colorScheme.onSecondaryContainer)
                        Column(Modifier.weight(1f)) {
                            Text(
                                if (proAccess.subscriptionRequired) "${proAccess.freeOrdersLimit} free orders reached"
                                else "${proAccess.ordersRemaining} free orders left (${proAccess.ordersUsed}/${proAccess.freeOrdersLimit})",
                                style = MaterialTheme.typography.titleSmall
                            )
                            Muted(
                                if (proAccess.subscriptionRequired) "Subscribe at ₹499/mo or save up to 25% on 6 & 12 months · No auto-debit"
                                else "Then ₹499/mo or save up to 25% on 6 & 12 months · No auto-debit"
                            )
                        }
                        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSecondaryContainer)
                    }
                }
            }

            if (!isPro || !onboarded) {
                BucksCard {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            if (isPro) stringResource(R.string.you_earn_title) else "Subscribe to Bucks Pro",
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold),
                            modifier = Modifier.weight(1f)
                        )
                        Surface(shape = CircleShape, color = if (isPro) MaterialTheme.status.goodTint else MaterialTheme.colorScheme.primaryContainer) {
                            Text(
                                when {
                                    proAccess.paidActive -> "PRO ACTIVE"
                                    isPro -> "FREE · ${proAccess.ordersRemaining} LEFT"
                                    else -> "PRO"
                                },
                                style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.Bold),
                                color = if (isPro) MaterialTheme.status.good else MaterialTheme.colorScheme.onPrimaryContainer,
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp)
                            )
                        }
                    }
                    Muted(
                        if (isPro) "First ${proAccess.freeOrdersLimit} orders are FREE (0% commission) — create a business or attach a vehicle right away. Then ₹499/mo."
                        else "You completed ${proAccess.ordersUsed} free orders. Subscribe at ₹499/mo (save up to 25% on 6 & 12 months) to continue listing businesses & vehicles.",
                        Modifier.padding(top = 4.dp)
                    )
                    Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(
                            onClick = { onOpen(Routes.PRO_ONBOARD) },
                            shape = CircleShape,
                            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp)
                        ) {
                            Text(
                                if (isPro) stringResource(R.string.you_row_create_biz)
                                else "Subscribe (₹499/mo)",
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
                HubMenuRow(stringResource(R.string.you_row_create_biz), badge = if (isPro) stringResource(R.string.you_row_create_biz_sub) else "PRO") { onOpen(Routes.PRO_ONBOARD) }
                Divider()
                HubMenuRow(stringResource(R.string.you_row_attach_bike), badge = if (isPro) stringResource(R.string.you_row_attach_bike_sub) else "PRO") {
                    onOpen(Routes.vehicleEdit(null, "BIKE"))
                }
                Divider()
                HubMenuRow("Saved addresses") { showAddresses = true }
                Divider()
                HubMenuRow(stringResource(R.string.you_row_licence), badge = primaryLicence?.planLabel, badgeGood = true) { onOpen(Routes.BUCKS_ID) }
                Divider()
                HubMenuRow(stringResource(R.string.you_row_invites), count = vm.myListings.pendingCount) { onOpen(Routes.INVITES) }
                Divider()
                HubMenuRow(stringResource(R.string.you_row_recommend)) { onOpen(Routes.RECOMMEND_SCAN) }
            }

            HubGroupCard {
                HubMenuRow(stringResource(R.string.you_row_settings), onClick = onSettings)
                Divider()
                HubMenuRow(stringResource(R.string.you_row_help)) { onOpen(Routes.HELP) }
                Divider()
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 54.dp).clickable(role = Role.Button, onClick = onLogout).padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(stringResource(R.string.you_row_logout), style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium), color = MaterialTheme.status.bad, modifier = Modifier.weight(1f))
                    Icon(Icons.AutoMirrored.Rounded.Logout, null, Modifier.size(18.dp), tint = MaterialTheme.status.bad)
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


}

@Composable
private fun YouProIdCard(
    me: ProfileRow,
    name: String,
    area: String,
    primaryLicence: com.bucks.app.data.LicenceRow?,
    onCard: () -> Unit,
    onPublicProfile: () -> Unit,
) {
    val info = BucksIdCardInfo.of(me.idIssuedAt)
    val expired = info?.expired == true
    val inkCard = Color(0xFF18181B)
    val qr = remember(me.shortCode) { qrBitmap(BucksQr.forBucksId(me.shortCode), 240) }
    val proStatus = com.bucks.app.data.ProState.status
    val proAccess = com.bucks.app.data.ProState.access
    val statusText = when {
        proAccess.paidActive -> "Bucks Pro · Active"
        proAccess.isPro -> "Bucks Pro · Free (${proAccess.ordersUsed}/${proAccess.freeOrdersLimit})"
        proAccess.subscriptionRequired -> "Bucks Pro · Renewal due"
        primaryLicence != null -> "${primaryLicence.planLabel} · ${primaryLicence.state.lowercase().replaceFirstChar { it.uppercase() }}"
        expired -> stringResource(R.string.you_status_expired)
        info?.renewable == true -> stringResource(R.string.you_status_renew_soon)
        else -> stringResource(R.string.you_status_active)
    }
    val validText = when {
        proAccess.paidActive -> licenceDay(proStatus?.validTill)
        proAccess.isPro -> "${proAccess.ordersRemaining} free left"
        proAccess.subscriptionRequired -> "${proAccess.ordersUsed}/${proAccess.freeOrdersLimit} used"
        else -> primaryLicence?.validTill?.let { licenceDay(it) } ?: info?.validTill ?: "–"
    }
    val sub = when {
        proAccess.paidActive -> "Bucks Pro · ${area.ifBlank { "Unlimited" }}"
        proAccess.isPro -> "Bucks Pro · ${area.ifBlank { "First ${proAccess.freeOrdersLimit} orders free" }}"
        else -> primaryLicence?.let { "${it.planLabel} · ${area.ifBlank { "Bucks Pro" }}" } ?: area.ifBlank { "Bucks ID" }
    }

    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(inkCard)
            .border(1.dp, Color.White.copy(alpha = 0.1f), RoundedCornerShape(24.dp))
            .clickable(role = Role.Button, onClick = onCard).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(46.dp).clip(CircleShape).background(Color.White), contentAlignment = Alignment.Center) {
                Text(initials(name).ifBlank { "?" }, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold), color = inkCard)
            }
            Column(Modifier.weight(1f)) {
                Text(name, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold), color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(sub, style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.74f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Box(Modifier.size(56.dp).clip(RoundedCornerShape(10.dp)).background(Color.White).padding(4.dp)) {
                Image(qr.asImageBitmap(), stringResource(R.string.you_cd_qr), Modifier.fillMaxSize(), filterQuality = FilterQuality.None)
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(20.dp)) {
            Column {
                Text(stringResource(R.string.you_pro_id_label), style = MaterialTheme.typography.labelSmall, color = Color.White.copy(alpha = 0.62f))
                Text(pretty(me.shortCode), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace), color = Color.White)
            }
            Column {
                Text(stringResource(R.string.you_valid_until_label), style = MaterialTheme.typography.labelSmall, color = Color.White.copy(alpha = 0.62f))
                Text(validText, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold), color = Color.White)
            }
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.clip(CircleShape).background(Color.White.copy(alpha = 0.14f)).padding(horizontal = 12.dp, vertical = 6.dp)) {
                Text(statusText, style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold), color = Color.White.copy(alpha = 0.92f))
            }
            Spacer(Modifier.weight(1f))
            Surface(shape = CircleShape, color = Color.White, modifier = Modifier.clip(CircleShape).clickable(role = Role.Button, onClick = onPublicProfile)) {
                Text(
                    stringResource(R.string.you_public_profile),
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold),
                    color = inkCard,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
                )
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
private fun HubMenuRow(title: String, badge: String? = null, badgeGood: Boolean = false, count: Int = 0, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 54.dp).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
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
