package com.bucks.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.bucks.app.data.Prefs
import com.bucks.app.ui.Invite
import com.bucks.app.ui.findActivity
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.filled.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.border
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.semantics.heading
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.layout
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.LocalIndication
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.data.Backend
import com.bucks.app.data.SearchHit
import com.bucks.app.ui.PageTypes
import com.bucks.app.ui.serviceForCategory
import com.bucks.app.ui.ServiceDef
import com.bucks.app.ui.SERVICE_CATALOG
import com.bucks.app.ui.serviceDef
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.bucks.app.ui.Role
import com.bucks.app.ui.components.*
import com.bucks.app.ui.theme.status
import com.bucks.app.ui.theme.accent
import kotlinx.coroutines.launch
import com.bucks.app.ui.screens.commerce.flag
import androidx.compose.ui.draw.shadow
import com.bucks.app.data.DriverLocationService
import com.bucks.app.R
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource

/** My own pin: one of the three places the theme colour appears (ink for Glass). */
val MeColor: Color @Composable @androidx.compose.runtime.ReadOnlyComposable get() = com.bucks.app.ui.theme.LocalAccent.current.colour

@Composable
fun SearchBar(hint: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    GlassSurface(
        modifier = modifier.fillMaxWidth().heightIn(min = 52.dp).clip(CircleShape).clickable(onClick = onClick),
        tier = GlassTier.REGULAR,
        shape = CircleShape,
        elevated = false,
    ) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 12.dp, top = 12.dp, bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Search, null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(10.dp))
            Text(hint, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium), color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Icon(Icons.Rounded.Tune, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
        }
    }
}

/**
 * Search results for [q]: after 3 letters the nearest matching places (streets, landmarks, towns), people by name or Bucks ID, and the row
 * that searches shops, pros and drivers on Bucks. Shared by the Search screen and the wide layout's inline search.
 */
@Composable
private fun SearchResults(vm: BucksViewModel, q: String, onPlacePicked: () -> Unit, onSearchAll: (String) -> Unit, headed: Boolean) {
    var places by remember { mutableStateOf<List<com.bucks.app.data.MapServices.PlaceHit>>(emptyList()) }
    val near = vm.state.collectAsState().value.me ?: vm.mePos
    LaunchedEffect(q) {
        places = emptyList(); val t = q.trim(); if (t.length < 3) return@LaunchedEffect
        kotlinx.coroutines.delay(500); places = com.bucks.app.data.MapServices.search(t, near).take(3)
    }
    // People, by name or Bucks ID, as cards with their quick actions; a tap opens the profile.
    val social = vm.social; val openPerson = com.bucks.app.ui.social.LocalOpenPerson.current
    var people by remember { mutableStateOf<List<com.bucks.app.data.PersonHit>>(emptyList()) }; var allPeople by remember { mutableStateOf(false) }
    val sent = remember { androidx.compose.runtime.mutableStateMapOf<String, Boolean>() }
    LaunchedEffect(social.me?.id) { if (social.me != null) social.refreshSyncs() }
    LaunchedEffect(q) {
        allPeople = false; val t = com.bucks.app.ui.social.peopleQuery(q); if (t.length < 2 || social.me == null) { people = emptyList(); return@LaunchedEffect }
        kotlinx.coroutines.delay(300)
        people = runCatching { com.bucks.app.data.BackendSafety.searchPeople(t) }.getOrDefault(emptyList())
        runCatching { social.namesFor(people.map { it.id }) }
    }
    // Pages, products and spaces from search_listings (pages within 50 km or that ship; matched_item / matched_price for products).
    var hits by remember { mutableStateOf<List<SearchHit>>(emptyList()) }
    // Phase 1b (D3/D4, switch app_search_v2): search_v2 splits pages that ship to me from local ones (shown last, as their own group),
    // and "Open now" keeps pages switched on. Off, or if search_v2 fails, today's search_listings with no split.
    val v2On = com.bucks.app.data.Features.has(com.bucks.app.data.Features.SEARCH_V2)
    var openNow by rememberSaveable { mutableStateOf(false) }
    var ships by remember { mutableStateOf<List<SearchHit>>(emptyList()) }
    var queryId by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(q, openNow, v2On) {
        hits = emptyList(); ships = emptyList(); queryId = null; val t = q.trim(); if (t.length < 2 || !social.enabled) return@LaunchedEffect
        kotlinx.coroutines.delay(350)
        val started = System.currentTimeMillis()
        val v2 = if (v2On) runCatching { com.bucks.app.data.Phase1b.searchV2(t, near, radiusM = 50_000, openNow = openNow) }.getOrNull() else null
        if (v2 != null) { val rows = v2.filter { it.kind != "DRIVER" }
            hits = rows.filter { it.section != "SHIPS" }.map { it.toHit() }; ships = rows.filter { it.section == "SHIPS" }.map { it.toHit() } }
        else hits = runCatching { Backend.search(t, near, radiusM = 50_000) }.getOrDefault(emptyList()).filter { it.kind != "DRIVER" }
        // Only a search that stayed on screen for a moment is logged, so every letter of a word being typed isn't a search of its own.
        kotlinx.coroutines.delay(1_200)
        queryId = com.bucks.app.data.SearchLog.query(t, near, 50_000, hits.size + ships.size, System.currentTimeMillis() - started - 1_200, if (v2 != null) "v2" else "v1")
    }
    // Groups are ordered by their best match (owner decision 2026-12-01). search_listings returns no text score, so the score is
    // worked out here from the words: exact name 4, name starts with it 3, a word starts with it 2, contains it 1.
    val needle = q.trim().lowercase()
    fun score(text: String?): Int { val a = text?.trim()?.lowercase().orEmpty(); if (a.isEmpty() || needle.isEmpty()) return 0
        return when { a == needle -> 4; a.startsWith(needle) -> 3; a.split(' ', ',', '-', '/').any { it.startsWith(needle) } -> 2; a.contains(needle) -> 1; else -> 0 } }
    val products = hits.filter { it.matchedItem != null }
    val businesses = hits.filter { it.kind == "BUSINESS" }; val skills = hits.filter { it.kind == "SKILL" }; val spaces = hits.filter { it.kind == "ASSET" }
    val shownPlaces = if (q.trim().length >= 3) places else emptyList()
    val groups = listOf("products" to products.maxOfOrNull { score(it.matchedItem) }, "businesses" to businesses.maxOfOrNull { score(it.title) }, "skills" to skills.maxOfOrNull { score(it.title) },
        "spaces" to spaces.maxOfOrNull { score(it.title) }, "people" to people.maxOfOrNull { score(it.name) }, "places" to shownPlaces.maxOfOrNull { score(it.name) })
        .mapNotNull { (k, sc) -> sc?.let { k to it } }.sortedByDescending { it.second }.map { it.first }
    fun openHit(h: SearchHit) {
        com.bucks.app.data.SearchLog.open(queryId, h.id, (hits + ships).indexOfFirst { it.id == h.id }.coerceAtLeast(0))
        vm.open(com.bucks.app.ui.nav.Routes.listing(h.id))
    }
    @Composable fun cardRow(list: List<SearchHit>, product: Boolean) = Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = Gutter), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        list.take(10).forEach { h -> SearchHitCard(h, product) { openHit(h) } } }
    fun syncState(h: com.bucks.app.data.PersonHit) = when { h.synced || social.synced.any { it.id == h.id } -> "SYNCED"; social.incoming.any { it.id == h.id } -> "INCOMING"; sent[h.id] == true -> "SENT"; else -> "NONE" }
    @Composable fun head(text: String) { if (headed) Text(text.uppercase(), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(start = Gutter, end = Gutter, top = 18.dp, bottom = 4.dp).semantics { heading() }) }
    val placeIcon: @Composable () -> Unit = { Box(Modifier.size(40.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceVariant), contentAlignment = Alignment.Center) { Icon(Icons.Outlined.Place, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurface) } }
    // People, places, products, shops and services matching [q].
    Column {
      if (v2On && q.trim().length >= 2) Row(Modifier.padding(horizontal = Gutter).padding(top = 10.dp)) { Chip(stringResource(R.string.gl_open_now), selected = openNow, icon = Icons.Outlined.Schedule) { openNow = !openNow } }
      groups.forEach { g -> when (g) {
        "products" -> { head(stringResource(R.string.gl_search_products)); cardRow(products, product = true) }
        "businesses" -> { head(stringResource(R.string.gl_search_businesses)); cardRow(businesses, product = false) }
        "skills" -> { head(stringResource(R.string.gl_search_skills)); cardRow(skills, product = false) }
        "spaces" -> { head(stringResource(R.string.gl_svc_spaces)); cardRow(spaces, product = false) }
        "places" -> {
            head(stringResource(R.string.gl_search_places))
            shownPlaces.forEach { h -> ListRow(h.name, h.detail, leading = placeIcon, trailing = { Muted(stringResource(R.string.g3_home_directions)) }, onClick = { com.bucks.app.ui.screens.MapsPick.place = h; onPlacePicked() }) }
        }
        else -> if (people.isNotEmpty()) {
            head(stringResource(R.string.r1_people))
            Column(Modifier.padding(horizontal = if (headed) Gutter else 0.dp)) {
                (if (allPeople) people else people.take(3)).forEachIndexed { i, h ->
                    com.bucks.app.ui.social.PersonResultCard(vm, h, syncState(h), Modifier.padding(bottom = 8.dp).enterStagger(minOf(i, 6)), onOpen = { com.bucks.app.data.Analytics.log(com.bucks.app.data.Analytics.PEOPLE_RESULT_TAP); openPerson(h.id) },
                        onSync = { if (syncState(h) == "INCOMING") social.acceptSync(h.id) else { sent[h.id] = true; social.syncWith(h.id, h.name) } },
                        onMessage = { social.openDirect(h.id) { vm.open(com.bucks.app.ui.nav.Routes.chat(it)) } })
                }
                if (!allPeople && people.size > 3) TextButton({ allPeople = true }) { Text(pluralStringResource(R.plurals.r1_more_people, people.size - 3, people.size - 3)) }
            }
        }
      } }
      // D3: pages that ship to me come after everything local, as their own group.
      if (ships.isNotEmpty()) { head(stringResource(R.string.gl_ships_to_you)); cardRow(ships, product = false) }
        if (q.trim().length >= 3) {
            head(stringResource(R.string.gl_search_on_bucks))
            ListRow(stringResource(R.string.g3_home_search_all, q.trim()), null, leading = { Box(Modifier.size(40.dp).clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceVariant), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Search, null, Modifier.size(18.dp)) } }, onClick = { onSearchAll(q.trim()) })
        }
    }
}

/**
 * One search result card (Search board). A product card shows the matched item, its page and its price; the item's own ↑ % would
 * need one product_ratings_summary call per page, so it is not shown here. A page card shows its "↑ N% · votes" from trust_up/down.
 */
@Composable
private fun SearchHitCard(h: SearchHit, product: Boolean, onOpen: () -> Unit) {
    val shape = RoundedCornerShape(20.dp); val ink = MaterialTheme.colorScheme.onSurface
    val where = listOfNotNull(if (product) h.title else h.category.ifBlank { null }, h.distanceM.takeIf { it > 0 }?.let { com.bucks.app.ui.formatDistance(it) }).joinToString(" · ")
    val total = h.trustUp + h.trustDown
    Column(Modifier.width(if (product) 160.dp else 220.dp).clip(shape).background(MaterialTheme.colorScheme.surface).border(1.dp, MaterialTheme.colorScheme.outline, shape)
        .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onOpen).padding(12.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        if (!product) Row(verticalAlignment = Alignment.CenterVertically) {
            Avatar(initials(h.title.ifBlank { "?" }), size = 40, photoUrl = Backend.listingPhoto(h.photoUrl))
            Column(Modifier.padding(start = 10.dp)) {
                Text(h.title, style = MaterialTheme.typography.titleSmall.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.ExtraBold), maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                if (where.isNotBlank()) Text(where, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1) }
        } else {
            Text(h.matchedItem.orEmpty(), style = MaterialTheme.typography.titleSmall.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.ExtraBold), maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            Text(where, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2)
            h.matchedPrice?.takeIf { it > 0 }?.let { Text(Money.format(it), style = MaterialTheme.typography.titleSmall.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.ExtraBold)) }
        }
        if (!product && total > 0) Text("↑ " + stringResource(R.string.gl_rec_pct_votes, h.trustUp * 100 / total, total), style = MaterialTheme.typography.labelMedium.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Bold), color = ink, modifier = Modifier.padding(top = 4.dp))
    }
}

/** The search field: Thick-glass white with an ink ring while it has focus (Search board). */
@Composable
private fun SearchField(q: String, onChange: (String) -> Unit, hint: String, onSubmit: () -> Unit, modifier: Modifier = Modifier, focus: androidx.compose.ui.focus.FocusRequester? = null) {
    val focusMgr = LocalFocusManager.current
    val kbCtrl = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    Row(modifier.fillMaxWidth().heightIn(min = 52.dp).clip(RoundedCornerShape(26.dp)).background(MaterialTheme.colorScheme.surface)
        .border(2.dp, MaterialTheme.colorScheme.onSurface, RoundedCornerShape(26.dp)).padding(start = 16.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Search, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface); Spacer(Modifier.width(10.dp))
        BasicTextField(q, onChange, Modifier.weight(1f).padding(vertical = 12.dp).then(if (focus != null) Modifier.focusRequester(focus) else Modifier).semantics { contentDescription = hint },
            singleLine = true, textStyle = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface),
            cursorBrush = SolidColor(MaterialTheme.colorScheme.onSurface),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { focusMgr.clearFocus(); kbCtrl?.hide(); onSubmit() }),
            decorationBox = { inner -> Box { if (q.isEmpty()) Text(hint, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2); inner() } })
        if (q.isNotEmpty()) IconButton({ onChange("") }) { Box(Modifier.size(32.dp).clip(CircleShape).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f)), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Close, stringResource(R.string.g3_cd_clear), Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurface) } }
    }
}

/** The home search, typed into right here (wide layout's side panel). */
@Composable
fun HomeSearch(vm: BucksViewModel, hint: String, onSearchAll: (String) -> Unit, onPlace: () -> Unit) {
    var q by remember { mutableStateOf("") }
    Column(Modifier.imePadding()) {
        SearchResults(vm, q, onPlacePicked = { q = ""; onPlace() }, onSearchAll = { onSearchAll(it); q = "" }, headed = false)
        SearchField(q, { q = it }, hint, onSubmit = { submitHomeSearch(q, onSearchAll); q = "" })
    }
}

private fun submitHomeSearch(q: String, onSearchAll: (String) -> Unit) {
    val t = q.trim(); if (t.isNotEmpty()) onSearchAll(t)
}

/**
 * Search (from Home's capsule), full screen: back, the focused field, then Places, People and On Bucks.
 */
@Composable
fun HomeSearchScreen(vm: BucksViewModel, onBack: () -> Unit, onSearchAll: (String) -> Unit, onPlace: () -> Unit) {
    var q by rememberSaveable { mutableStateOf("") }
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    val focusMgr = LocalFocusManager.current
    val kbCtrl = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    val resultsScroll = rememberScrollState()
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    LaunchedEffect(resultsScroll.isScrollInProgress) { if (resultsScroll.isScrollInProgress) { focusMgr.clearFocus(); kbCtrl?.hide() } }
    val dismissAndBack: () -> Unit = { focusMgr.clearFocus(); kbCtrl?.hide(); onBack() }
    BackHandler(onBack = dismissAndBack)
    val tabBar = LocalTabBar.current
    DisposableEffect(tabBar) { tabBar.hidden = true; onDispose { tabBar.hidden = false } }
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).navigationBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            GlassBackButton(dismissAndBack)
            SearchField(q, { q = it }, stringResource(R.string.gl_search_hint), onSubmit = { focusMgr.clearFocus(); kbCtrl?.hide(); submitHomeSearch(q, onSearchAll) }, Modifier.weight(1f), focus)
        }
        Column(Modifier.weight(1f).verticalScroll(resultsScroll).padding(bottom = 24.dp)) {
            if (q.trim().length < 3) Muted(stringResource(R.string.gl_search_empty), Modifier.padding(horizontal = Gutter, vertical = 16.dp))
            SearchResults(vm, q, onPlacePicked = { focusMgr.clearFocus(); kbCtrl?.hide(); onPlace() }, onSearchAll = { focusMgr.clearFocus(); kbCtrl?.hide(); onSearchAll(it) }, headed = true)
        }
    }
}

/** Home's top row (Regular glass): You Pro Hub avatar on the start, then Cart + Inbox on the end (no search bar up top). */
@Composable
private fun HomeTopBar(vm: BucksViewModel, source: GlassSource?, unread: Int, onYouHub: () -> Unit, onMessages: () -> Unit, modifier: Modifier = Modifier) {
    val s by vm.state.collectAsState()
    val hasLive = vm.myListings.pendingCount > 0 || vm.myListings.activity.any { it.ordersWaiting > 0 } || s.vehicleOnline || s.driverRide != null
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        ProHubButton(liveDot = hasLive, photoUrl = vm.social.me?.photoUrl, name = vm.social.me?.name?.ifBlank { null } ?: s.user?.name.orEmpty(), onClick = onYouHub)
        Spacer(Modifier.weight(1f))
        Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            // The cart is always here, empty or not, so shopping is one tap from Home (QA BUG-061).
            LocalCartAction.current?.let { c -> IconButton(onClick = c.open) { BadgedIcon(Icons.Outlined.ShoppingCart, pluralStringResource(R.plurals.g4_cd_cart_items, c.count, c.count), c.count, size = 23) } }
            InboxButton(unread, onMessages)
        }
    }
}

/** Pinned search entry inside the Home bottom sheet: search icon and clean search prompt. */
@Composable
private fun HomeBottomSearchPill(onSearch: () -> Unit, modifier: Modifier = Modifier) {
    val hint = stringResource(R.string.ai_home_hint)
    Surface(
        modifier.fillMaxWidth().padding(bottom = 10.dp).heightIn(min = 52.dp).clip(RoundedCornerShape(26.dp))
            .clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = hint, onClick = onSearch),
        shape = RoundedCornerShape(26.dp),
        color = MaterialTheme.colorScheme.surface,
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
    ) {
        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Search, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface)
            Spacer(Modifier.width(10.dp))
            Text(hint, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** Explains the pin colours on the maps: providers are drawn in the theme primary (only where the map shows them), online riders in status good (only where the map shows riders). */
@Composable
private fun MapLegend(modifier: Modifier = Modifier, riders: Boolean = true, shops: Boolean = true) {
    val dots: @Composable () -> Unit = { if (shops) LegendDot(MaterialTheme.colorScheme.primary, stringResource(R.string.g3_legend_shops)); if (riders) LegendDot(MaterialTheme.status.good, stringResource(R.string.g3_legend_riders)) }
    // Large text: one dot per line, so the pill is never wider than the screen and its labels never wrap letter by letter.
    if (largeText()) Surface(modifier, shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surface, shadowElevation = 2.dp) { Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) { dots() } }
    else Surface(modifier, shape = CircleShape, color = MaterialTheme.colorScheme.surface, shadowElevation = 2.dp) { Row(Modifier.padding(horizontal = 12.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) { dots() } }
}
@Composable
private fun LegendDot(color: Color, text: String) = Row(verticalAlignment = Alignment.CenterVertically) { Box(Modifier.size(8.dp).clip(CircleShape).background(color)); Spacer(Modifier.width(6.dp)); Text(text, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis) }
@Composable
private fun largeText() = LocalDensity.current.fontScale >= 1.3f
/** Legend at the start and the OSM attribution at the end, sitting on the map just above the sheet. With large text they stack, so the footer cannot squeeze the sheet off screen. */
@Composable
private fun MapFooter(modifier: Modifier = Modifier, riders: Boolean = true, shops: Boolean = true) {
    if (largeText()) Column(modifier.fillMaxWidth(), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) { if (riders || shops) MapLegend(Modifier.align(Alignment.Start), riders = riders, shops = shops); MapAttribution() }
    else Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) { if (riders || shops) MapLegend(riders = riders, shops = shops); Spacer(Modifier.weight(1f)); MapAttribution() }
}

/** Cloud builds: category chips for searching live listings (the categories shops and pros pick from when they list), not the demo seed's. */
private val CLOUD_CATEGORIES = (com.bucks.app.ui.screens.manage.BUSINESS_CATEGORIES + com.bucks.app.ui.screens.manage.SKILL_CATEGORIES).filter { it != "Other" }.distinct()

/**
 * The rider's unfinished ride, always one tap from Home: leaving a ride screen with Back (or the phone's gesture) never cancels it,
 * so this is the way back in until the trip is rated or skipped (the pay and rate screens included).
 */
@Composable
private fun ActiveRideCard(r: Ride, onReturn: () -> Unit) {
    val eta = etaText(r.etaMin)
    val detail = when (r.status) {
        RideStatus.SEARCHING -> stringResource(R.string.g3_ride_searching, r.kind.label.lowercase())
        RideStatus.NO_DRIVER -> stringResource(R.string.g3_ride_no_driver)
        RideStatus.MATCHED -> { val who = r.driver?.name?.substringBefore(' ')
            when { who != null && eta != null -> stringResource(R.string.g3_ride_named_coming_eta, who, eta); who != null -> stringResource(R.string.g3_ride_named_coming, who)
                eta != null -> stringResource(R.string.g3_ride_coming_eta, eta); else -> stringResource(R.string.g3_ride_coming) } }
        RideStatus.ARRIVED -> stringResource(R.string.g3_ride_arrived, r.pin)
        RideStatus.IN_RIDE -> stringResource(R.string.g3_ride_in_ride, r.dest.name)
        RideStatus.COMPLETED -> stringResource(R.string.g3_ride_completed, Money.format(r.fare))
        RideStatus.PAID -> stringResource(R.string.g3_ride_paid)
        RideStatus.CANCELLED -> return }
    BucksCard(Modifier.padding(bottom = 12.dp), tint = true, padding = 14) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).padding(end = 10.dp)) { Text(stringResource(R.string.g3_ride_in_progress), style = MaterialTheme.typography.titleMedium); Muted(detail) }
            SmallButton(stringResource(R.string.g3_return), onClick = onReturn)
        }
    }
}

private val HOME_VEHICLE_KW = Regex("\\b(auto|autos|rickshaw|cab|cabs|taxi|ride|bike|scooter|commute|vehicle|vehicles|tempo|van|parcel)\\b", RegexOption.IGNORE_CASE)
private val HOME_NON_RIDE_KW = Regex("\\b(repair|service|mechanic|wash|parts|showroom|tyre|puncture|spare|accessories|helmet|rental|shop|store)\\b", RegexOption.IGNORE_CASE)

private fun isRideKeyword(q: String): Boolean =
    HOME_VEHICLE_KW.containsMatchIn(q) && !HOME_NON_RIDE_KW.containsMatchIn(q)

private fun inferredVehicleKind(q: String): VehicleKind? {
    val l = q.lowercase()
    return when {
        l.contains("auto") || l.contains("rickshaw") -> VehicleKind.AUTO
        l.contains("cab") || l.contains("taxi") -> VehicleKind.CAB
        l.contains("bike") || l.contains("scooter") || l.contains("parcel") -> VehicleKind.BIKE
        else -> null
    }
}

/** Keeps persistent map badges spatially separated so nearby pins never stack unreadable boxes. */
internal fun shouldShowSpacedBadge(
    pt: LatLng,
    badgedPts: MutableList<LatLng>,
    mePt: LatLng,
    maxBadges: Int,
    minGapKm: Double,
    minFromMeKm: Double = 0.22
): Boolean {
    if (badgedPts.size >= maxBadges) return false
    if (minFromMeKm > 0.0 && Geo.distanceKm(pt, mePt) < minFromMeKm) return false
    if (badgedPts.any { Geo.distanceKm(it, pt) < minGapKm }) return false
    badgedPts.add(pt)
    return true
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun HomeScreen(
    vm: BucksViewModel,
    onMenu: () -> Unit,
    onMessages: () -> Unit,
    onSearch: () -> Unit,
    onRide: () -> Unit,
    onQuery: (String) -> Unit,
    onServices: () -> Unit,
    onProCreate: () -> Unit,
    onEarnings: () -> Unit,
    onListings: () -> Unit,
    onChatWith: (String, String) -> Unit,
    onCall: (String, String) -> Unit = { _, _ -> },
    onPlace: () -> Unit = {},
    onReturnToRide: () -> Unit = {},
    onListing: (String) -> Unit = {},
    onPost: () -> Unit = {},
    onYouHub: () -> Unit = onMenu,
) {
    val s by vm.state.collectAsState()
    val chats by vm.repo.chats.collectAsState()
    val drivers by vm.repo.drivers.collectAsState()
    val me = vm.social.me
    val ctx = LocalContext.current
    val name = me?.name?.ifBlank { null } ?: s.user?.name.orEmpty()
    val unread = vm.unreadCount(chats)
    val locFixer = rememberLocationFixer(vm)
    var hasLocPermission by remember { mutableStateOf(Here.hasPermission(ctx)) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { hasLocPermission = Here.hasPermission(ctx) }
    var nudgeOpen by rememberSaveable { mutableStateOf(true) }
    // QA BUG-079 follow-up: "Book ride" follows which ride services are open here, like the Auto and Cab tiles on Services. With
    // neither open it shows a padlock and opens the lock sheet (Notify me, List it); with only one open it books that one.
    var rideLock by remember { mutableStateOf<String?>(null) }
    val rideLocKey = s.me?.let { (it.lat * 200).toInt() to (it.lng * 200).toInt() }
    LaunchedEffect(rideLocKey) { if (s.me != null && vm.social.enabled) vm.services.refresh() }
    fun rideClosed(key: String) = vm.social.enabled && ServiceGate.closed(vm.services.state(key), vm.services.loaded)
    val rideGate = ServiceGate.ride(if (s.rideKind == VehicleKind.CAB) "TAXI" else "AUTO", autoClosed = rideClosed("AUTO"), cabClosed = rideClosed("TAXI"))
    rideLock?.let { key -> serviceDef(key)?.let { def ->
        ServiceLockSheet(vm, def, vm.services.state(key), onDismiss = { rideLock = null },
            onList = { rideLock = null; vm.open(com.bucks.app.ui.nav.Routes.MY_VEHICLES) },
            onRecommend = { rideLock = null; vm.open(com.bucks.app.ui.nav.Routes.RECOMMEND_SCAN) })
    } }
    val hostActivity = ctx.findActivity()
    BackHandler(enabled = hostActivity != null && (s.vehicleOnline || s.driverRide != null)) { hostActivity?.moveTaskToBack(true) }

    // Active vehicle delivery takes over Home once accepted (3 km ring card sits globally in BucksAppUi).
    if (s.driverRide != null && s.driverRide?.status != DriverRideStatus.RINGING) {
        DriverTripScreen(vm, onChatWith, onCall)
        return
    }

    // Poll online drivers while Home's map is visible.
    DisposableEffect(Unit) { vm.dispatch.mapShown(); onDispose { vm.dispatch.mapHidden() } }

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        if (vm.dispatch.enabled && s.user != null) vm.dispatch.reloadVehicles()
        if (vm.social.me != null) { vm.myListings.refresh(); vm.commerce.refreshMyOrders(quiet = true) }
    }
    LaunchedEffect(vm.social.me?.id) {
        if (vm.social.me != null) {
            vm.myListings.refresh()
            while (true) {
                vm.commerce.refreshMyOrders(quiet = true)
                kotlinx.coroutines.delay(20_000)
            }
        }
    }

    val cmds = remember { MapCommands() }
    val scope = rememberCoroutineScope()
    var locating by remember { mutableStateOf(false) }
    var mapCenter by remember { mutableStateOf(s.me ?: vm.mePos) }
    var searchCenter by remember { mutableStateOf(s.me ?: vm.mePos) }
    var fetchTick by remember { mutableIntStateOf(0) }
    var loadingMap by remember { mutableStateOf(false) }
    var mapHits by remember { mutableStateOf<List<SearchHit>>(emptyList()) }
    var mapPoints by remember { mutableStateOf<Map<String, LatLng>>(emptyMap()) }
    // Every page on Bucks, wherever it is (map_overview.sql). Home opens framed on them; it moves to me only when I tap My location.
    var overview by remember { mutableStateOf<List<MapSpot>>(emptyList()) }
    var overviewDone by remember { mutableStateOf(false) }
    var userMoved by remember { mutableStateOf(false) }
    var liveVehicles by remember { mutableStateOf<List<RideOption>>(emptyList()) }
    var selectedListing by remember { mutableStateOf<SearchHit?>(null) }
    var selectedVehicle by remember { mutableStateOf<RideOption?>(null) }
    var showAddresses by remember { mutableStateOf(false) }
    var showOnline by remember { mutableStateOf(false) }
    var showActivity by remember { mutableStateOf(false) }
    var assistantOpen by rememberSaveable { mutableStateOf(false) }
    var assistantStartVoice by rememberSaveable { mutableStateOf(false) }
    val handsFreeOn = HandsFreePrefs.isEnabled(ctx)
    BackHandler(enabled = assistantOpen) { assistantOpen = false; assistantStartVoice = false }
    var keyword by rememberSaveable { mutableStateOf("") }
    var keywordHits by remember { mutableStateOf<List<SearchHit>>(emptyList()) }
    var keywordPoints by remember { mutableStateOf<Map<String, LatLng>>(emptyMap()) }
    var keywordVehicles by remember { mutableStateOf<List<RideOption>>(emptyList()) }
    var searchingKeyword by remember { mutableStateOf(false) }
    val trimmedKw = keyword.trim()
    val keywordActive = trimmedKw.length >= 2
    val isVehicleKw = keywordActive && isRideKeyword(trimmedKw)
    val wantedVehicleKind = if (isVehicleKw) inferredVehicleKind(trimmedKw) else null
    val focusMgr = LocalFocusManager.current

    // Keep searchCenter synced once first real GPS fix arrives. The camera follows only when there is no overview to show.
    LaunchedEffect(s.me != null) {
        val fix = s.me ?: return@LaunchedEffect
        if (Geo.distanceKm(searchCenter, fix) > 10.0) {
            searchCenter = fix
            fetchTick++
            if (overviewDone && overview.isEmpty() && !userMoved) { mapCenter = fix; cmds.moveTo(fix, 14.5) }
        }
    }

    // The overview: frame every page once as Home opens. Without one (demo, offline, an older server) the map centres on me as before.
    LaunchedEffect(vm.social.enabled) {
        val spots = if (vm.social.enabled) runCatching { Backend.mapOverview() }.getOrDefault(emptyList()) else emptyList()
        overview = spots
        overviewDone = true
        if (userMoved) return@LaunchedEffect
        val frame = overviewFrame(spots.map { it.at })
        if (frame.isNotEmpty()) cmds.fitPoints(frame, maxZoom = 14.0) else cmds.centre(s.me ?: vm.mePos, 14.2)
    }

    // Fetch ambient businesses, services & live online vehicles around searchCenter.
    LaunchedEffect(searchCenter, fetchTick, vm.social.enabled) {
        if (!vm.social.enabled) return@LaunchedEffect
        loadingMap = true
        runCatching {
            val hits = Backend.search("", searchCenter, radiusM = 15_000).filter { it.kind != "DRIVER" }
            val pts = Backend.listingPoints(hits.take(40).map { it.id })
            mapHits = hits
            mapPoints = pts
        }
        runCatching { liveVehicles = Backend.rideOptions(searchCenter, null) }
        loadingMap = false
    }

    // Fetch live keyword matches + matching vehicle options when user types a keyword or taps a quick chip.
    LaunchedEffect(trimmedKw, searchCenter, fetchTick, vm.social.enabled) {
        if (trimmedKw.length < 2 || !vm.social.enabled) {
            keywordHits = emptyList()
            keywordPoints = emptyMap()
            keywordVehicles = emptyList()
            searchingKeyword = false
            return@LaunchedEffect
        }
        searchingKeyword = true
        kotlinx.coroutines.delay(280)
        val hits = runCatching {
            Backend.search(trimmedKw, searchCenter, radiusM = 15_000).filter { it.kind != "DRIVER" }
        }.getOrDefault(emptyList())
        val pts = runCatching { Backend.listingPoints(hits.take(30).map { it.id }) }.getOrDefault(emptyMap())
        val opts = if (isRideKeyword(trimmedKw)) {
            runCatching { Backend.rideOptions(searchCenter, inferredVehicleKind(trimmedKw)) }.getOrDefault(emptyList())
        } else emptyList()
        keywordHits = hits
        keywordPoints = pts
        keywordVehicles = opts
        searchingKeyword = false
        val nearbyPts = hits.take(15).mapNotNull { pts[it.id] }.filter { Geo.distanceKm(searchCenter, it) <= 20.0 }
        val fitTargets = nearbyPts.ifEmpty { hits.take(1).mapNotNull { pts[it.id] } }.toMutableList()
        if (fitTargets.isNotEmpty()) {
            val cur = s.me
            if (cur != null && Geo.distanceKm(searchCenter, cur) <= 20.0 && fitTargets.any { Geo.distanceKm(cur, it) <= 20.0 }) {
                fitTargets.add(cur)
            }
            cmds.fitPoints(fitTargets, maxZoom = 15.5)
        }
    }

    fun locate() {
        val ok = androidx.core.content.ContextCompat.checkSelfPermission(ctx, android.Manifest.permission.ACCESS_FINE_LOCATION) == android.content.pm.PackageManager.PERMISSION_GRANTED ||
            androidx.core.content.ContextCompat.checkSelfPermission(ctx, android.Manifest.permission.ACCESS_COARSE_LOCATION) == android.content.pm.PackageManager.PERMISSION_GRANTED
        if (!ok) { locFixer.turnOn(); return }
        locating = true
        scope.launch {
            val fix = Here.fresh(ctx)
            locating = false
            if (fix != null) {
                vm.onLocation(fix.at, fix.mocked, fix.accuracyM)
                searchCenter = fix.at
                mapCenter = fix.at
                cmds.moveTo(fix.at, 15.0)
                fetchTick++
            } else {
                vm.toast(Str.get(R.string.g8_no_fix))
            }
        }
    }

    val onlineGreen = Color(0xFF16A34A)
    val serviceIndigo = Color(0xFF4F46E5)
    val vehicleAmber = Color(0xFFD97706)
    val offlineSlate = Color(0xFF94A3B8)

    val mePt = s.me ?: vm.mePos
    val meColor = MeColor
    val pins = remember(
        mePt, mapHits, mapPoints, overview, keywordActive, keywordHits, keywordPoints, isVehicleKw,
        wantedVehicleKind, keywordVehicles, drivers, liveVehicles, selectedListing, selectedVehicle, meColor
    ) {
        buildList {
            add(pinAt(mePt, "You", meColor, big = true))
            val badged = mutableListOf<LatLng>()
            if (keywordActive) {
                // Keyword Showcase Mode: show ONLY keyword matches with up to 5 well-spaced labels.
                keywordHits.sortedByDescending { it.online }.take(25).forEach { h ->
                    val pt = keywordPoints[h.id] ?: mapPoints[h.id] ?: return@forEach
                    val isSel = selectedListing?.id == h.id
                    val color = when {
                        h.online && h.kind == "SKILL" -> serviceIndigo
                        h.online -> onlineGreen
                        else -> offlineSlate
                    }
                    val richLabel = if (h.matchedItem != null && (h.matchedPrice ?: 0) > 0) {
                        "${h.matchedItem!!.take(10)} · ₹${h.matchedPrice}"
                    } else h.title.take(14)
                    val badge = if (isSel || shouldShowSpacedBadge(pt, badged, mePt, maxBadges = 8, minGapKm = 0.14, minFromMeKm = 0.0)) richLabel else null
                    add(MapPin(0f, 0f, h.title, color, big = false, at = pt, id = "l:${h.id}", badge = badge, selected = isSel, avatar = true, photoUrl = listingPhotoUrl(h.photoUrl)))
                }
                if (isVehicleKw) {
                    val matchedDrivers = drivers.filter { it.online && (wantedVehicleKind == null || it.vehicle == wantedVehicleKind) }
                    matchedDrivers.take(15).forEachIndexed { idx, d ->
                        val opt = keywordVehicles.filter { it.vehicle == d.vehicle }.getOrNull(idx)
                            ?: liveVehicles.filter { it.vehicle == d.vehicle }.getOrNull(idx)
                        val isSel = selectedVehicle != null && selectedVehicle?.pick == opt?.pick
                        val vLabel = "${d.vehicle.label} · ₹${opt?.base ?: 20}+${opt?.perKm ?: d.vehicle.farePerKm}"
                        val badge = if (isSel || shouldShowSpacedBadge(d.pos, badged, mePt, maxBadges = 8, minGapKm = 0.14, minFromMeKm = 0.0)) vLabel else null
                        val id = opt?.let { "v:${it.pick}" } ?: "d:${d.id}"
                        add(MapPin(0f, 0f, d.vehicle.label, vehicleAmber, big = false, at = d.pos, id = id, badge = badge, selected = isSel))
                    }
                }
            } else {
                // Ambient Browse Mode: clean dots + max 3 spatially spaced highlight badges (+ selected pin).
                mapHits.sortedByDescending { it.online }.take(25).forEach { h ->
                    val pt = mapPoints[h.id] ?: return@forEach
                    val isSel = selectedListing?.id == h.id
                    val color = when {
                        h.online && h.kind == "SKILL" -> serviceIndigo
                        h.online -> onlineGreen
                        else -> offlineSlate
                    }
                    val showHighlight = isSel || (h.online && shouldShowSpacedBadge(pt, badged, mePt, maxBadges = 3, minGapKm = 0.45))
                    val badge = if (showHighlight) h.title.take(14) else null
                    add(MapPin(0f, 0f, h.title, color, big = false, at = pt, id = "l:${h.id}", badge = badge, selected = isSel, avatar = true, photoUrl = listingPhotoUrl(h.photoUrl)))
                }
                // Then every other page on Bucks, so the overview shows them all; only the chosen one gets a label.
                val shown = mapHits.sortedByDescending { it.online }.take(25).filter { mapPoints[it.id] != null }.mapTo(HashSet()) { it.id }
                overview.filter { it.id !in shown }.take(300).forEach { o ->
                    val isSel = selectedListing?.id == o.id
                    val color = when {
                        o.online && o.kind == "SKILL" -> serviceIndigo
                        o.online -> onlineGreen
                        else -> offlineSlate
                    }
                    add(MapPin(0f, 0f, o.title, color, big = false, at = o.at, id = "l:${o.id}", badge = if (isSel) o.title.take(14) else null, selected = isSel, avatar = true, photoUrl = listingPhotoUrl(o.photoUrl)))
                }
                drivers.filter { it.online }.take(15).forEachIndexed { idx, d ->
                    val opt = liveVehicles.getOrNull(idx)
                    val isSel = selectedVehicle != null && selectedVehicle?.pick == opt?.pick
                    val badge = if (isSel) "${d.vehicle.label} · ₹${opt?.base ?: 20}+${opt?.perKm ?: d.vehicle.farePerKm}" else null
                    val id = opt?.let { "v:${it.pick}" } ?: "d:${d.id}"
                    add(MapPin(0f, 0f, d.vehicle.label, vehicleAmber, big = false, at = d.pos, id = id, badge = badge, selected = isSel))
                }
            }
        }
    }

    val activity = activityItems(vm)
    val cart = LocalCartAction.current
    val cartItems = cart?.count ?: 0
    val locality = areaOf(s.hereLabel) ?: me?.area?.substringBefore(',')?.ifBlank { null } ?: "Set location"
    val localityWithPin = s.herePincode?.let { "$locality · $it" } ?: locality
    val accuracyCircle = s.me?.let { me -> s.hereAccuracyM?.takeIf { it in 15f..500f }?.let { me to it.toDouble() } }
    val tabBarPadding = if (windowWidth() == Width.COMPACT) 96.dp else 20.dp
    val pannedFar = Geo.distanceKm(mapCenter, searchCenter) > 0.45

    Box(Modifier.fillMaxSize()) {
        // 1. Full-scale interactive live map highlighting online businesses, services & vehicles
        BucksMap(
            modifier = Modifier.fillMaxSize(),
            pins = pins,
            // Starts zoomed out; the overview (or my position, without one) is framed as soon as it is known.
            zoom = 5.5,
            circle = accuracyCircle,
            commands = cmds,
            followMe = false,
            onCenter = { mapCenter = it },
            onUserMove = { userMoved = true },
            onMyLocation = ::locate,
            locating = locating,
            controlsAlignment = Alignment.TopEnd,
            // Full map button lives cleanly in the right-hand map stack (replacing the removed top pill strip).
            controlsPadding = PaddingValues(top = 126.dp, end = 14.dp),
            onPinTap = { p ->
                val id = p.id ?: return@BucksMap
                when {
                    id.startsWith("l:") -> {
                        val lid = id.removePrefix("l:")
                        selectedVehicle = null
                        selectedListing = keywordHits.firstOrNull { it.id == lid } ?: mapHits.firstOrNull { it.id == lid } ?: overview.firstOrNull { it.id == lid }?.hit()
                    }
                    id.startsWith("v:") -> {
                        val pick = id.removePrefix("v:")
                        selectedListing = null
                        selectedVehicle = keywordVehicles.firstOrNull { it.pick == pick } ?: liveVehicles.firstOrNull { it.pick == pick }
                    }
                }
            }
        )

        // Floating Full-map button above BucksMap zoom/location controls (no top chip clutter).
        Surface(
            shape = CircleShape,
            shadowElevation = 4.dp,
            color = MaterialTheme.colorScheme.surface,
            modifier = Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(top = 74.dp, end = 14.dp)
                .size(44.dp).clip(CircleShape).clickable {
                    MapsPick.place = null
                    MapsPick.routeCtx = null
                    onPlace()
                }
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.OpenInFull, stringResource(R.string.hmap_full_map), Modifier.size(19.dp), tint = MaterialTheme.colorScheme.onSurface)
            }
        }

        // 2. Clean floating Top Header (filter pills removed for a calm map-first view)
        Column(
            Modifier.align(Alignment.TopCenter).fillMaxWidth().statusBarsPadding().padding(horizontal = Gutter, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val hasLivePro = vm.myListings.pendingCount > 0 || vm.myListings.activity.any { it.ordersWaiting > 0 } || s.vehicleOnline || s.driverRide != null
                ProHubButton(liveDot = hasLivePro, photoUrl = vm.social.me?.photoUrl, name = vm.social.me?.name?.ifBlank { null } ?: s.user?.name.orEmpty(), onClick = onYouHub, modifier = Modifier.tourTarget(TourTargets.HUB))
                Surface(
                    shape = CircleShape,
                    shadowElevation = 4.dp,
                    color = MaterialTheme.colorScheme.surface,
                    modifier = Modifier.weight(1f).heightIn(min = 42.dp).clip(CircleShape).clickable {
                        if (s.me == null) locFixer.turnOn() else showAddresses = true
                    }
                ) {
                    Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.LocationOn, null, Modifier.size(16.dp), tint = MaterialTheme.accent.colour)
                        Spacer(Modifier.width(6.dp))
                        Text(localityWithPin, style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                        Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                Row(Modifier.heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
                    cart?.let { c ->
                        IconButton(onClick = c.open) {
                            BadgedIcon(Icons.Outlined.ShoppingCart, pluralStringResource(R.plurals.g4_cd_cart_items, c.count, c.count), c.count, size = 22)
                        }
                    }
                    InboxButton(unread, onMessages)
                }
            }

            // Location off: one slim line to turn it on (pilot feedback 30). Gone as soon as the permission is there.
            if (!hasLocPermission) {
                Surface(shape = CircleShape, shadowElevation = 4.dp, color = MaterialTheme.colorScheme.surface, modifier = Modifier.fillMaxWidth()) {
                    Row(Modifier.padding(start = 14.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.LocationOff, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(stringResource(R.string.fr_location_banner), style = MaterialTheme.typography.bodySmall, maxLines = 2,
                            modifier = Modifier.weight(1f).padding(horizontal = 8.dp))
                        TextButton({ locFixer.turnOn() }) { Text(stringResource(R.string.fr_turn_on)) }
                    }
                }
            }
            if ((pannedFar && userMoved) || loadingMap) {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    Surface(
                        shape = CircleShape,
                        shadowElevation = 6.dp,
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.clip(CircleShape).clickable(enabled = !loadingMap) {
                            searchCenter = mapCenter
                            fetchTick++
                        }
                    ) {
                        Row(Modifier.padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            if (loadingMap) CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.surface)
                            else Icon(Icons.Rounded.Search, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.surface)
                            Text(stringResource(R.string.hmap_search_area), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.surface)
                        }
                    }
                }
            }
        }

        // 3. Docked Bottom Controls: Preview / Keyword Showcase Carousel + Editable Search Bar
        Column(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().navigationBarsPadding()
                .padding(horizontal = Gutter).padding(bottom = tabBarPadding),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            // The nudge (pilot feedback 26): only when it is this launch's one prompt (FirstRun.kt).
            if (nudgeOpen && LaunchPrompt.current == FirstRun.Prompt.NUDGE) {
                Surface(shape = MaterialTheme.shapes.large, shadowElevation = 6.dp, color = MaterialTheme.colorScheme.surface, modifier = Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(start = 16.dp, end = 8.dp, top = 14.dp, bottom = 6.dp)) {
                        Text(stringResource(R.string.fr_nudge_body), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(end = 8.dp))
                        Row(Modifier.fillMaxWidth().padding(top = 4.dp), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
                            TextButton({ nudgeOpen = false; Prefs.nudgeDismissals = Prefs.nudgeDismissals + 1 }) { Text(stringResource(R.string.fr_not_now)) }
                            TextButton({ nudgeOpen = false; vm.open(com.bucks.app.ui.nav.Routes.VEHICLE_FORM) }) { Text(stringResource(R.string.fr_nudge_vehicle)) }
                            TextButton({ nudgeOpen = false; vm.open(com.bucks.app.ui.nav.Routes.MY_LISTINGS) }) { Text(stringResource(R.string.fr_nudge_page)) }
                        }
                    }
                }
            }
            if (activity.isNotEmpty() || (cartItems > 0 && cart != null)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (activity.isNotEmpty()) {
                        ActivityFab(activity) { if (activity.size == 1) vm.open(activity[0].route) else showActivity = true }
                    }
                    Spacer(Modifier.weight(1f))
                    if (cartItems > 0 && cart != null) {
                        V1CartPill(cartItems, vm.commerce.subtotal, cart.open)
                    }
                }
            }

            // Tapped Listing Pin Preview Card (shown outside keyword carousel or when user taps a specific pin without showcase conflict)
            if (!keywordActive) {
                selectedListing?.let { h ->
                    val pt = mapPoints[h.id]
                    BucksCard(padding = 12) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Avatar(initials(h.title.ifBlank { "?" }), size = 40, photoUrl = Backend.listingPhoto(h.photoUrl))
                            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                                Text(h.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                val dist = h.distanceM.takeIf { it > 0 }?.let { com.bucks.app.ui.formatDistance(it) }.orEmpty()
                                Muted(listOfNotNull(h.category.ifBlank { null }, dist.ifBlank { null }).joinToString(" · "), maxLines = 1)
                            }
                            if (h.online) PillGood(stringResource(R.string.hmap_online_pill)) else PillGrey(stringResource(R.string.hmap_offline_pill))
                            IconButton(onClick = { selectedListing = null }, Modifier.size(30.dp)) {
                                Icon(Icons.Rounded.Close, null, Modifier.size(16.dp))
                            }
                        }
                        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            SmallButton(stringResource(R.string.hmap_open)) { onListing(h.id) }
                            pt?.let { dest ->
                                SmallButton(stringResource(R.string.hmap_route), tonal = true) {
                                    MapsPick.place = MapServices.PlaceHit(h.title, h.area, dest)
                                    MapsPick.routeCtx = null
                                    MapsPick.autoStart = false
                                    onPlace()
                                }
                            }
                        }
                    }
                }

                // Tapped Vehicle Pin Preview Card
                selectedVehicle?.let { o ->
                    BucksCard(padding = 12) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Icon(o.vehicle.icon, null, Modifier.size(24.dp), tint = MaterialTheme.colorScheme.primary)
                            Column(Modifier.weight(1f)) {
                                Text("${o.model.ifBlank { o.vehicle.label }} · ${o.plate}", style = MaterialTheme.typography.titleSmall, maxLines = 1)
                                Muted("${o.minutesAway} min · ${o.distanceText} · ₹${o.base} + ₹${o.perKm}/km")
                            }
                            SmallButton(stringResource(R.string.hmap_book)) {
                                vm.setRideKind(o.vehicle)
                                vm.dispatch.selectOnly(o.pick)
                                selectedVehicle = null
                                onRide()
                            }
                            IconButton(onClick = { selectedVehicle = null }, Modifier.size(28.dp)) {
                                Icon(Icons.Rounded.Close, null, Modifier.size(16.dp))
                            }
                        }
                    }
                }
            }

            // Keyword Showcase Carousel (syncs matched shops, products & live vehicles with the map)
            if (keywordActive) {
                Surface(
                    shape = RoundedCornerShape(22.dp),
                    shadowElevation = 6.dp,
                    color = MaterialTheme.colorScheme.surface.copy(alpha = 0.97f),
                    border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
                ) {
                    Column(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                            if (searchingKeyword) {
                                CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp)
                                Spacer(Modifier.width(8.dp))
                            }
                            val totalMatches = keywordHits.size + keywordVehicles.size
                            Text(
                                if (searchingKeyword) "Searching “$trimmedKw”…"
                                else "$totalMatches match${if (totalMatches == 1) "" else "es"} for “$trimmedKw”",
                                style = MaterialTheme.typography.labelLarge,
                                modifier = Modifier.weight(1f)
                            )
                            Text(
                                "All results",
                                style = MaterialTheme.typography.labelLarge,
                                color = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.clip(CircleShape).clickable {
                                    focusMgr.clearFocus()
                                    Prefs.recordSearch(trimmedKw)
                                    onQuery(trimmedKw)
                                }.padding(horizontal = 8.dp, vertical = 4.dp)
                            )
                            Text(
                                stringResource(R.string.hc_clear),
                                style = MaterialTheme.typography.labelLarge,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.clip(CircleShape).clickable {
                                    keyword = ""
                                    selectedListing = null
                                    selectedVehicle = null
                                    focusMgr.clearFocus()
                                }.padding(horizontal = 8.dp, vertical = 4.dp)
                            )
                        }

                        if (!searchingKeyword && keywordHits.isEmpty() && keywordVehicles.isEmpty()) {
                            Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                                Muted("No nearby pins matched “$trimmedKw”.", Modifier.weight(1f))
                                SmallButton("Search 50 km", tonal = true) {
                                    focusMgr.clearFocus()
                                    Prefs.recordSearch(trimmedKw)
                                    onQuery(trimmedKw)
                                }
                            }
                        } else {
                            LazyRow(contentPadding = PaddingValues(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                items(keywordVehicles, key = { "v-${it.pick}" }) { o ->
                                    val isSel = selectedVehicle?.pick == o.pick
                                    Surface(
                                        Modifier.width(236.dp).clip(RoundedCornerShape(18.dp)).clickable {
                                            selectedListing = null
                                            selectedVehicle = o
                                        },
                                        shape = RoundedCornerShape(18.dp),
                                        color = if (isSel) MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.45f) else MaterialTheme.colorScheme.surfaceContainer,
                                        border = androidx.compose.foundation.BorderStroke(if (isSel) 2.dp else 1.dp, if (isSel) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant)
                                    ) {
                                        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                                Icon(o.vehicle.icon, null, Modifier.size(20.dp), tint = vehicleAmber)
                                                Text("${o.model.ifBlank { o.vehicle.label }} · ${o.plate}", style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                            }
                                            Muted("${o.minutesAway} min · ${o.distanceText} · ₹${o.base}+₹${o.perKm}/km", maxLines = 1)
                                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                                SmallButton(stringResource(R.string.hmap_book)) {
                                                    vm.setRideKind(o.vehicle)
                                                    vm.dispatch.selectOnly(o.pick)
                                                    onRide()
                                                }
                                                SmallButton("Ring all", tonal = true) {
                                                    vm.setRideKind(o.vehicle)
                                                    vm.dispatch.clearPicks()
                                                    onRide()
                                                }
                                            }
                                        }
                                    }
                                }
                                items(keywordHits.take(15), key = { "h-${it.id}" }) { h ->
                                    val pt = keywordPoints[h.id] ?: mapPoints[h.id]
                                    val isSel = selectedListing?.id == h.id
                                    val dist = h.distanceM.takeIf { it > 0 }?.let { com.bucks.app.ui.formatDistance(it) }.orEmpty()
                                    Surface(
                                        Modifier.width(236.dp).clip(RoundedCornerShape(18.dp)).clickable {
                                            selectedVehicle = null
                                            selectedListing = h
                                            pt?.let { cmds.moveTo(it, 15.2) }
                                        },
                                        shape = RoundedCornerShape(18.dp),
                                        color = if (isSel) MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.45f) else MaterialTheme.colorScheme.surfaceContainer,
                                        border = androidx.compose.foundation.BorderStroke(if (isSel) 2.dp else 1.dp, if (isSel) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant)
                                    ) {
                                        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                                Avatar(initials(h.title.ifBlank { "?" }), size = 34, photoUrl = Backend.listingPhoto(h.photoUrl))
                                                Column(Modifier.weight(1f)) {
                                                    Text(h.matchedItem ?: h.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                    val sub = if (h.matchedItem != null) listOfNotNull(h.title, dist.ifBlank { null }).joinToString(" · ")
                                                    else listOfNotNull(h.category.ifBlank { null }, dist.ifBlank { null }).joinToString(" · ")
                                                    if (sub.isNotBlank()) Muted(sub, maxLines = 1)
                                                }
                                                if (h.matchedItem != null && (h.matchedPrice ?: 0) > 0) {
                                                    PillGood(Money.format(h.matchedPrice!!))
                                                } else if (h.online) {
                                                    PillGood(stringResource(R.string.hmap_online_pill))
                                                }
                                            }
                                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                                SmallButton(stringResource(R.string.hmap_open)) { onListing(h.id) }
                                                pt?.let { dest ->
                                                    SmallButton(stringResource(R.string.hmap_route), tonal = true) {
                                                        MapsPick.place = MapServices.PlaceHit(h.title, h.area, dest)
                                                        MapsPick.routeCtx = null
                                                        MapsPick.autoStart = false
                                                        onPlace()
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            MapAttribution(Modifier.align(Alignment.End))

            // Unified iOS-style frosted glass bottom search card: recent chips, inset search capsule, live summary + Go online switch.
            GlassSurface(
                modifier = Modifier.fillMaxWidth(),
                tier = GlassTier.THICK,
                shape = RoundedCornerShape(28.dp),
                elevated = true,
            ) {
                Column(
                    Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (!keywordActive && selectedListing == null && selectedVehicle == null && Prefs.recentSearches.isNotEmpty()) {
                        Row(
                            Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(
                                Icons.Rounded.History,
                                contentDescription = "Recent searches",
                                modifier = Modifier.size(16.dp),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Prefs.recentSearches.forEach { kw ->
                                Surface(
                                    shape = CircleShape,
                                    shadowElevation = 1.dp,
                                    color = MaterialTheme.colorScheme.surface.copy(alpha = 0.96f),
                                    border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                                    modifier = Modifier.clip(CircleShape).combinedClickable(
                                        onClick = {
                                            Prefs.recordSearch(kw)
                                            keyword = kw
                                        },
                                        onLongClick = { Prefs.removeSearch(kw) }
                                    )
                                ) {
                                    Text(
                                        kw,
                                        style = MaterialTheme.typography.labelLarge,
                                        maxLines = 1,
                                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp)
                                    )
                                }
                            }
                            Text(
                                stringResource(R.string.hc_clear),
                                style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.clip(CircleShape).clickable { Prefs.clearSearches() }
                                    .padding(horizontal = 10.dp, vertical = 7.dp)
                            )
                        }
                    }

                    // Inset hairline search capsule inside the frosted dock card.
                    Box(
                        Modifier.tourTarget(TourTargets.SEARCH).fillMaxWidth().heightIn(min = 50.dp)
                            .clip(CircleShape)
                            .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.45f))
                            .border(
                                if (keywordActive) 1.5.dp else 1.dp,
                                if (keywordActive) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant,
                                CircleShape,
                            )
                    ) {
                        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Rounded.Search, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurface)
                            Spacer(Modifier.width(10.dp))
                            BasicTextField(
                                value = keyword,
                                onValueChange = { keyword = it },
                                modifier = Modifier.weight(1f).padding(vertical = 12.dp),
                                singleLine = true,
                                textStyle = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface),
                                cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                                keyboardActions = KeyboardActions(onSearch = {
                                    focusMgr.clearFocus()
                                    if (trimmedKw.isNotEmpty()) {
                                        Prefs.recordSearch(trimmedKw)
                                        onQuery(trimmedKw)
                                    }
                                }),
                                decorationBox = { inner ->
                                    Box {
                                        if (keyword.isEmpty()) Text(
                                            "Search shops, products, services…",
                                            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium),
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                        inner()
                                    }
                                }
                            )
                            if (keyword.isNotEmpty()) {
                                IconButton(onClick = { keyword = ""; selectedListing = null; selectedVehicle = null }) {
                                    Icon(Icons.Rounded.Close, stringResource(R.string.g3_cd_clear), Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                IconButton(onClick = {
                                    focusMgr.clearFocus()
                                    if (trimmedKw.isNotEmpty()) {
                                        Prefs.recordSearch(trimmedKw)
                                        onQuery(trimmedKw)
                                    }
                                }) {
                                    Box(Modifier.size(34.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary), contentAlignment = Alignment.Center) {
                                        Icon(Icons.AutoMirrored.Rounded.ArrowForward, stringResource(R.string.gl_search_hint), Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onPrimary)
                                    }
                                }
                            } else {
                                IconButton(
                                    onClick = onSearch,
                                    modifier = Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp),
                                ) {
                                    Icon(Icons.Rounded.Tune, stringResource(R.string.g5_cd_more_filters), Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                IconButton(
                                    onClick = {
                                        focusMgr.clearFocus()
                                        assistantStartVoice = true
                                        assistantOpen = true
                                    },
                                    modifier = Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp),
                                ) {
                                    Box(
                                        Modifier.size(36.dp).clip(CircleShape)
                                            .background(if (handsFreeOn) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.primaryContainer),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Icon(
                                            Icons.Rounded.Mic,
                                            contentDescription = "Speak to Bucks",
                                            modifier = Modifier.size(20.dp),
                                            tint = if (handsFreeOn) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onPrimaryContainer,
                                        )
                                    }
                                }
                            }
                        }
                    }

                    // Status summary + Go online switch (matches iOS bottom dock row).
                    val onlineShops = remember(mapHits) { mapHits.count { it.online && it.kind == "BUSINESS" } }
                    val onlineServices = remember(mapHits) { mapHits.count { it.online && it.kind == "SKILL" } }
                    val liveSummary = when {
                        onlineShops > 0 || onlineServices > 0 ->
                            "$onlineShops shop${if (onlineShops == 1) "" else "s"} · $onlineServices service${if (onlineServices == 1) "" else "s"} online"
                        else -> "Explore shops, services & rides nearby"
                    }
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            liveSummary,
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        if (vm.providerOnline || vm.canGoOnline) {
                            Row(
                                Modifier.clip(CircleShape).clickable { showOnline = true }.padding(start = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    if (vm.providerOnline) "Online" else "Go online",
                                    style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold),
                                    color = if (vm.providerOnline) MaterialTheme.status.good else MaterialTheme.colorScheme.onSurface,
                                )
                                Switch(
                                    checked = vm.providerOnline,
                                    onCheckedChange = { showOnline = true },
                                    modifier = Modifier.height(28.dp),
                                )
                            }
                        } else {
                            val rideFg = if (rideGate.closed) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface
                            val rideCd = stringResource(R.string.svc_not_here_cd, "Book ride")
                            Row(
                                Modifier.clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh.copy(alpha = 0.7f))
                                    .clickable {
                                        if (rideGate.closed) rideLock = rideGate.key
                                        else { vm.setRideKind(if (rideGate.key == "TAXI") VehicleKind.CAB else VehicleKind.AUTO); onRide() }
                                    }
                                    .semantics { if (rideGate.closed) contentDescription = rideCd }
                                    .padding(horizontal = 12.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Icon(if (rideGate.closed) Icons.Rounded.Lock else Icons.Rounded.DirectionsCar, null, Modifier.size(14.dp), tint = rideFg)
                                Text("Book ride", style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold), color = rideFg)
                            }
                        }
                    }
                }
            }
        }

        // 4. Interactive Search & Voice Assistant Sheet over the live Map
        if (assistantOpen) {
            Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth()) {
                HomeAssistantSheet(
                    vm = vm,
                    mapCenter = mapCenter,
                    startListening = assistantStartVoice,
                    onDismiss = { assistantOpen = false; assistantStartVoice = false },
                    onMapResults = { hits, pts ->
                        mapHits = hits
                        mapPoints = mapPoints + pts
                    },
                    onFocusPin = { hit, pt ->
                        selectedVehicle = null
                        selectedListing = hit
                        pt?.let { cmds.moveTo(it, 15.5) }
                    },
                    onOpenListing = { id ->
                        assistantOpen = false
                        assistantStartVoice = false
                        onListing(id)
                    },
                    onRouteTo = { title, pt ->
                        assistantOpen = false
                        assistantStartVoice = false
                        MapsPick.place = MapServices.PlaceHit(title, "", pt)
                        MapsPick.routeCtx = null
                        MapsPick.autoStart = false
                        onPlace()
                    },
                    onBookVehicle = { kind, opt ->
                        assistantOpen = false
                        assistantStartVoice = false
                        vm.setRideKind(kind)
                        if (opt != null) vm.dispatch.selectOnly(opt.pick) else vm.dispatch.clearPicks()
                        onRide()
                    },
                    onShowVehiclesLayer = { fetchTick++ },
                )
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
    if (showOnline) OnlineSheet(vm, onDismiss = { showOnline = false }, onListings = onListings, onEarnings = onEarnings)
    if (showActivity) ActivitySheet(activity, onOpen = { showActivity = false; vm.open(it.route) }, onDismiss = { showActivity = false })
}

@Composable
private fun V1CartPill(count: Int, subtotal: Int, onClick: () -> Unit) {
    Surface(
        Modifier.heightIn(min = 50.dp).shadow(8.dp, RoundedCornerShape(25.dp)).clip(RoundedCornerShape(25.dp)).clickable(onClick = onClick),
        shape = RoundedCornerShape(25.dp),
        color = MaterialTheme.accent.colour
    ) {
        Row(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Rounded.ShoppingCart, null, Modifier.size(18.dp), tint = MaterialTheme.accent.on)
            Text(
                if (subtotal > 0) "$count · ${Money.format(subtotal)}" else "$count in cart",
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.accent.on
            )
        }
    }
}

@Composable
private fun V1BusinessCard(hit: SearchHit, onClick: () -> Unit) {
    val svcKey = PageTypes.of(hit)?.service ?: serviceForCategory(hit.category)
    val def = serviceDef(svcKey)
    val cod = hit.details.flag("cod")
    val meta = listOfNotNull(
        hit.category.ifBlank { def?.label },
        hit.area.ifBlank { null },
        if (hit.distanceM > 0) "%.1f km".format(hit.distanceM / 1000.0) else null
    ).joinToString(" · ")
    Surface(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).clickable(onClick = onClick),
        shape = RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.surface,
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
    ) {
        Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Avatar(icon = def?.icon ?: Icons.Rounded.Storefront, size = 50, photoUrl = Backend.listingPhoto(hit.photoUrl))
            Column(Modifier.weight(1f).padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(hit.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (meta.isNotBlank()) Muted(meta, maxLines = 1)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (hit.online) PillGood("Open")
                    PillGrey("UPI")
                    if (cod) PillGrey("COD")
                }
            }
            if (hit.trustUp + hit.trustDown > 0) {
                TrustBadge(Trust(hit.trustUp, hit.trustDown), compact = true)
            } else {
                Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

/**
 * One tile of the Services menu. Its state comes from the server (services_near, docs/SERVICES_UNLOCK.md): LOCKED and SOON
 * show a padlock and dim; QUIET (unlocked, nobody online right now) gets an amber dot; OPEN is plain.
 */
/** The line under the Services tiles. A service that works here but has nobody online right now (QUIET) is not counted as open,
 *  so the line can't say "15 of 15 open" while every tile says nobody is online (QA BUG-019). */
@Composable
internal fun servicesOpenText(vm: BucksViewModel): String {
    val usable = SERVICE_CATALOG.mapNotNull { d -> vm.services.state(d.key)?.takeIf { it.usable } }
    val open = usable.count { it.state != "QUIET" }; val quiet = usable.size - open
    return when {
        quiet == 0 -> stringResource(R.string.g3_services_open_count, open, SERVICE_CATALOG.size)
        open == 0 -> stringResource(R.string.gl_services_all_quiet, quiet)
        else -> stringResource(R.string.gl_services_open_quiet, open, quiet)
    }
}

@Composable
private fun ServiceTile(def: ServiceDef, st: ServiceState?, index: Int, modifier: Modifier, onClick: () -> Unit) {
    val locked = st == null || !st.usable
    val fg = if (!locked) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.38f)
    val src = remember { MutableInteractionSource() }; var nope by remember { mutableIntStateOf(0) }; val haptic = LocalHapticFeedback.current
    // Tiles assemble in reading order; a locked tile shakes and its padlock wiggles before its sheet opens.
    val cdQuiet = stringResource(R.string.g3_cd_service_quiet, def.label); val cdSoon = stringResource(R.string.g3_cd_service_soon, def.label); val cdLocked = stringResource(R.string.g3_cd_service_locked, def.label)
    // No fixed height: the tile grows with font scale and its label wraps to two lines.
    Box(modifier.heightIn(min = 68.dp).enterStagger(index).shakeOn(nope).pressScale(src, 0.93f)) {
        Column(Modifier.fillMaxWidth().heightIn(min = 68.dp).padding(top = 4.dp, end = 4.dp).clip(MaterialTheme.shapes.small).background(MaterialTheme.colorScheme.surfaceContainer)
            .clickable(interactionSource = src, indication = LocalIndication.current) { if (locked) { nope++; haptic.performHapticFeedback(HapticFeedbackType.LongPress) }; onClick() }.padding(horizontal = 2.dp)
            .semantics { contentDescription = when (st?.state) { "OPEN" -> def.label; "QUIET" -> cdQuiet; "SOON" -> cdSoon; else -> cdLocked } },
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(def.icon, null, tint = fg)
            Text(def.label, style = MaterialTheme.typography.labelSmall, color = fg, modifier = Modifier.padding(top = 4.dp, bottom = 4.dp), maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        }
        if (locked) Box(Modifier.align(Alignment.TopEnd).size(18.dp).clip(MaterialTheme.shapes.extraSmall).background(MaterialTheme.colorScheme.surface), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.Lock, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        } else if (st?.state == "QUIET") Box(Modifier.align(Alignment.TopEnd).padding(top = 8.dp, end = 8.dp).size(8.dp).clip(CircleShape).background(MaterialTheme.status.warn))
    }
}

/**
 * What a locked or coming-soon tile explains: what unlocks it here, how far along it is, "notify me", and the way in for
 * providers ("Run a restaurant? List it").
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ServiceLockSheet(vm: BucksViewModel, def: ServiceDef, st: ServiceState?, onDismiss: () -> Unit, onList: () -> Unit, onRecommend: () -> Unit, soon: Boolean = false) {
    val cloud = vm.social.enabled; val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    val s by vm.state.collectAsState()
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }, containerColor = MaterialTheme.colorScheme.surface) {
        // No location fix: nothing is known about what's open here, so the honest answer is "turn on location", not "isn't open near
        // you yet" with Notify me (QA BUG-028). Once a fix arrives the states load and this sheet explains the real lock.
        if (cloud && !soon && s.me == null && st == null) {
            Column(Modifier.padding(horizontal = Gutter).padding(bottom = 28.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(48.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primaryContainer), contentAlignment = Alignment.Center) { Icon(def.icon, null, tint = MaterialTheme.colorScheme.onPrimaryContainer) }
                    Text(def.label, style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(start = 14.dp))
                }
                LocationNeeded(vm, stringResource(R.string.g3_services_need_location), Modifier.padding(top = 16.dp))
            }
            return@ModalBottomSheet
        }
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 28.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(48.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primaryContainer), contentAlignment = Alignment.Center) { Icon(def.icon, null, tint = MaterialTheme.colorScheme.onPrimaryContainer) }
                Text(if (soon || st?.state == "SOON" || !cloud) stringResource(R.string.g3_service_soon_title, def.label) else stringResource(R.string.g3_service_locked_title, def.label), style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(start = 14.dp))
            }
            if (!soon && st != null && st.state == "LOCKED") {
                Text(if (st.minSupply == 1) stringResource(R.string.g3_service_locked_body_one, st.supplyNoun, st.radiusKm) else stringResource(R.string.g3_service_locked_body, st.supplyNoun, st.minSupply.toString(), st.radiusKm), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 16.dp))
                val progress = if (st.minSupply == 0) 1f else (st.supply.toFloat() / st.minSupply).coerceIn(0f, 1f)
                val shown by animateFloatAsState(progress, tween(Motion.LONG * 2, easing = Motion.Emphasized), label = "unlock")
                // No end dot and no gap: an empty "0 of 1" bar read as almost full. A plain bar, like iOS.
                LinearProgressIndicator(progress = { shown }, modifier = Modifier.fillMaxWidth().padding(top = 14.dp).height(8.dp).clip(CircleShape),
                    gapSize = 0.dp, drawStopIndicator = {})
                Muted(stringResource(R.string.g3_service_progress, st.supply.toString(), st.minSupply.toString()), Modifier.padding(top = 6.dp))
            } else Text(if (cloud) stringResource(R.string.g3_service_building, def.label.lowercase()) else stringResource(R.string.g3_service_online_only),
                style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 16.dp))
            if (st != null && st.interested > 0) Muted(pluralStringResource(R.plurals.g3_service_waiting, st.interested, st.interested), Modifier.padding(top = 10.dp))
            if (cloud) {
                if (st?.mine == true) GhostButton(stringResource(R.string.g3_service_notify_on), Modifier.padding(top = 18.dp)) { vm.services.toggleInterest(def.key) }
                else PrimaryButton(stringResource(R.string.g3_service_notify_me), Modifier.padding(top = 18.dp)) { vm.services.toggleInterest(def.key) }
            }
            // Help it open: bring the people it needs onto Bucks, or vouch for one you know.
            SectionTitle(stringResource(R.string.g3_service_help_open), Modifier.padding(top = 22.dp, bottom = 8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SmallButton(stringResource(R.string.g3_service_invite), Modifier.weight(1f), tonal = true) { Invite.share(ctx, scope, Invite.forService(def.label, st?.supplyNoun ?: def.label.lowercase())) }
                if (cloud) SmallButton(stringResource(R.string.g3_service_recommend), Modifier.weight(1f), tonal = true, onClick = onRecommend)
            }
            Muted(st?.supplyNoun?.let { stringResource(R.string.g3_service_know_noun, it) } ?: stringResource(R.string.g3_service_know_someone), Modifier.padding(top = 8.dp))
            Row(Modifier.fillMaxWidth().padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Muted(def.joinPrompt, Modifier.weight(1f)); TextButton(onClick = onList) { Text(def.joinAction) }
            }
        }
    }
}

/** Lets a list of rows run to the card's edges, as iOS does with a negative padding: rows bring their own Gutter inset. */
private fun Modifier.bleed(x: androidx.compose.ui.unit.Dp) = this.layout { m, c ->
    val px = x.roundToPx(); val w = if (c.hasBoundedWidth) c.maxWidth + 2 * px else c.maxWidth
    val p = m.measure(c.copy(minWidth = w, maxWidth = w)); layout(p.width - 2 * px, p.height) { p.place(-px, 0) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ServicesScreen(
    vm: BucksViewModel,
    onMenu: () -> Unit,
    onMessages: () -> Unit,
    onSearch: () -> Unit,
    onRide: () -> Unit,
    onQuery: (String) -> Unit,
    onOpenService: (String) -> Unit = {},
    onListService: (String) -> Unit = {},
    onRecommend: () -> Unit = {},
) {
    val s by vm.state.collectAsState()
    val chats by vm.repo.chats.collectAsState()
    val initialSvc = vm.discover.service ?: "ALL"
    var bizCat by rememberSaveable { mutableStateOf(initialSvc) }
    LaunchedEffect(vm.discover.service) {
        vm.discover.service?.let { bizCat = it }
    }
    var localAll by remember { mutableStateOf<List<SearchHit>>(emptyList()) }
    var localCat by remember { mutableStateOf<List<SearchHit>?>(null) }
    var localLoading by remember { mutableStateOf(false) }
    var localError by remember { mutableStateOf<String?>(null) }
    var refreshTick by remember { mutableIntStateOf(0) }
    var refreshing by remember { mutableStateOf(false) }
    // QA BUG-079: which services are open where I am (services_near). A closed one shows dimmed with a padlock and opens the lock
    // sheet (Notify me, List it) instead of a search with nothing in it or a ride nobody can take.
    var lockFor by remember { mutableStateOf<String?>(null) }
    fun closed(key: String) = vm.social.enabled && ServiceGate.closed(vm.services.state(key), vm.services.loaded)

    val bizServiceKeys = remember {
        listOf("VEGETABLES", "MEAT", "GROCERY", "FOOD", "SHOPPING", "LOCAL_SERVICES", "BIZ_PRO", "COMMUNITY", "INSTITUTIONS", "PROPERTIES")
    }
    val locKey = s.me?.let { (it.lat * 200).toInt() to (it.lng * 200).toInt() }
    LaunchedEffect(locKey, refreshTick) { if (s.me != null && vm.social.enabled) vm.services.refresh() }
    lockFor?.let { key -> serviceDef(key)?.let { def ->
        ServiceLockSheet(vm, def, vm.services.state(key), onDismiss = { lockFor = null }, onList = { lockFor = null; onListService(key) }, onRecommend = { lockFor = null; onRecommend() })
    } }
    LaunchedEffect(locKey, refreshTick) {
        val at = s.me ?: return@LaunchedEffect
        if (!vm.social.enabled) return@LaunchedEffect
        localLoading = true
        localError = null
        runCatching { Backend.search("", at, radiusM = 10_000, kinds = listOf("BUSINESS")) }
            .onSuccess { localAll = it }
            .onFailure { e -> localError = e.message ?: "Could not load businesses." }
        localLoading = false
        refreshing = false
    }
    LaunchedEffect(bizCat, locKey, refreshTick) {
        val at = s.me ?: return@LaunchedEffect
        if (!vm.social.enabled || bizCat == "ALL") { localCat = null; return@LaunchedEffect }
        localCat = null
        localLoading = true
        localError = null
        runCatching { Backend.search("", at, radiusM = 10_000, kinds = listOf("BUSINESS"), services = listOf(bizCat)) }
            .onSuccess { localCat = it }
            .onFailure { e -> localError = e.message ?: "Could not load this category." }
        localLoading = false
        refreshing = false
    }

    fun serviceKeyOf(h: SearchHit): String =
        PageTypes.of(h)?.service?.takeIf { it in bizServiceKeys } ?: serviceForCategory(h.category)

    val counts = remember(localAll) { localAll.groupingBy(::serviceKeyOf).eachCount() }
    val shown = remember(bizCat, localAll, localCat) {
        if (bizCat == "ALL") localAll else localCat.orEmpty()
    }
    val cart = LocalCartAction.current
    val unread = vm.unreadCount(chats)
    val locality = areaOf(s.hereLabel) ?: vm.social.me?.area?.substringBefore(',')?.ifBlank { null }
    val tabBarPadding = if (windowWidth() == Width.COMPACT) 96.dp else 24.dp
    val drivers by vm.repo.drivers.collectAsState()
    val autoCount = remember(drivers, s.me) { vm.onlineCount(VehicleKind.AUTO) }
    val cabCount = remember(drivers, s.me) { vm.onlineCount(VehicleKind.CAB) }
    val bikeCount = remember(drivers, s.me) { vm.onlineCount(VehicleKind.BIKE) }
    val totalDriversOnline = remember(drivers) { drivers.count { it.online && it.at != null } }
    val bookingsOn = Features.has(Features.BOOKINGS)
    val proAccess = com.bucks.app.data.ProState.access

    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        ContentColumn(Modifier.fillMaxSize()) {
            // No search icon here (Brief 5): the full-width search bar right below is the one way in.
            GlassLargeTitle(stringResource(R.string.g4_tab_services)) {
                cart?.let { c ->
                    IconButton(onClick = c.open) { BadgedIcon(Icons.Outlined.ShoppingCart, pluralStringResource(R.plurals.g4_cd_cart_items, c.count, c.count), c.count, size = 22) }
                }
                InboxButton(unread, onMessages)
            }

            PullToRefreshBox(
                isRefreshing = refreshing,
                onRefresh = { refreshing = true; refreshTick++ },
                modifier = Modifier.weight(1f)
            ) {
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState())
                    .padding(horizontal = Gutter)
                    .padding(bottom = tabBarPadding + if ((cart?.count ?: 0) > 0) 76.dp else 16.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                // Quick search trigger (unified frosted-glass pill matching Home & iOS)
                SearchBar("Search shops, products, services, auto…", onClick = onSearch)

                // 1. Vehicles & Rides Hub (Book rides, parcels, rent/offer bookings, or attach a vehicle)
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("Vehicles & Rides", style = MaterialTheme.typography.titleMedium)
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Box(Modifier.size(8.dp).clip(CircleShape).background(if (totalDriversOnline > 0) MaterialTheme.status.good else MaterialTheme.colorScheme.outline))
                            Muted(if (totalDriversOnline > 0) "$totalDriversOnline online nearby" else "Rides & vehicles")
                        }
                    }
                    Row(
                        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        // Brief 5: vector icons on every tile in this row (Glass: photos only when every item in a list has one).
                        VehicleQuickTile(
                            icon = VehicleKind.AUTO.icon,
                            title = "Auto",
                            sub = if (autoCount > 0) "$autoCount online · ₹${VehicleKind.AUTO.farePerKm}/km+" else "Book · ₹${VehicleKind.AUTO.farePerKm}/km+",
                            locked = closed("AUTO")
                        ) { if (closed("AUTO")) lockFor = "AUTO" else { vm.setRideKind(VehicleKind.AUTO); onRide() } }
                        VehicleQuickTile(
                            icon = VehicleKind.CAB.icon,
                            title = "Cab",
                            sub = if (cabCount > 0) "$cabCount online · ₹${VehicleKind.CAB.farePerKm}/km+" else "Book · ₹${VehicleKind.CAB.farePerKm}/km+",
                            locked = closed("TAXI")
                        ) { if (closed("TAXI")) lockFor = "TAXI" else { vm.setRideKind(VehicleKind.CAB); onRide() } }
                        VehicleQuickTile(
                            icon = Icons.Rounded.Inventory2,
                            title = "Send parcel",
                            sub = if (bikeCount > 0) "$bikeCount bikes · Pickup & drop" else "Bike pickup & drop",
                            locked = closed("PARCEL")
                        ) { if (closed("PARCEL")) lockFor = "PARCEL" else if (bookingsOn) vm.open(com.bucks.app.ui.nav.Routes.book("GOODS")) else onOpenService("PARCEL") }
                        if (bookingsOn) {
                            VehicleQuickTile(
                                icon = Icons.Rounded.DirectionsCar,
                                title = "Rent vehicle",
                                sub = "Cars, SUVs & vans"
                            ) { vm.open(com.bucks.app.ui.nav.Routes.book("RENT")) }
                        }
                        VehicleQuickTile(
                            icon = Icons.Rounded.TwoWheeler,
                            title = "Attach vehicle",
                            sub = "Manage & go online"
                        ) { vm.open(com.bucks.app.ui.nav.Routes.MY_VEHICLES) }
                    }
                    if (bookingsOn) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Chip("My bookings", icon = Icons.Rounded.ReceiptLong) { vm.open(com.bucks.app.ui.nav.Routes.MY_BOOKINGS) }
                            Chip("Attach or drive", icon = Icons.Rounded.VerifiedUser) { vm.open(com.bucks.app.ui.nav.Routes.MY_VEHICLES) }
                        }
                    }
                }

                // 2. Businesses & Categories in Locality
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        if (locality != null) "Businesses in $locality" else "Local businesses & services",
                        style = MaterialTheme.typography.titleMedium
                    )
                    Muted(
                        if (locality != null) "Vegetables, meat, grocery, food, local shops & more in $locality"
                        else "Browse vegetables, meat, grocery, food and services near you"
                    )

                    Row(
                        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        val allLabel = if (localAll.isNotEmpty()) "${stringResource(R.string.svc_cat_all)} (${localAll.size})" else stringResource(R.string.svc_cat_all)
                        Chip(allLabel, selected = bizCat == "ALL") { bizCat = "ALL" }
                        bizServiceKeys.forEach { key ->
                            val def = serviceDef(key) ?: return@forEach
                            val n = counts[key] ?: 0
                            if (closed(key)) Chip(def.label, icon = Icons.Rounded.Lock) { lockFor = key }
                            else Chip(if (n > 0) "${def.label} ($n)" else def.label, selected = bizCat == key, icon = def.icon) { bizCat = key }
                        }
                    }

                    when {
                        s.me == null && vm.social.enabled -> LocationNeeded(vm, stringResource(R.string.svc_loc_prompt))
                        localLoading && shown.isEmpty() -> SkeletonLines(4)
                        localError != null && shown.isEmpty() -> com.bucks.app.ui.screens.manage.LoadError(localError!!) { refreshTick++ }
                        shown.isEmpty() -> BucksCard {
                            val catName = if (bizCat == "ALL") null else serviceDef(bizCat)?.label
                            Text(
                                when {
                                    catName != null && locality != null -> "No $catName shop in $locality yet"
                                    catName != null -> stringResource(R.string.svc_no_biz_cat, catName)
                                    else -> stringResource(R.string.svc_no_biz_all)
                                },
                                style = MaterialTheme.typography.titleSmall
                            )
                            Muted(
                                "List your business in your locality so nearby customers can order or book directly.",
                                Modifier.padding(top = 4.dp, bottom = 12.dp)
                            )
                            PrimaryButton(stringResource(R.string.svc_list_your_biz)) {
                                if (bizCat == "ALL") vm.open(com.bucks.app.ui.nav.Routes.listingEdit(null, "BUSINESS"))
                                else onListService(bizCat)
                            }
                        }
                        else -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            shown.forEach { hit ->
                                V1BusinessCard(hit) { vm.open(com.bucks.app.ui.nav.Routes.listing(hit.id)) }
                            }
                            if (!proAccess.paidActive && proAccess.subscriptionRequired) {
                                Surface(
                                    Modifier.fillMaxWidth().padding(top = 6.dp).clip(RoundedCornerShape(18.dp))
                                        .clickable { vm.open(com.bucks.app.ui.nav.Routes.PRO_ONBOARD) },
                                    shape = RoundedCornerShape(18.dp),
                                    color = MaterialTheme.colorScheme.secondaryContainer
                                ) {
                                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Icon(Icons.Rounded.NotificationsActive, null, Modifier.size(20.dp), tint = MaterialTheme.accent.colour)
                                        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                            Text("${proAccess.freeOrdersLimit} orders milestone reached", style = MaterialTheme.typography.titleSmall)
                                            Muted("Tap to view monthly Bucks Pro options")
                                        }
                                        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            } else {
                                Surface(
                                    Modifier.fillMaxWidth().padding(top = 6.dp).clip(RoundedCornerShape(18.dp))
                                        .clickable {
                                            if (bizCat == "ALL") vm.open(com.bucks.app.ui.nav.Routes.listingEdit(null, "BUSINESS"))
                                            else onListService(bizCat)
                                        },
                                    shape = RoundedCornerShape(18.dp),
                                    color = MaterialTheme.colorScheme.surfaceContainerHigh
                                ) {
                                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Icon(Icons.Rounded.Storefront, null, Modifier.size(20.dp), tint = MaterialTheme.accent.colour)
                                        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                            Text("Run a shop or local service?", style = MaterialTheme.typography.titleSmall)
                                            Muted("List your business page so nearby neighbours can find you")
                                        }
                                        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                    }
                }

                // 3. Skills, Jobs & Spaces directory
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Skills, Jobs & Spaces", style = MaterialTheme.typography.titleMedium)
                    BucksCard {
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            ServiceDirectoryRow(
                                icon = Icons.Rounded.Handyman,
                                title = stringResource(R.string.gl_svc_skills_title),
                                sub = "Plumber, electrician, tutor, repair & local pros",
                                locked = closed("GIGS")
                            ) { if (closed("GIGS")) lockFor = "GIGS" else onOpenService("GIGS") }
                            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                            ServiceDirectoryRow(
                                icon = Icons.Rounded.WorkOutline,
                                title = stringResource(R.string.gl_svc_jobs_title),
                                sub = "Open roles at local businesses · apply in a tap",
                                locked = closed("JOBS")
                            ) { if (closed("JOBS")) lockFor = "JOBS" else vm.open(com.bucks.app.ui.nav.Routes.JOBS_NEAR) }
                            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                            ServiceDirectoryRow(
                                icon = Icons.Rounded.Apartment,
                                title = stringResource(R.string.gl_svc_spaces_title),
                                sub = "Homes, shops, offices and land to rent or buy",
                                locked = closed("PROPERTIES")
                            ) { if (closed("PROPERTIES")) lockFor = "PROPERTIES" else vm.open(com.bucks.app.ui.nav.Routes.SPACES) }
                        }
                    }
                }
            }
            }
        }

        if ((cart?.count ?: 0) > 0 && cart != null) {
            Box(Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(end = Gutter, bottom = tabBarPadding)) {
                V1CartPill(cart.count, vm.commerce.subtotal, cart.open)
            }
        }
    }
}

@Composable
private fun VehicleQuickTile(icon: ImageVector? = null, title: String, sub: String, artworkKind: String? = null, locked: Boolean = false, onClick: () -> Unit) {
    val lockedCd = stringResource(R.string.svc_not_here_cd, title)
    Surface(
        modifier = Modifier.width(136.dp).clip(RoundedCornerShape(18.dp)).clickable(onClick = onClick)
            .then(if (locked) Modifier.semantics { contentDescription = lockedCd } else Modifier),
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
    ) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (artworkKind != null) {
                VehicleArtwork(artworkKind, width = 46.dp, height = 34.dp, framed = false)
            } else if (icon != null) {
                Box(
                    Modifier.size(36.dp).clip(RoundedCornerShape(10.dp)).background(MaterialTheme.colorScheme.secondaryContainer),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(icon, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSecondaryContainer)
                }
            }
            Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = if (locked) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
            if (locked) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Icon(Icons.Rounded.Lock, null, Modifier.size(12.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(stringResource(R.string.svc_not_here_yet), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
            }
            else Text(sub, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun ServiceDirectoryRow(icon: ImageVector, title: String, sub: String, locked: Boolean = false, onClick: () -> Unit) {
    val lockedCd = stringResource(R.string.svc_not_here_cd, title)
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable(onClick = onClick).padding(vertical = 10.dp, horizontal = 4.dp)
            .then(if (locked) Modifier.semantics { contentDescription = lockedCd } else Modifier),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Icon(icon, null, Modifier.size(22.dp), tint = if (locked) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.primary)
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = if (locked) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
            Muted(if (locked) stringResource(R.string.svc_not_here_yet) else sub)
        }
        Icon(if (locked) Icons.Rounded.Lock else Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
