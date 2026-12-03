package com.bucks.app.ui.screens

import com.bucks.app.data.Money
import com.bucks.app.R
import androidx.compose.ui.res.stringResource
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.HelpOutline
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.bucks.app.data.Backend
import com.bucks.app.data.listingPhoto
import com.bucks.app.data.Trust
import com.bucks.app.data.VerificationLevel
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.PageTypes
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.shareText
import com.bucks.app.ui.theme.status
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AccountScreen(vm: BucksViewModel, initialTab: String, onMenu: () -> Unit, onMessages: () -> Unit, onProCreate: () -> Unit, onOrder: (String) -> Unit, onRequest: (String) -> Unit, onEditProfile: () -> Unit, onToggleTheme: () -> Unit, onLogout: () -> Unit, onDeleted: () -> Unit, onCreatePost: () -> Unit = {}, onOpen: (String) -> Unit = {}, showToast: (String) -> Unit) {
    if (!GlassUi.on) { AccountScreenLegacy(vm = vm, initialTab = initialTab, onMenu = onMenu, onMessages = onMessages, onProCreate = onProCreate, onOrder = onOrder, onRequest = onRequest, onEditProfile = onEditProfile, onToggleTheme = onToggleTheme, onLogout = onLogout, onDeleted = onDeleted, onCreatePost = onCreatePost, onOpen = onOpen, showToast = showToast); return }
    val s by vm.state.collectAsState(); val chats by vm.repo.chats.collectAsState(); val people by vm.repo.people.collectAsState(); val communities by vm.repo.communities.collectAsState(); val u = s.user ?: return
    val tabs = listOf("activity" to stringResource(R.string.g5_acct_tab_activity), "settings" to stringResource(R.string.g5_acct_tab_settings))
    var tab by remember(initialTab) { mutableStateOf(initialTab) }
    // Cloud builds: my real profile and posts (the demo profile writes to the local demo store, which no neighbour ever sees).
    if (tab == "profile") { if (vm.social.enabled) CloudPersonalProfile(vm, onEditProfile, onOpen, onMenu, onProCreate) else PersonalProfile(vm, onEditProfile, onCreatePost); return }
    ContentColumn(Modifier.fillMaxHeight()) { BucksTopBar(stringResource(R.string.g5_acct_title), onMenu = onMenu, unread = vm.unreadCount(chats), onChat = onMessages)
        PrimaryTabRow(selectedTabIndex = tabs.indexOfFirst { it.first == tab }.coerceAtLeast(0), containerColor = MaterialTheme.colorScheme.surface, divider = { Divider() }) { tabs.forEach { (k, l) -> Tab(selected = tab == k, onClick = { tab = k }, text = { Text(l, style = MaterialTheme.typography.labelLarge) }) } }
        // Settings is the shared list, edge to edge; the activity tab keeps the page gutter.
        Column(Modifier.verticalScroll(rememberScrollState()).padding(if (tab == "settings" && vm.social.enabled) 0.dp else Gutter)) {
            when (tab) {
                "activity" -> {
                    SectionTitle(stringResource(R.string.g5_acct_rides), Modifier.padding(bottom = 4.dp))
                    if (s.rides.isEmpty()) Muted(stringResource(R.string.g5_acct_no_rides)) else s.rides.forEach { r -> ListRowCompact(r.kind.icon, r.dest.name, r.status.name.lowercase().replaceFirstChar { it.uppercase() }.let { st -> r.driver?.let { stringResource(R.string.g5_acct_ride_line_driver, Money.format(r.fare), st, it.name) } ?: stringResource(R.string.g5_acct_amount_status, Money.format(r.fare), st) }) }
                    SectionTitle(stringResource(R.string.g5_acct_orders), Modifier.padding(top = 20.dp, bottom = 4.dp), action = if (vm.social.enabled) stringResource(R.string.g5_see_all) else null, onAction = if (vm.social.enabled) ({ onOpen(Routes.MY_ORDERS) }) else null)
                    if (vm.social.enabled) {
                        LaunchedEffect(vm.social.me?.id) { vm.commerce.refreshMyOrders() }
                        if (vm.commerce.myOrders.isEmpty()) Muted(stringResource(R.string.g5_acct_no_orders))
                        else vm.commerce.myOrders.take(5).forEach { o -> ListRowCompact(Icons.Rounded.ShoppingBag, vm.commerce.titleOf(o.listingId), stringResource(R.string.g5_acct_amount_status, Money.format(o.subtotal + if (o.feePaidBy == "BUYER") o.deliveryFee else 0), com.bucks.app.ui.screens.commerce.orderStatusLabel(o.status, o.deliveryMode))) { onOpen(Routes.cloudOrder(o.id)) } }
                    } else if (s.orders.isEmpty()) Muted(stringResource(R.string.g5_acct_no_orders)) else s.orders.forEach { o -> ListRowCompact(Icons.Rounded.ShoppingBag, o.providerName, stringResource(R.string.g5_acct_amount_status, Money.format(o.total), o.status.label)) { onOrder(o.id) } }
                    if (vm.social.enabled) { SectionTitle(stringResource(R.string.g5_acct_jobs), Modifier.padding(top = 20.dp, bottom = 4.dp)); ListRowCompact(Icons.Rounded.Work, stringResource(R.string.g5_acct_my_applications), stringResource(R.string.g5_acct_my_applications_sub)) { onOpen(Routes.MY_APPLICATIONS) } }
                    if (vm.social.enabled) { SectionTitle(stringResource(R.string.g5_acct_people), Modifier.padding(top = 20.dp, bottom = 4.dp))
                        ListRowCompact(Icons.Rounded.QrCodeScanner, stringResource(R.string.g5_acct_recommend), stringResource(R.string.g5_acct_recommend_sub)) { onOpen(Routes.RECOMMEND_SCAN) }
                        ListRowCompact(Icons.Rounded.PersonSearch, stringResource(R.string.g5_acct_find_people), stringResource(R.string.g5_acct_find_people_sub)) { onOpen(Routes.DISCOVER) } }
                    SectionTitle(stringResource(R.string.g5_acct_service_requests), Modifier.padding(top = 20.dp, bottom = 4.dp))
                    if (s.requests.isEmpty()) Muted(stringResource(R.string.g5_acct_no_requests)) else s.requests.forEach { r -> ListRowCompact(Icons.Rounded.Handyman, r.providerName, stringResource(R.string.g5_acct_amount_status, r.category, r.status.label)) { onRequest(r.id) } }
                }
                // The Bucks Pro ID card and the payment QR are Pro: they live in the ☰ Bucks Pro menu, not here.
                else -> if (vm.social.enabled) com.bucks.app.ui.social.SettingsList(vm, onOpen, onEditProfile, onLogout, onDeleted)
                else SettingsHub(vm, identity = { VerificationCard(vm, u.id, u.verified) }, onOpen = onOpen, onEditProfile = onEditProfile, onLogout = onLogout, onDeleted = onDeleted, showToast = showToast)
            }
        }
    }
}

/**
 * The You tab = my public profile on the universal profile (UniversalProfile.kt; boards "You tab = public social profile" and
 * "Universal profile system"). Cover with Settings and the Bucks Pro menu; Edit profile and Share beside the photo; name and one line;
 * stats synced · posts · contacts; My pages; Create a post; tabs Feed · About · Media (photos, videos and files) · Recommendations
 * (what I recommended). No person "% recommend": person trust is never computed (spec v1.1, ticket B5).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CloudPersonalProfile(vm: BucksViewModel, onEditProfile: () -> Unit, onOpen: (String) -> Unit, onMenu: () -> Unit, onProCreate: () -> Unit) {
    val social = vm.social; val s by vm.state.collectAsState(); val u = s.user ?: return; val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    val me = social.me
    var compose by remember { mutableStateOf(false) }; var comments by remember { mutableStateOf<String?>(null) }
    // My posts from posts_by (all of them, not only those in the Feed), voted locally like any profile.
    val posts = remember(me?.id) { me?.id?.let { com.bucks.app.ui.social.PostsOf(vm, it) } }
    LaunchedEffect(me?.id, compose) { if (me != null) { if (!compose) posts?.load(); social.refreshSyncs(); if (vm.myListings.listings.isEmpty()) vm.myListings.refresh() } }
    val name = me?.name?.ifBlank { null } ?: u.name; val area = me?.area?.ifBlank { null } ?: u.area; val bio = me?.bio?.ifBlank { null } ?: u.bio
    val shareProfile = (me?.let { stringResource(R.string.g5_share_profile_id, name, it.shortCode) } ?: stringResource(R.string.g5_share_profile, name)) + (if (area.isNotBlank()) " · $area" else "")
    val sharePostFmt = stringResource(R.string.g5_share_post)
    val ink = MaterialTheme.colorScheme.onSurface; val card = MaterialTheme.colorScheme.surface; val line = MaterialTheme.colorScheme.outline
    var tab by rememberSaveable { mutableStateOf(ProfileTab.FEED) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        ProfileMediaHeader(vm, name, me?.photoUrl, me?.coverUrl, editable = me != null, busy = social.mediaBusy,
            onPick = { slot, picked -> social.setMyPicture(slot, picked) }, onRemove = { social.clearMyPicture(it) }, avatarSize = 88.dp,
            // Top left: my avatar opens the account hub (board "You": Pro ID card, listings, orders, payment QR, Pro rows).
            topStart = { Box(Modifier.padding(start = 12.dp, top = 8.dp).size(44.dp).clip(CircleShape).border(2.dp, MaterialTheme.colorScheme.surface, CircleShape)
                .clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = stringResource(R.string.gl_cd_account_hub)) { onOpen(Routes.ACCOUNT_HUB) }) { Avatar(initials(name), size = 44, photoUrl = me?.photoUrl) } },
            topEnd = { Row(Modifier.padding(top = 8.dp, end = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                GlassIconButton(Icons.Outlined.Settings, stringResource(R.string.gl_cd_settings)) { onOpen(Routes.SETTINGS) } } },
            bottomEnd = { Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.heightIn(min = 44.dp).clip(CircleShape).background(card).border(1.dp, line, CircleShape).clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onEditProfile).padding(horizontal = 16.dp, vertical = 10.dp), contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.g5_edit_profile), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold), color = ink) }
                Box(Modifier.size(44.dp).clip(CircleShape).background(card).border(1.dp, line, CircleShape).clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = stringResource(R.string.g5_share)) { shareText(ctx, shareProfile) }, contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.IosShare, stringResource(R.string.g5_share), Modifier.size(18.dp), tint = ink) } } })
        UniversalProfileHeader(name, listOfNotNull(area.ifBlank { null }, me?.let { stringResource(R.string.g5_bucks_id_code, it.shortCode) } ?: handleOf(name)).joinToString(" · "), bio,
            stats = listOfNotNull(rememberPersonTrustStat(me?.id), ProfileStat("${social.synced.size}", stringResource(R.string.gl_stat_synced)) { onOpen(Routes.SYNC) },
                posts?.rows?.let { ProfileStat("${it.size}", stringResource(R.string.gl_stat_posts)) { tab = ProfileTab.FEED } },
                ProfileStat("", stringResource(R.string.gl_stat_contacts), icon = Icons.Outlined.Group) { onOpen(Routes.CONTACTS) }),
            extra = {
                MyPagesRow(vm, onOpen, onProCreate)
                // Create a post.
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Avatar(initials(name), size = 40, photoUrl = me?.photoUrl)
                    Box(Modifier.weight(1f).padding(start = 10.dp).heightIn(min = 44.dp).clip(CircleShape).background(card).border(1.dp, line, CircleShape).clickable { compose = true }.padding(horizontal = 14.dp, vertical = 10.dp), contentAlignment = Alignment.CenterStart) { Muted(stringResource(R.string.g5_share_nearby_hint)) }
                    IconButton(onClick = { compose = true }, modifier = Modifier.size(48.dp)) { Icon(Icons.Rounded.Add, stringResource(R.string.g5_cd_create_post), tint = ink) }
                }
            })
        ProfileTabRow(universalTabs(ProfileKind.PERSON), tab, { tab = it }, Modifier.padding(top = 14.dp))
        when (tab) {
            ProfileTab.FEED -> {
                val pp = posts; val rows = pp?.rows
                when {
                    pp == null || rows == null -> com.bucks.app.ui.screens.manage.CenteredLoading()
                    rows.isEmpty() -> Muted(stringResource(R.string.g5_posts_empty), Modifier.padding(Gutter))
                    else -> rows.forEach { p -> CloudPostCard(vm, p, onVote = { v -> scope.launch { pp.vote(p, v) } }, onComments = { comments = p.id }, onShare = { shareText(ctx, sharePostFmt.format(p.authorName, p.body)) },
                        onDelete = { social.deletePost(p.id); pp.rows = rows.filterNot { it.id == p.id } }) }
                }
            }
            ProfileTab.ABOUT -> PersonAbout(area, me?.shortCode, bio)
            // Media holds photos and videos, then files (Files moved into Media).
            ProfileTab.MEDIA -> { MyMediaTab(vm); SectionTitle(stringResource(R.string.gl_media_files), Modifier.padding(start = Gutter, end = Gutter, top = 16.dp)); MyFilesTab(vm) }
            else -> MyRecommendationsTab(vm, onOpen)
        }
        Spacer(Modifier.height(24.dp))
    }
    if (compose) NewPostSheet(vm) { compose = false }
    comments?.let { id -> CloudCommentsSheet(vm, id) { comments = null } }
}

@Composable
private fun VerificationCard(vm: BucksViewModel, id: String, levels: Set<VerificationLevel>) {
    val ctx = LocalContext.current
    val docPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> if (uri != null) vm.grantVerification(VerificationLevel.DOCUMENT) }
    BucksCard {
        Row(verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.Fingerprint, null, tint = MaterialTheme.colorScheme.primary); Column(Modifier.padding(start = 14.dp)) { Text(stringResource(R.string.g5_your_bucks_id), style = MaterialTheme.typography.titleMedium); Muted(stringResource(R.string.g5_id_key_line, "${id.take(8)}…${id.takeLast(4)}")) } }
        Muted(stringResource(R.string.g5_id_key_explain), Modifier.padding(top = 10.dp))
        Divider()
        VerificationLevel.entries.forEach { lvl -> val ok = lvl in levels
            Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(if (ok) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked, null, tint = if (ok) MaterialTheme.status.good else MaterialTheme.colorScheme.outline)
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) { Text(lvl.label, style = MaterialTheme.typography.titleSmall); Muted(lvl.detail) }
                if (!ok) when (lvl) {
                    VerificationLevel.DOCUMENT -> SmallButton(stringResource(R.string.g5_upload), tonal = true) { docPicker.launch(arrayOf("image/*", "application/pdf")) }
                    VerificationLevel.DEVICE -> SmallButton(stringResource(R.string.g5_check), tonal = true) { vm.grantVerification(VerificationLevel.DEVICE) }
                    else -> {}
                }
            }
        }
        Muted(stringResource(R.string.g5_doc_check_note), Modifier.padding(top = 10.dp))
    }
}

@Composable private fun StatCard(value: String, label: String, modifier: Modifier) = BucksCard(modifier, padding = 14) { Text(value, style = MaterialTheme.typography.titleLarge); Muted(label) }
@Composable private fun ProfileRow(icon: ImageVector, title: String, sub: String) = BucksCard(Modifier.padding(bottom = 10.dp), padding = 14) { Row(verticalAlignment = Alignment.CenterVertically) { Icon(icon, null, tint = MaterialTheme.colorScheme.primary); Column(Modifier.padding(start = 14.dp)) { Text(title, style = MaterialTheme.typography.titleMedium); Muted(sub) } } }
@Composable private fun ListRowCompact(icon: ImageVector, title: String, sub: String, onClick: (() -> Unit)? = null) { Row(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) { Avatar(icon = icon, size = 36, tinted = false); Column(Modifier.padding(start = 12.dp)) { Text(title, style = MaterialTheme.typography.titleMedium); Muted(sub) } }; Divider() }

