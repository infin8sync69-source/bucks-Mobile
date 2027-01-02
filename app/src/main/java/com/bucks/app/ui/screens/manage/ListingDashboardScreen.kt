package com.bucks.app.ui.screens.manage

import com.bucks.app.data.Str
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.bucks.app.R
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.bucks.app.data.Backend
import com.bucks.app.data.ItemRow
import com.bucks.app.data.ListingRow
import com.bucks.app.data.MediaPhoto
import com.bucks.app.data.Picked
import com.bucks.app.data.PostRow
import com.bucks.app.data.Upload
import com.bucks.app.data.listingPhoto
import com.bucks.app.data.showcaseDocs
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.MyListings
import com.bucks.app.ui.PageTypes
import com.bucks.app.ui.components.*
import com.bucks.app.ui.screens.ListingSwitch
import com.bucks.app.ui.screens.SignedImage
import com.bucks.app.ui.screens.ago
import com.bucks.app.ui.shareText
import com.bucks.app.ui.theme.status
import kotlinx.serialization.json.JsonObject

/** Tabs of a listing's dashboard. */
private enum class DashTab { OVERVIEW, ITEMS, PHOTOS, FEED, REVIEWS }

/**
 * The dashboard mirrors the public profile's five tabs in the same order (Feed, Gallery, the page's catalogue, Recommendations),
 * with Overview (edit, documents, team, About) first. The catalogue tab carries the name the owner gave it.
 */
private fun tabsFor(l: ListingRow, manage: Boolean): List<Pair<DashTab, String>> {
    if (!manage) return listOf(DashTab.OVERVIEW to Str.get(R.string.g7_dash_tab_overview), DashTab.REVIEWS to Str.get(R.string.g7_dash_tab_recs))
    val cat = PageTypes.catalogue(l)
    return buildList {
        add(DashTab.OVERVIEW to Str.get(R.string.g7_dash_tab_overview)); add(DashTab.FEED to Str.get(R.string.g7_dash_tab_feed)); add(DashTab.PHOTOS to Str.get(R.string.g7_dash_tab_gallery))
        if (l.kind == "BUSINESS" || l.kind == "SKILL") add(DashTab.ITEMS to cat.label)
        add(DashTab.REVIEWS to Str.get(R.string.g7_dash_tab_recs))
    }
}

/**
 * One listing's control room: how to go live (a checklist of what's missing), the open / available switch, and tabs for
 * everything the owner manages: products or services, photos or portfolio, the listing's feed, and reviews.
 */
@Composable
fun ListingDashboardScreen(vm: BucksViewModel, id: String, onBack: () -> Unit, onEdit: (kind: String, id: String) -> Unit, onItem: (listingId: String, itemId: String?) -> Unit,
                           onDocs: (String) -> Unit, onMembers: (String) -> Unit, onRecommend: (String) -> Unit, onOrders: (String) -> Unit, onJobs: (String) -> Unit,
                           onOpenProfile: (String) -> Unit, onPreview: (String) -> Unit = onOpenProfile, onPaymentQr: () -> Unit, onVehicles: () -> Unit, onShowcaseDocs: (String) -> Unit = {}) {
    val m = vm.myListings
    LaunchedEffect(id) { if (!m.loaded) m.refresh(); m.loadCounts(id) }
    val l = m.listing(id)
    if (l == null) {
        ContentColumn(Modifier.fillMaxHeight()) { BucksTopBar(stringResource(R.string.g7_dash_listing), onBack = onBack)
            val err = m.error
            when { m.loaded -> Column(Modifier.padding(Gutter)) { Text(stringResource(R.string.g7_dash_not_found), style = MaterialTheme.typography.titleMedium); Muted(stringResource(R.string.g7_dash_not_found_sub), Modifier.padding(top = 4.dp)) }
                   err != null -> LoadError(err, Modifier.padding(Gutter)) { m.refresh() }
                   else -> CenteredLoading() } }
        return
    }
    val manage = m.canManage(id); val owner = m.isOwner(id); val ctx = LocalContext.current
    LaunchedEffect(id, l.kind) { if (l.kind == "BUSINESS" || l.kind == "SKILL") m.loadItems(id); if (l.kind != "DRIVER" && manage) vm.services.loadCompliance(id) }
    val tabs = tabsFor(l, manage)
    var tab by rememberSaveable(id) { mutableStateOf(DashTab.OVERVIEW) }
    var menu by remember { mutableStateOf(false) }; var confirmDelete by remember { mutableStateOf(false) }
    var showAgent by remember { mutableStateOf(false) }

    Column(Modifier.fillMaxSize()) {
        BucksTopBar(l.title, onBack = onBack, actions = {
            if (manage && (l.kind == "BUSINESS" || l.kind == "SKILL")) {
                IconButton(onClick = { showAgent = true }) { Icon(Icons.Rounded.AutoAwesome, "Shop Assistant") }
            }
            IconButton(onClick = { onPreview(id) }) { Icon(Icons.Rounded.Visibility, stringResource(R.string.g7_cd_dash_customer_view)) }
            IconButton(onClick = { shareText(ctx, listOfNotNull(l.category.ifBlank { null }, l.area.ifBlank { null }).joinToString(", ").let { if (it.isBlank()) Str.get(R.string.g7_dash_share_text, l.title) else Str.get(R.string.g7_dash_share_text_detail, l.title, it) }) }) { Icon(Icons.Rounded.IosShare, stringResource(R.string.g7_cd_share)) }
            if (manage) Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, stringResource(R.string.g7_cd_more)) }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text(stringResource(R.string.g7_dash_edit_details)) }, { menu = false; onEdit(l.kind, id) }, leadingIcon = { Icon(Icons.Rounded.Edit, null) })
                    if (l.kind != "DRIVER") DropdownMenuItem({ Text(stringResource(R.string.g7_dash_documents)) }, { menu = false; onDocs(id) }, leadingIcon = { Icon(Icons.Rounded.Description, null) })
                    if (l.kind != "DRIVER") DropdownMenuItem({ Text(stringResource(R.string.g7_dash_team)) }, { menu = false; onMembers(id) }, leadingIcon = { Icon(Icons.Rounded.Groups, null) })
                    if (owner) DropdownMenuItem({ Text(stringResource(R.string.g7_dash_delete), color = MaterialTheme.colorScheme.error) }, { menu = false; confirmDelete = true }, leadingIcon = { Icon(Icons.Rounded.Delete, null, tint = MaterialTheme.colorScheme.error) })
                }
            }
        })
        StatusStrip(m, l, manage)
        if (tabs.size > 1) ScrollableTabRow(selectedTabIndex = tabs.indexOfFirst { it.first == tab }.coerceAtLeast(0), edgePadding = Gutter, containerColor = MaterialTheme.colorScheme.surface, divider = { Divider() }) {
            tabs.forEach { (t, label) -> Tab(selected = tab == t, onClick = { tab = t }, text = { Text(label, style = MaterialTheme.typography.labelLarge) }) }
        }
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            Box(Modifier.widthIn(max = 900.dp).fillMaxSize()) {
                when (tab) {
                    DashTab.OVERVIEW -> OverviewTab(vm, l, manage, owner, goTo = { target ->
                        when (target) { "EDIT" -> onEdit(l.kind, id); "PHOTOS" -> tab = DashTab.PHOTOS; "ITEMS" -> tab = DashTab.ITEMS; "VEHICLES" -> onVehicles(); "DOCS" -> onDocs(id); "SHOWCASE" -> onShowcaseDocs(id); "RECOMMEND" -> onRecommend(id)
                            "MEMBERS" -> onMembers(id); "ORDERS" -> onOrders(id); "JOBS" -> onJobs(id); "PAYMENT" -> onPaymentQr(); "PROFILE" -> onOpenProfile(id); "AGENT" -> showAgent = true } })
                    DashTab.ITEMS -> ItemsTab(m, l, onItem)
                    DashTab.PHOTOS -> PhotosTab(vm, l)
                    DashTab.FEED -> FeedManageTab(vm, l)
                    DashTab.REVIEWS -> ReviewsManageTab(vm, l)
                }
            }
        }
    }
    val sellsProducts = PageTypes.of(l)?.sellsProducts == true
    if (confirmDelete) ConfirmDialog(stringResource(R.string.g7_dash_delete_title, l.title), stringResource(R.string.g7_dash_delete_body), stringResource(R.string.g7_dash_delete),
        onConfirm = { m.deleteListing(id) { onBack() } }, onDismiss = { confirmDelete = false })
    if (showAgent) VendorAgentSheet(
        vm = vm,
        listing = l,
        sellsProducts = sellsProducts,
        onOpenOrders = { if (sellsProducts) onOrders(id) },
        onDismiss = { showAgent = false },
    )
}

/** Under the top bar on every tab: where the listing stands, and the switch when it's live. */
@Composable
private fun StatusStrip(m: MyListings, l: ListingRow, manage: Boolean) {
    val recs = m.recommendations[l.id] ?: 0
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = Gutter, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            when (l.status) {
                "LIVE" -> { Text(onlineLabel(l, l.online), style = MaterialTheme.typography.titleSmall); Muted(if (l.online) stringResource(R.string.g7_dash_live_on) else stringResource(R.string.g7_dash_live_off)) }
                "SUSPENDED" -> { Text(if (l.complianceHold) stringResource(R.string.g7_dash_paused_docs) else stringResource(R.string.g7_dash_suspended), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.error); Muted(if (l.complianceHold) stringResource(R.string.g7_dash_paused_docs_sub) else stringResource(R.string.g7_dash_suspended_sub)) }
                else -> { Text(stringResource(R.string.g7_dash_not_live), style = MaterialTheme.typography.titleSmall); Muted(stringResource(R.string.g7_dash_recs_of, recs, NEEDED)) }
            }
        }
        if (l.status == "LIVE" && manage) ListingSwitch(l.online) { m.setOnline(l.id, it) } else ListingStatusPill(l, recs)
    }
}

/* ---------- Overview ---------- */

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun OverviewTab(vm: BucksViewModel, l: ListingRow, manage: Boolean, owner: Boolean, goTo: (String) -> Unit) {
    val m = vm.myListings; val recs = m.recommendations[l.id] ?: 0; val c = m.counts[l.id]
    val hasVehicle = m.vehicles.any { it.status != "SUSPENDED" }
    // The page type of a business (never null for one); orders and payment exist only where it sells products.
    val type = PageTypes.of(l); val sells = type?.sellsProducts == true
    val steps = goLiveSteps(l, if (l.kind == "BUSINESS" || l.kind == "SKILL") m.items[l.id] else emptyList(), if (l.kind == "DRIVER") emptyList() else vm.services.compliance[l.id], recs, hasVehicle, type)
    val noUpi = vm.dispatch.enabled && vm.dispatch.paymentLinkLoaded && vm.dispatch.paymentLink == null
    LaunchedEffect(Unit) { if (vm.dispatch.enabled && !vm.dispatch.paymentLinkLoaded) vm.dispatch.refreshPaymentLink() }
    // The owner's licence for this page (status only; supabase/migrations/billing.sql). Nothing shows while billing is off.
    val plan = if (owner && (l.kind == "SKILL" || l.kind == "BUSINESS")) rememberMyLicences(l.status)?.firstOrNull { it.listingId == l.id } else null
    LazyColumn(contentPadding = PaddingValues(Gutter), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item {
            BucksCard(padding = 0) {
                ListingCover(l, Modifier.fillMaxWidth().height(170.dp))
                Column(Modifier.padding(16.dp)) {
                    Text(l.title, style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold))
                    Muted(listOfNotNull(type?.label ?: kindLabel(l.kind), l.category.ifBlank { null }, l.area.ifBlank { null }).joinToString(" · "))
                    if (l.kind == "ASSET") Text(assetPriceLine(l.details), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(top = 6.dp))
                }
            }
        }
        if (manage && l.status != "LIVE") item {
            val done = steps.count { it.done }
            BucksCard {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.g7_dash_go_live), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f)); Muted(stringResource(R.string.g7_dash_steps_done, done, steps.size))
                }
                LinearProgressIndicator(progress = { done.toFloat() / steps.size }, modifier = Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 4.dp).height(6.dp).clip(CircleShape), gapSize = 0.dp, drawStopIndicator = {})
                Muted(pluralStringResource(R.plurals.g7_dash_go_live_note, NEEDED, NEEDED), Modifier.padding(bottom = 4.dp))
                steps.forEach { s -> GoLiveRow(s) { goTo(s.target) } }
            }
        }
        if (plan != null) item { PlanCard(plan) }
        if (manage && sells && noUpi && owner) item {
            Notice(stringResource(R.string.g7_dash_add_qr_note))
            SmallButton(stringResource(R.string.g7_dash_add_qr), Modifier.padding(top = 8.dp)) { goTo("PAYMENT") }
        }
        if (manage && sells && owner) item { StoreRidersReminder(vm, l) { goTo("MEMBERS") } }
        item {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                StatTile(Modifier.weight(1f), "$recs", stringResource(R.string.g7_dash_stat_recommended))
                StatTile(Modifier.weight(1f), "${c?.syncs ?: "–"}", stringResource(R.string.g7_dash_stat_synced))
                StatTile(Modifier.weight(1f), trustPct(l.trustUp, l.trustDown), stringResource(R.string.g7_dash_stat_positive))
                if (l.kind != "DRIVER") StatTile(Modifier.weight(1f), "${c?.members ?: "–"}", stringResource(R.string.g7_dash_team))
            }
        }
        item { AboutCard(l, manage) { goTo("EDIT") } }
        if (manage) item { ShowcaseDocsCard(l.id) { goTo("SHOWCASE") } }
        if (manage) item {
            SectionTitle(stringResource(R.string.g7_dash_manage), Modifier.padding(bottom = 4.dp))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (l.kind == "BUSINESS" || l.kind == "SKILL") ManageTile(Icons.Rounded.AutoAwesome, "Assistant") { goTo("AGENT") }
                ManageTile(Icons.Rounded.Edit, stringResource(R.string.g7_dash_edit_details)) { goTo("EDIT") }
                if (l.kind != "DRIVER") ManageTile(Icons.Rounded.Description, stringResource(R.string.g7_dash_documents)) { goTo("DOCS") }
                if (l.kind != "DRIVER") ManageTile(Icons.Rounded.Groups, stringResource(R.string.g7_dash_team)) { goTo("MEMBERS") }
                if (sells) ManageTile(Icons.Rounded.Assignment, stringResource(R.string.g7_dash_orders)) { goTo("ORDERS") }
                if (l.kind == "BUSINESS") ManageTile(Icons.Rounded.Work, if (type?.key == "NGO_CHARITY") stringResource(R.string.g7_dash_volunteers) else stringResource(R.string.g7_dash_jobs)) { goTo("JOBS") }
                if (sells && owner) ManageTile(Icons.Rounded.QrCode2, stringResource(R.string.g7_dash_payment_qr)) { goTo("PAYMENT") }
                if (l.kind == "DRIVER") ManageTile(Icons.Rounded.TwoWheeler, stringResource(R.string.g7_dash_vehicles)) { goTo("VEHICLES") }
                ManageTile(Icons.Rounded.ArrowUpward, if (l.status == "PENDING") stringResource(R.string.g7_dash_get_recommended) else stringResource(R.string.g7_dash_recommend_code)) { goTo("RECOMMEND") }
                ManageTile(Icons.Rounded.Visibility, stringResource(R.string.g7_dash_customer_view)) { goTo("PROFILE") }
            }
        } else item { Notice(stringResource(R.string.g7_dash_store_rider_note)) }
    }
}

/**
 * Until the shop has a store rider who can actually be rung (accepted the invite and has a checked bike), its deliveries depend on Bucks
 * delivery agents being online nearby, and there may be none. Shows nothing while the riders load, when they can't be read, or once one
 * is ready.
 */
@Composable
private fun StoreRidersReminder(vm: BucksViewModel, l: ListingRow, onTeam: () -> Unit) {
    val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    var riders by remember(l.id) { mutableStateOf<List<com.bucks.app.data.StoreRider>?>(null) }
    LaunchedEffect(l.id) { vm.commerce.loadDeliveryRadius(); riders = runCatching { com.bucks.app.data.DeliveryBackend.storeRiders(l.id) }.getOrNull() }
    val r = riders ?: return
    if (r.any { it.hasBike }) return
    BucksCard {
        Text(stringResource(R.string.g7_rd_dash_title), style = MaterialTheme.typography.titleMedium)
        Muted(if (r.isEmpty()) stringResource(R.string.g7_rd_dash_none, vm.commerce.deliveryRadiusLabel) else stringResource(R.string.g7_rd_dash_no_bike), Modifier.padding(top = 4.dp))
        if (r.isEmpty()) Muted(stringResource(R.string.g7_rd_needs, vm.commerce.deliveryRadiusLabel), Modifier.padding(top = 6.dp))
        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (r.isEmpty()) SmallButton(stringResource(R.string.g7_rd_open_team), onClick = onTeam)
            SmallButton(stringResource(R.string.g7_rd_send_app), tonal = true) { com.bucks.app.ui.Invite.share(ctx, scope, Str.get(R.string.g7_rd_share_store, l.title)) }
        }
    }
}

/** Entry to the documents shown on the public profile, with the number of people waiting for an answer. Separate from the documents Bucks checks. */
@Composable
private fun ShowcaseDocsCard(listingId: String, onClick: () -> Unit) {
    var waiting by remember(listingId) { mutableStateOf(0) }
    LaunchedEffect(listingId) { waiting = runCatching { Backend.showcaseDocs(listingId).sumOf { it.pendingRequests } }.getOrDefault(0) }
    BucksCard(onClick = onClick, padding = 14) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.g7_dash_docs_to_show), style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
            if (waiting > 0) PillWarn(stringResource(R.string.g7_dash_waiting, waiting))
        }
        Muted(stringResource(R.string.g7_dash_docs_to_show_sub), Modifier.padding(top = 4.dp))
    }
}

private fun trustPct(up: Int, down: Int) = if (up + down == 0) "–" else Str.get(R.string.g7_dash_pct, (up * 100) / (up + down))

@Composable
private fun StatTile(modifier: Modifier, value: String, label: String) = Column(modifier.clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surfaceContainer).padding(vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
    Text(value, style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold)); Muted(label, maxLines = 1)
}

@Composable
private fun ManageTile(icon: ImageVector, label: String, onClick: () -> Unit) = Column(Modifier.width(104.dp).clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surfaceContainer).clickable(onClick = onClick).padding(vertical = 14.dp, horizontal = 6.dp),
    horizontalAlignment = Alignment.CenterHorizontally) {
    Icon(icon, null, tint = MaterialTheme.colorScheme.primary); Text(label, style = MaterialTheme.typography.labelMedium, textAlign = TextAlign.Center, maxLines = 2, modifier = Modifier.padding(top = 6.dp))
}

/** The listing's public facts, read-only, with Edit. */
@Composable
private fun AboutCard(l: ListingRow, manage: Boolean, onEdit: () -> Unit) = BucksCard {
    val d = l.details
    Row(verticalAlignment = Alignment.CenterVertically) { Text(stringResource(R.string.g7_dash_about), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f)); if (manage) TextButton(onClick = onEdit) { Text(stringResource(R.string.g7_dash_edit)) } }
    if (l.description.isNotBlank()) Text(l.description, style = MaterialTheme.typography.bodyMedium) else Muted(stringResource(R.string.g7_dash_no_description))
    val facts = buildList<Pair<String, String>> {
        when (l.kind) {
            "BUSINESS" -> { val t = PageTypes.of(l); val shop = t == null || t.isShop
                d.str("hours").ifBlank { null }?.let { add((if (shop) stringResource(R.string.g7_dash_f_hours) else stringResource(R.string.g7_dash_f_timings)) to it) }
                if (shop) { d.int("delivery_radius_km")?.let { add(stringResource(R.string.g7_dash_f_delivers_within) to stringResource(R.string.g7_dist_km, it.toString())) }
                    add(stringResource(R.string.g7_dash_f_delivery) to if (d.bool("free_delivery")) stringResource(R.string.g7_dash_f_free_customers) else stringResource(R.string.g7_dash_f_customer_pays)); if (d.bool("cod")) add(stringResource(R.string.g7_dash_f_cod) to stringResource(R.string.g7_dash_f_own_riders)) }
                else { d.str("registration").ifBlank { null }?.let { add(pageRegistrationLabel(t) to it) }; d.str("website").ifBlank { null }?.let { add(stringResource(R.string.g7_dash_f_website) to it) }; d.str("email").ifBlank { null }?.let { add(stringResource(R.string.g7_dash_f_email) to it) } } }
            "SKILL" -> { d.str("rate").ifBlank { null }?.let { add(stringResource(R.string.g7_dash_f_rate) to it) }; d.str("level").ifBlank { null }?.let { add(stringResource(R.string.g7_dash_f_experience) to it) }; d.strings("languages").takeIf { it.isNotEmpty() }?.let { add(stringResource(R.string.g7_dash_f_languages) to it.joinToString(", ")) } }
            "ASSET" -> { add(stringResource(R.string.g7_dash_f_listing) to assetPriceLine(d)); d.num("deposit")?.takeIf { it > 0 }?.let { add(stringResource(R.string.g7_dash_f_deposit) to rupees(it.toLong())) }
                d.num("area_sqft")?.takeIf { it > 0 }?.let { add(stringResource(R.string.g7_dash_f_size) to stringResource(R.string.g7_dash_sqft, it.toLong().toString())) }; d.int("bedrooms")?.let { add(stringResource(R.string.g7_dash_f_bedrooms) to "$it") }
                d.str("furnishing").ifBlank { null }?.let { add(stringResource(R.string.g7_dash_f_furnishing) to it) }; d.str("available_from").ifBlank { null }?.let { add(stringResource(R.string.g7_dash_f_available_from) to it) }
                d.int("year")?.let { add(stringResource(R.string.g7_dash_f_year) to "$it") }; d.int("km_driven")?.let { add(stringResource(R.string.g7_dash_f_driven) to stringResource(R.string.g7_dist_km, rupees(it).removePrefix("₹"))) }
                if (d.bool("negotiable")) add(stringResource(R.string.g7_dash_f_price) to stringResource(R.string.g7_dash_f_negotiable)) }
            "DRIVER" -> { d.str("vehicle_kind").ifBlank { null }?.let { add(stringResource(R.string.g7_dash_f_drives) to vehicleKindLabel(it)) }; d.str("model").ifBlank { null }?.let { add(stringResource(R.string.g7_dash_f_model) to it) }; d.strings("languages").takeIf { it.isNotEmpty() }?.let { add(stringResource(R.string.g7_dash_f_languages) to it.joinToString(", ")) } }
        }
    }
    facts.forEach { (k, v) -> Row(Modifier.padding(top = 8.dp)) { Muted(k, Modifier.width(120.dp)); Text(v, style = MaterialTheme.typography.bodyMedium) } }
}

/* ---------- Products / services ---------- */

@Composable
private fun ItemsTab(m: MyListings, l: ListingRow, onItem: (String, String?) -> Unit) {
    val itemKind = itemKindOf(l); val noun = itemNoun(itemKind)
    val rows = m.items[l.id]
    var q by rememberSaveable(l.id) { mutableStateOf("") }; var group by rememberSaveable(l.id) { mutableStateOf<String?>(null) }
    var deleting by remember { mutableStateOf<ItemRow?>(null) }
    var showCsv by remember { mutableStateOf(false) }
    val groups = rows.orEmpty().map { it.group.trim() }.filter { it.isNotBlank() }.distinct().sorted()
    val shown = rows.orEmpty().filter { (q.isBlank() || it.name.contains(q.trim(), true)) && (group == null || it.group.trim() == group) }
    LazyColumn(contentPadding = PaddingValues(bottom = 24.dp)) {
        item {
            Column(Modifier.padding(horizontal = Gutter, vertical = 12.dp)) {
                AddItemButton(l) { onItem(l.id, null) }
                if (l.kind != "DRIVER") SecondaryButton(stringResource(R.string.g8_csv_button), Modifier.padding(top = 8.dp)) { showCsv = true }
                if (rows.orEmpty().size > 6) BucksField(q, { q = it }, placeholder = when (itemKind) { "SERVICE" -> stringResource(R.string.g7_dash_search_services); "PROGRAM" -> stringResource(R.string.g7_dash_search_programs); "EVENT" -> stringResource(R.string.g7_dash_search_events); else -> stringResource(R.string.g7_dash_search_products) }, modifier = Modifier.padding(top = 12.dp))
                if (groups.size > 1) { val all = stringResource(R.string.g7_dash_all); ChipRow(listOf(all) + groups, group ?: all, Modifier.padding(top = 4.dp)) { group = if (it == all) null else it } }
                if (rows != null && rows.isNotEmpty()) Muted(stringResource(R.string.g7_dash_items_count_line, when (itemKind) { "SERVICE" -> pluralStringResource(R.plurals.g7_dash_n_services, rows.size, rows.size); "PROGRAM" -> pluralStringResource(R.plurals.g7_dash_n_programs, rows.size, rows.size); "EVENT" -> pluralStringResource(R.plurals.g7_dash_n_events, rows.size, rows.size); else -> pluralStringResource(R.plurals.g7_dash_n_products, rows.size, rows.size) }, rows.count { it.inStock }, itemOnLabel(itemKind, true).lowercase()), Modifier.padding(top = 8.dp))
            }
        }
        when {
            rows == null -> item { CenteredLoading() }
            rows.isEmpty() -> item {
                BucksCard(Modifier.padding(horizontal = Gutter)) {
                    Text(when (itemKind) { "SERVICE" -> stringResource(R.string.g7_dash_no_services); "PROGRAM" -> stringResource(R.string.g7_dash_no_programs); "EVENT" -> stringResource(R.string.g7_dash_no_events); else -> stringResource(R.string.g7_dash_no_products) }, style = MaterialTheme.typography.titleMedium)
                    Muted(itemEmptyCopy(itemKind), Modifier.padding(top = 4.dp))
                }
            }
            shown.isEmpty() -> item { Muted(stringResource(R.string.g7_dash_nothing_matches), Modifier.padding(Gutter)) }
            else -> items(shown, key = { it.id ?: it.name }) { row -> ItemManageRow(m, row, onEdit = { onItem(l.id, row.id) }, onDelete = { deleting = row }); Divider() }
        }
    }
    deleting?.let { r -> ConfirmDialog(stringResource(R.string.g7_dash_remove_item_title, r.name), stringResource(R.string.g7_dash_remove_item_body), stringResource(R.string.g7_dash_remove), onConfirm = { m.deleteItem(r) {} }, onDismiss = { deleting = null }) }
    if (showCsv) CatalogueCsvSheet(m, l) { showCsv = false }
}

@Composable
private fun ItemManageRow(m: MyListings, row: ItemRow, onEdit: () -> Unit, onDelete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clickable(onClick = onEdit).padding(horizontal = Gutter, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        PhotoOrIcon(row.photos.firstOrNull()?.url ?: row.photoUrl, itemIcon(row.kind), size = 56)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(row.name, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(itemPriceLabel(row.kind, row.price), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold))
                row.mrp?.takeIf { it > row.price }?.let { Text(rupees(it), style = MaterialTheme.typography.labelSmall.copy(textDecoration = TextDecoration.LineThrough), color = MaterialTheme.colorScheme.onSurfaceVariant) }
                if (row.unit.isNotBlank()) Muted(row.unit, maxLines = 1)
            }
            Muted(listOfNotNull(row.group.ifBlank { null }, row.stock?.let { if (it == 0) stringResource(R.string.g7_dash_sold_out) else stringResource(R.string.g7_dash_n_left, it) }, if (row.photos.size > 1) pluralStringResource(R.plurals.g7_dash_n_photos, row.photos.size, row.photos.size) else null).joinToString(" · "), maxLines = 1)
        }
        Switch(checked = row.inStock, onCheckedChange = { on -> m.setInStock(row, on) })
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, stringResource(R.string.g7_cd_more)) }
            DropdownMenu(menu, { menu = false }) {
                DropdownMenuItem({ Text(stringResource(R.string.g7_dash_edit)) }, { menu = false; onEdit() }, leadingIcon = { Icon(Icons.Rounded.Edit, null) })
                DropdownMenuItem({ Text(stringResource(R.string.g7_dash_duplicate)) }, { menu = false; m.duplicateItem(row) }, leadingIcon = { Icon(Icons.Rounded.ContentCopy, null) })
                DropdownMenuItem({ Text(stringResource(R.string.g7_dash_remove), color = MaterialTheme.colorScheme.error) }, { menu = false; onDelete() }, leadingIcon = { Icon(Icons.Rounded.Delete, null, tint = MaterialTheme.colorScheme.error) })
            }
        }
    }
}

/* ---------- Photos / portfolio ---------- */

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PhotosTab(vm: BucksViewModel, l: ListingRow) {
    val m = vm.myListings; val ctx = LocalContext.current
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(10)) { uris ->
        val picked = uris.mapNotNull { u -> Upload.read(ctx, u)?.asListingPhoto() }
        if (uris.isNotEmpty() && picked.isEmpty()) vm.toast(Str.get(R.string.g7_dash_images_unreadable))
        if (picked.isNotEmpty()) m.addGalleryPhotos(l.id, picked)
    }
    var open by remember { mutableStateOf<MediaPhoto?>(null) }
    val g = l.gallery; val type = PageTypes.of(l)
    LazyVerticalGrid(GridCells.Adaptive(112.dp), contentPadding = PaddingValues(Gutter), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        item(span = { androidx.compose.foundation.lazy.grid.GridItemSpan(maxLineSpan) }) {
            Column(Modifier.padding(bottom = 6.dp)) {
                Text(if (l.kind == "SKILL") stringResource(R.string.g7_dash_portfolio) else type?.let { pagePhotosLabel(it) } ?: stringResource(R.string.g7_dash_photos), style = MaterialTheme.typography.titleMedium)
                Muted(when { l.kind == "SKILL" -> stringResource(R.string.g7_dash_photos_skill)
                    l.kind == "ASSET" -> stringResource(R.string.g7_dash_photos_asset)
                    type != null && !type.isShop -> stringResource(R.string.g7_dash_photos_place)
                    else -> stringResource(R.string.g7_dash_photos_shop) } + " " + stringResource(R.string.g7_dash_photos_count, g.size))
                if (m.busy) LinearProgressIndicator(Modifier.fillMaxWidth().padding(top = 8.dp))
            }
        }
        if (g.size < 20) item {
            Box(Modifier.aspectRatio(1f).clip(MaterialTheme.shapes.medium).border(1.dp, MaterialTheme.colorScheme.outline, MaterialTheme.shapes.medium).clickable(enabled = !m.busy) { pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
                contentAlignment = Alignment.Center) { Column(horizontalAlignment = Alignment.CenterHorizontally) { Icon(Icons.Rounded.PhotoCamera, null, tint = MaterialTheme.colorScheme.primary); Text(stringResource(R.string.g7_dash_add_photos), style = MaterialTheme.typography.labelMedium) } }
        }
        items(g, key = { it.url }) { p ->
            Box(Modifier.aspectRatio(1f).clip(MaterialTheme.shapes.medium).clickable { open = p }) {
                AsyncImage(Backend.listingPhoto(p.url) ?: p.url, p.caption.ifBlank { null }, Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainer), contentScale = ContentScale.Crop)
                if (p.url == l.photoUrl) Box(Modifier.padding(6.dp)) { Pill(stringResource(R.string.g7_dash_cover), MaterialTheme.colorScheme.primary, MaterialTheme.colorScheme.onPrimary) }
                if (p.caption.isNotBlank()) Text(p.caption, style = MaterialTheme.typography.labelSmall, color = androidx.compose.ui.graphics.Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.align(Alignment.BottomStart).fillMaxWidth().background(androidx.compose.ui.graphics.Color.Black.copy(alpha = 0.45f)).padding(horizontal = 6.dp, vertical = 3.dp))
            }
        }
    }
    open?.let { p ->
        var caption by remember(p.url) { mutableStateOf(p.caption) }; var confirm by remember(p.url) { mutableStateOf(false) }
        val i = g.indexOfFirst { it.url == p.url }
        ModalBottomSheet(onDismissRequest = { open = null }, dragHandle = { SheetCloseHandle({ open = null }) }) {
            Column(Modifier.padding(horizontal = Gutter).padding(bottom = 28.dp)) {
                AsyncImage(Backend.listingPhoto(p.url) ?: p.url, null, Modifier.fillMaxWidth().heightIn(max = 320.dp).clip(MaterialTheme.shapes.medium), contentScale = ContentScale.Fit)
                BucksField(caption, { caption = it.take(200) }, if (l.kind == "SKILL") stringResource(R.string.g7_dash_what_job) else stringResource(R.string.g7_dash_caption), if (l.kind == "SKILL") stringResource(R.string.g7_dash_what_job_hint) else stringResource(R.string.g7_dash_optional), Modifier.padding(top = 12.dp))
                PrimaryButton(stringResource(R.string.g7_dash_save_caption), enabled = caption.trim() != p.caption) { m.setCaption(l.id, p.url, caption); open = null }
                Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SmallButton(stringResource(R.string.g7_dash_make_cover), Modifier.weight(1f), tonal = true, enabled = p.url != l.photoUrl) { m.setCover(l.id, p.url); open = null }
                    IconButton(onClick = { m.moveGalleryPhoto(l.id, p.url, -1); open = null }, enabled = i > 0) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.g7_cd_dash_move_earlier)) }
                    IconButton(onClick = { m.moveGalleryPhoto(l.id, p.url, 1); open = null }, enabled = i in 0 until g.lastIndex) { Icon(Icons.Rounded.ChevronRight, stringResource(R.string.g7_cd_dash_move_later)) }
                }
                BadButton(stringResource(R.string.g7_dash_remove_photo), Modifier.padding(top = 4.dp)) { confirm = true }
            }
        }
        if (confirm) ConfirmDialog(stringResource(R.string.g7_dash_remove_photo_title), if (p.url == l.photoUrl) stringResource(R.string.g7_dash_remove_photo_cover) else stringResource(R.string.g7_dash_remove_photo_body), stringResource(R.string.g7_dash_remove),
            onConfirm = { m.removeGalleryPhoto(l.id, p.url); open = null }, onDismiss = { confirm = false })
    }
}

/* ---------- Feed ---------- */

@Composable
private fun FeedManageTab(vm: BucksViewModel, l: ListingRow) {
    val m = vm.myListings
    LaunchedEffect(l.id) { m.loadPosts(l.id) }
    var text by rememberSaveable(l.id) { mutableStateOf("") }; var photo by remember { mutableStateOf<Picked?>(null) }; var preview by remember { mutableStateOf<Uri?>(null) }
    var deleting by remember { mutableStateOf<PostRow?>(null) }
    val pick = rememberImagePicker(onUnusable = { vm.toast(Str.get(R.string.g7_dash_image_unreadable)) }) { p, u -> photo = p; preview = u }
    val posts = m.posts[l.id]
    LazyColumn(contentPadding = PaddingValues(bottom = 24.dp)) {
        item {
            BucksCard(Modifier.padding(Gutter)) {
                Text(stringResource(R.string.g7_dash_post_as, l.title), style = MaterialTheme.typography.titleMedium)
                Muted(stringResource(R.string.g7_dash_post_note), Modifier.padding(bottom = 8.dp))
                BucksField(text, { text = it.take(1000) }, placeholder = if (l.kind == "SKILL") stringResource(R.string.g7_dash_post_hint_skill) else stringResource(R.string.g7_dash_post_hint_shop), singleLine = false, minLines = 3)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (preview != null) Box { AsyncImage(preview, null, Modifier.size(64.dp).clip(MaterialTheme.shapes.small), contentScale = ContentScale.Crop)
                        IconButton(onClick = { photo = null; preview = null }, modifier = Modifier.align(Alignment.TopEnd).size(24.dp)) { Icon(Icons.Rounded.Close, stringResource(R.string.g7_dash_remove_photo), Modifier.size(16.dp)) } }
                    else SmallButton(stringResource(R.string.g7_dash_add_photo), tonal = true, onClick = pick)
                    Spacer(Modifier.weight(1f))
                    SmallButton(if (m.busy) stringResource(R.string.g7_dash_posting) else stringResource(R.string.g7_dash_post), enabled = !m.busy && (text.isNotBlank() || photo != null)) { m.postAs(l.id, text, photo) { text = ""; photo = null; preview = null } }
                }
            }
        }
        when {
            posts == null -> item { CenteredLoading() }
            posts.isEmpty() -> item { Muted(stringResource(R.string.g7_dash_no_posts), Modifier.padding(horizontal = Gutter)) }
            else -> items(posts, key = { it.id }) { p ->
                Column(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Muted(listOfNotNull(ago(p.createdAt), vm.social.nameOf(p.authorId).takeIf { it != "…" }?.let { stringResource(R.string.g7_dash_by, it) }).joinToString(" · "), Modifier.weight(1f))
                        IconButton(onClick = { deleting = p }) { Icon(Icons.Rounded.DeleteOutline, stringResource(R.string.g7_cd_dash_delete_post)) }
                    }
                    if (p.body.isNotBlank()) Text(p.body, style = MaterialTheme.typography.bodyMedium)
                    com.bucks.app.ui.screens.PostMedia(vm, p.media) // opens full screen when tapped (QA BUG-042)
                    Muted(stringResource(R.string.g7_dash_post_stats, p.up.toString(), p.down.toString(), p.comments.toString()), Modifier.padding(top = 6.dp))
                }
                Divider()
            }
        }
    }
    deleting?.let { p -> ConfirmDialog(stringResource(R.string.g7_dash_delete_post_title), stringResource(R.string.g7_dash_delete_post_body), stringResource(R.string.g7_dash_delete), onConfirm = { m.deletePost(p) }, onDismiss = { deleting = null }) }
}

/* ---------- Reviews and recommendations ---------- */

@Composable
private fun ReviewsManageTab(vm: BucksViewModel, l: ListingRow) {
    val m = vm.myListings; val st = MaterialTheme.status
    LaunchedEffect(l.id) { m.loadReviews(l.id); m.loadCounts(l.id) }
    val rows = m.reviews[l.id]; val recs = m.recommendations[l.id] ?: 0
    LazyColumn(contentPadding = PaddingValues(Gutter), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                StatTile(Modifier.weight(1f), trustPct(l.trustUp, l.trustDown), stringResource(R.string.g7_dash_stat_positive))
                StatTile(Modifier.weight(1f), "${l.trustUp}", stringResource(R.string.g7_dash_stat_recommend))
                StatTile(Modifier.weight(1f), "${l.trustDown}", stringResource(R.string.g7_dash_stat_dont))
            }
        }
        item {
            BucksCard(tint = true) {
                Text(pluralStringResource(R.plurals.g7_dash_recs_people, recs, recs), style = MaterialTheme.typography.titleSmall)
                Muted(if (l.status == "PENDING") pluralStringResource(R.plurals.g7_dash_recs_more, (NEEDED - recs).coerceAtLeast(0), (NEEDED - recs).coerceAtLeast(0)) else stringResource(R.string.g7_dash_recs_live))
            }
        }
        item { Notice(stringResource(R.string.g7_dash_reviews_note)) }
        when {
            rows == null -> item { CenteredLoading() }
            rows.isEmpty() -> item { Muted(stringResource(R.string.g7_dash_no_reviews)) }
            else -> items(rows, key = { it.id }) { r ->
                val up = r.vote > 0
                Row(verticalAlignment = Alignment.Top) {
                    Avatar(initials(vm.social.nameOf(r.authorId)).ifBlank { "?" }, size = 40, photoUrl = vm.social.photoOf(r.authorId))
                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                        Text(vm.social.nameOf(r.authorId), style = MaterialTheme.typography.titleSmall); Muted(ago(r.createdAt))
                        Text(r.comment, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 4.dp))
                    }
                    Icon(if (up) Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward, if (up) stringResource(R.string.g7_cd_dash_recommends) else stringResource(R.string.g7_cd_dash_not_recommends), tint = if (up) st.good else st.bad)
                }
            }
        }
    }
}
