package com.bucks.app.ui.screens.manage

import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource
import com.bucks.app.R
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.data.ListingRow
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.MyListings
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.screens.ListingSwitch

private val TABS = listOf(R.string.g2_ml_tab_businesses, R.string.g2_ml_tab_skills, R.string.g2_driver, R.string.g2_ml_tab_vehicles)
private val KINDS = listOf("BUSINESS", "SKILL", "DRIVER")

/**
 * The owner's hub: everything they run on Bucks, by kind. Pending listings show how many of the
 * 7 recommendations they have and a way to collect more; live ones get the open / online switch.
 * [onScan] opens the scanner for recommending someone else's listing (optional; the integrator wires it).
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun MyListingsScreen(vm: BucksViewModel, onBack: () -> Unit, onEdit: (kind: String, id: String?) -> Unit, onItems: (listingId: String) -> Unit, onMembers: (listingId: String) -> Unit,
                     onRecommend: (listingId: String) -> Unit, onOrders: (listingId: String) -> Unit, onJobs: (listingId: String) -> Unit, onVehicles: () -> Unit, onInvites: () -> Unit,
                     onOpenProfile: (listingId: String) -> Unit, onScan: (() -> Unit)? = null, onDocs: (listingId: String) -> Unit = {}) {
    val m = vm.myListings
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var menuFor by remember { mutableStateOf<ListingRow?>(null) }
    val pro = com.bucks.app.data.ProState.access
    LaunchedEffect(Unit) { m.refresh(); if (vm.dispatch.enabled) { com.bucks.app.data.ProState.refresh(); if (!vm.dispatch.paymentLinkLoaded) vm.dispatch.refreshPaymentLink() } }
    // Buyers pay a shop order by UPI to the owner's payment QR (contact_for_order); without one the Pay button is off.
    val noUpi = vm.dispatch.enabled && vm.dispatch.paymentLinkLoaded && vm.dispatch.paymentLink == null
    val kind = KINDS[tab.coerceIn(0, 2)]
    val rows = m.listings.filter { it.kind == kind }
    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar(stringResource(R.string.g2_ml_title), onBack = onBack, actions = {
            IconButton(onClick = onInvites) { BadgedBox(badge = { if (m.pendingCount > 0) Badge { Text("${m.pendingCount}") } }) { Icon(Icons.Rounded.MailOutline, stringResource(R.string.g2_cd_invites)) } }
        })
        PrimaryTabRow(selectedTabIndex = tab, containerColor = MaterialTheme.colorScheme.surface, divider = { Divider() }) {
            TABS.forEachIndexed { i, l -> Tab(selected = tab == i, onClick = { if (i == 3) onVehicles() else tab = i }, text = { Text(stringResource(l), style = MaterialTheme.typography.labelLarge) }) }
        }
        if (m.loading && !m.loaded) LinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(contentPadding = PaddingValues(Gutter), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            // A failed load is not "no business yet": that empty state, with its big Add button, would invite a duplicate listing.
            val err = m.error
            if (err != null && !m.loaded && rows.isEmpty()) item { LoadError(err) { m.refresh() } }
            if (vm.social.enabled && !pro.paidActive && pro.ordersUsed > 0) item {
                val limit = pro.freeOrdersLimit.coerceAtLeast(1)
                val progress = (pro.ordersUsed.toFloat() / limit.toFloat()).coerceIn(0f, 1f)
                val warn = pro.ordersUsed >= (limit * 0.8f).toInt()
                val reached = pro.subscriptionRequired || pro.ordersUsed >= limit
                val tint = if (warn || reached) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.primary
                BucksCard(padding = 14) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(if (reached) "100 successful orders reached" else "${pro.ordersRemaining} / $limit orders left", style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                        Muted(if (reached) "₹199/mo Pro" else "${pro.ordersUsed} used")
                    }
                    LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth().padding(top = 8.dp), color = tint, gapSize = 0.dp, drawStopIndicator = {})
                    if (warn || reached) Muted(if (reached) "Your Pro milestone notice is active. Check Bucks ID anytime." else "Auto-deducts per completed order. ₹199/mo Pro applies after $limit.", Modifier.padding(top = 6.dp))
                }
            }
            if (rows.isEmpty() && m.loaded) item { EmptyListings(kind) { onEdit(kind, null) } }
            items(rows, key = { it.id }) { l -> ListingManageCard(m, l, onEdit = { onEdit(l.kind, l.id) }, onOrders = { onOrders(l.id) }, onRecommend = { onRecommend(l.id) }, onOpenProfile = { onOpenProfile(l.id) }, onMore = { menuFor = l },
                onPaymentQr = if (noUpi && l.kind == "BUSINESS" && m.isOwner(l.id)) ({ vm.open(Routes.PAYMENT_QR) }) else null) }
            if (rows.isNotEmpty() && kind != "DRIVER") item { GhostButton(stringResource(if (kind == "BUSINESS") R.string.g2_ml_add_another_business else R.string.g2_ml_add_another_skill)) { onEdit(kind, null) } }
            if (m.loaded) item {
                BucksCard(tint = true) {
                    Text(stringResource(R.string.g2_ml_recommend_local), style = MaterialTheme.typography.titleMedium)
                    Muted(stringResource(R.string.g2_ml_recommend_local_body, NEEDED), Modifier.padding(top = 4.dp))
                    if (onScan != null) SmallButton(stringResource(R.string.g2_ml_scan_code), Modifier.padding(top = 10.dp), onClick = onScan)
                }
            }
            item { Spacer(Modifier.height(12.dp)) }
        }
    }
    menuFor?.let { l ->
        val manage = m.canManage(l.id)
        val lblEdit = stringResource(R.string.g2_edit)
        val lblProducts = stringResource(R.string.g2_ml_products)
        val lblServices = stringResource(R.string.g2_ml_services)
        val lblDocs = stringResource(R.string.g2_ml_documents)
        val lblMembers = stringResource(R.string.g2_cd_members)
        val lblJobs = stringResource(R.string.g2_ml_jobs)
        val lblProfile = stringResource(R.string.g2_ml_view_profile)
        val sheetActions = buildList {
            if (manage) add(BucksSheetAction(lblEdit, Icons.Rounded.Edit) { onEdit(l.kind, l.id) })
            if (manage && l.kind == "BUSINESS") add(BucksSheetAction(lblProducts, Icons.Rounded.Inventory2) { onItems(l.id) })
            if (manage && l.kind == "SKILL") add(BucksSheetAction(lblServices, Icons.Rounded.Build) { onItems(l.id) })
            if (manage && l.kind != "DRIVER") add(BucksSheetAction(lblDocs, Icons.Rounded.Description) { onDocs(l.id) })
            if (l.kind != "DRIVER") add(BucksSheetAction(lblMembers, Icons.Rounded.Group) { onMembers(l.id) })
            if (manage && l.kind == "BUSINESS") add(BucksSheetAction(lblJobs, Icons.Rounded.WorkOutline) { onJobs(l.id) })
            add(BucksSheetAction(lblProfile, Icons.Rounded.Storefront) { onOpenProfile(l.id) })
        }
        BucksActionSheet(title = l.title, actions = sheetActions, onDismiss = { menuFor = null })
    }
}

@Composable
private fun EmptyListings(kind: String, onCreate: () -> Unit) {
    BucksCard {
        when (kind) {
            "BUSINESS" -> {
                Text(stringResource(R.string.g2_ml_no_business), style = MaterialTheme.typography.titleMedium)
                Muted(if (com.bucks.app.ui.MyListings.GOLIVE_OPEN) stringResource(R.string.gl_ml_no_business_body_open) else stringResource(R.string.g2_ml_no_business_body, NEEDED), Modifier.padding(top = 4.dp))
                PrimaryButton(stringResource(R.string.g2_ml_add_business), Modifier.padding(top = 14.dp), onClick = onCreate)
            }
            "SKILL" -> {
                Text(stringResource(R.string.g2_ml_no_skills), style = MaterialTheme.typography.titleMedium)
                Muted(if (com.bucks.app.ui.MyListings.GOLIVE_OPEN) stringResource(R.string.gl_ml_no_skills_body_open) else stringResource(R.string.g2_ml_no_skills_body, NEEDED), Modifier.padding(top = 4.dp))
                PrimaryButton(stringResource(R.string.g2_ml_add_skill), Modifier.padding(top = 14.dp), onClick = onCreate)
            }
            else -> {
                Text(stringResource(R.string.g2_ml_no_driver), style = MaterialTheme.typography.titleMedium)
                Muted(stringResource(R.string.g2_ml_no_driver_body, NEEDED), Modifier.padding(top = 4.dp))
                PrimaryButton(stringResource(R.string.g2_ml_create_driver), Modifier.padding(top = 14.dp), onClick = onCreate)
            }
        }
    }
}

/** [onPaymentQr] is set for a business I own while I have no payment QR: the card then asks for one. */
@Composable
private fun ListingManageCard(m: MyListings, l: ListingRow, onEdit: () -> Unit, onOrders: () -> Unit, onRecommend: () -> Unit, onOpenProfile: () -> Unit, onMore: () -> Unit, onPaymentQr: (() -> Unit)? = null) {
    val role = m.roleIn(l.id); val manage = m.canManage(l.id); val recs = m.recommendations[l.id] ?: 0
    BucksCard {
        Row(verticalAlignment = Alignment.Top) {
            PhotoOrIcon(l.photoUrl, listingIcon(l.kind, l.category))
            Column(Modifier.weight(1f).padding(start = 14.dp)) {
                Text(l.title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Muted(listOfNotNull(l.category.ifBlank { null }, l.area.ifBlank { null }).joinToString(" · "), maxLines = 1)
                Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    when (l.status) { "LIVE" -> PillGood(stringResource(R.string.g2_live)); "SUSPENDED" -> PillBad(stringResource(R.string.g2_suspended)); else -> PillWarn(stringResource(R.string.g2_ml_recs_progress, recs, NEEDED)) }
                    if (role != null && role != "OWNER") PillGrey(roleLabel(role, false))
                }
            }
        }
        when (l.status) {
            "PENDING" -> {
                Muted(if (recs == 0) stringResource(R.string.g2_ml_pending_none, NEEDED) else pluralStringResource(R.plurals.g2_ml_pending_more, (NEEDED - recs).coerceAtLeast(0), (NEEDED - recs).coerceAtLeast(0)), Modifier.padding(top = 10.dp))
                if (manage) PrimaryButton(stringResource(R.string.g2_ml_get_recommended), Modifier.padding(top = 10.dp), onClick = onRecommend)
            }
            "LIVE" -> Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f).padding(end = 12.dp)) {
                    Text(onlineLabel(l, l.online), style = MaterialTheme.typography.titleSmall)
                    Muted(stringResource(if (l.online) R.string.g2_ml_online_on else R.string.g2_ml_online_off))
                }
                if (manage) ListingSwitch(l.online) { m.setOnline(l.id, it) }
            }
            else -> Notice(stringResource(R.string.g2_ml_suspended_notice), Modifier.padding(top = 10.dp))
        }
        if (onPaymentQr != null) {
            Notice(stringResource(R.string.g2_ml_upi_notice), Modifier.padding(top = 10.dp))
            SmallButton(stringResource(R.string.g2_ml_add_payment_qr), Modifier.padding(top = 8.dp), onClick = onPaymentQr)
        }
        Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (manage && l.kind == "BUSINESS") SmallButton(stringResource(R.string.g2_ml_orders), Modifier.weight(1f), onClick = onOrders)
            else if (manage) SmallButton(stringResource(R.string.g2_edit), Modifier.weight(1f), onClick = onEdit)
            SmallButton(stringResource(R.string.g2_ml_view_profile), Modifier.weight(1f), tonal = true, onClick = onOpenProfile)
            IconButton(onMore, Modifier.size(48.dp)) { Icon(Icons.Rounded.MoreVert, "More listing actions") }
        }
    }
}
