package com.bucks.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.bucks.app.ui.Invite
import com.bucks.app.ui.findActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
    Surface(modifier.fillMaxWidth().heightIn(min = 56.dp).clip(CircleShape).clickable(onClick = onClick), shape = CircleShape, color = MaterialTheme.colorScheme.surface, border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outline)) {
        Row(Modifier.padding(horizontal = 20.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.Search, null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(24.dp)); Spacer(Modifier.width(16.dp)); Text(hint, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurface, maxLines = 2, overflow = TextOverflow.Ellipsis) }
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
    // The assistant lives in this bar: a question or a task gets "Ask Bucks" first; any other words get it last (after the results).
    val asking = q.trim().length >= 2 && vm.isAgentQuery(q.trim())
    @Composable fun askRow(about: Boolean) = ListRow(stringResource(if (about) R.string.ai_ask_about else R.string.ai_ask_row, q.trim()), stringResource(R.string.ai_ask_row_detail),
        leading = { Box(Modifier.size(40.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceVariant), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.AutoAwesome, null, Modifier.size(18.dp)) } },
        onClick = { vm.askAssistant(q.trim()) })
    Column {
      if (asking) askRow(about = false)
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
            if (!asking) askRow(about = true)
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
private fun SearchField(q: String, onChange: (String) -> Unit, hint: String, onSubmit: () -> Unit, modifier: Modifier = Modifier, focus: androidx.compose.ui.focus.FocusRequester? = null,
                        onMic: (() -> Unit)? = null, listening: Boolean = false, partial: String = "") {
    Row(modifier.fillMaxWidth().heightIn(min = 52.dp).clip(RoundedCornerShape(26.dp)).background(MaterialTheme.colorScheme.surface)
        .border(2.dp, MaterialTheme.colorScheme.onSurface, RoundedCornerShape(26.dp)).padding(start = 16.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Search, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface); Spacer(Modifier.width(10.dp))
        androidx.compose.foundation.text.BasicTextField(q, onChange, Modifier.weight(1f).padding(vertical = 12.dp).then(if (focus != null) Modifier.focusRequester(focus) else Modifier).semantics { contentDescription = hint },
            singleLine = true, textStyle = MaterialTheme.typography.titleLarge.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface),
            cursorBrush = androidx.compose.ui.graphics.SolidColor(MaterialTheme.colorScheme.onSurface),
            keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(imeAction = androidx.compose.ui.text.input.ImeAction.Search),
            keyboardActions = androidx.compose.foundation.text.KeyboardActions(onSearch = { onSubmit() }),
            decorationBox = { inner -> Box { if (q.isEmpty()) Text(if (listening) partial.ifBlank { stringResource(R.string.g5_listening) } else hint, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2); inner() } })
        // The mic is part of the bar: the phone's own speech recognition, in the voice language; no audio leaves the phone.
        if (onMic != null && q.isEmpty()) IconButton(onClick = onMic) { if (listening) com.bucks.app.ui.components.ListeningIcon(stringResource(R.string.ai_stop_listening))
            else Icon(Icons.Rounded.Mic, stringResource(R.string.ai_speak), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
        if (q.isNotEmpty()) IconButton({ onChange("") }) { Box(Modifier.size(32.dp).clip(CircleShape).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f)), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Close, stringResource(R.string.g3_cd_clear), Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurface) } }
    }
}

/** The home search, typed into right here (wide layout's side panel). */
@Composable
fun HomeSearch(vm: BucksViewModel, hint: String, onSearchAll: (String) -> Unit, onPlace: () -> Unit) {
    var q by remember { mutableStateOf("") }
    val lang = vm.state.collectAsState().value.voiceLang
    val (voice, listen) = com.bucks.app.ui.rememberVoiceInput(lang, onResult = { heard -> if (vm.isAgentQuery(heard)) vm.askAssistant(heard, spoken = true) else q = heard }, onError = { vm.toast(it) })
    Column(Modifier.imePadding()) {
        SearchResults(vm, q, onPlacePicked = { q = ""; onPlace() }, onSearchAll = { onSearchAll(it); q = "" }, headed = false)
        SearchField(q, { q = it }, hint, onSubmit = { submitHomeSearch(vm, q, onSearchAll); q = "" }, onMic = listen, listening = voice.listening, partial = voice.partial)
    }
}

/** The search key: a question or a task goes to the assistant panel (already asked); other words search as before. */
private fun submitHomeSearch(vm: BucksViewModel, q: String, onSearchAll: (String) -> Unit) {
    val t = q.trim(); if (t.isEmpty()) return
    if (vm.isAgentQuery(t)) vm.askAssistant(t) else onSearchAll(t)
}

/**
 * Search (from Home's capsule), full screen: back, the focused field, then Places, People and On Bucks. No Ask Bucks row in Phase 1.
 * Before 3 letters it says what can be searched.
 */
@Composable
fun HomeSearchScreen(vm: BucksViewModel, onBack: () -> Unit, onSearchAll: (String) -> Unit, onPlace: () -> Unit, startListening: Boolean = false) {
    var q by rememberSaveable { mutableStateOf("") }
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    val lang = vm.state.collectAsState().value.voiceLang
    // Spoken: a question or a task goes straight to the assistant (and is answered aloud); a word or a name fills the bar.
    val (voice, listen) = com.bucks.app.ui.rememberVoiceInput(lang, onResult = { heard -> if (vm.isAgentQuery(heard)) { onBack(); vm.askAssistant(heard, spoken = true) } else q = heard }, onError = { vm.toast(it) })
    LaunchedEffect(Unit) { if (startListening) listen() else runCatching { focus.requestFocus() } }
    BackHandler(onBack = onBack)
    val tabBar = LocalTabBar.current
    DisposableEffect(tabBar) { tabBar.hidden = true; onDispose { tabBar.hidden = false } }
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).navigationBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            GlassBackButton(onBack)
            SearchField(q, { q = it }, stringResource(R.string.gl_search_hint), onSubmit = { val t = q.trim(); if (t.isNotEmpty() && vm.isAgentQuery(t)) { onBack(); vm.askAssistant(t) } else submitHomeSearch(vm, q, onSearchAll) },
                Modifier.weight(1f), focus, onMic = listen, listening = voice.listening, partial = voice.partial)
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            if (q.trim().length < 3) Muted(stringResource(R.string.gl_search_empty), Modifier.padding(horizontal = Gutter, vertical = 16.dp))
            SearchResults(vm, q, onPlacePicked = onPlace, onSearchAll = onSearchAll, headed = true)
        }
    }
}

/** Home's top row (Regular glass): You Pro Hub avatar on the start, then Cart + Inbox on the end (no search bar up top). */
@Composable
private fun HomeTopBar(vm: BucksViewModel, source: GlassSource?, unread: Int, onYouHub: () -> Unit, onMessages: () -> Unit, modifier: Modifier = Modifier) {
    val me = vm.social.me; val name = me?.name ?: vm.state.collectAsState().value.user?.name.orEmpty()
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        GlassSurface(Modifier.size(48.dp).clip(CircleShape).clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = stringResource(R.string.you_title), onClick = onYouHub),
            tier = GlassTier.REGULAR, shape = CircleShape, source = source) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Avatar(initials(name.ifBlank { "?" }), size = 40, tinted = true, photoUrl = me?.photoUrl)
            }
        }
        Spacer(Modifier.weight(1f))
        GlassSurface(tier = GlassTier.REGULAR, shape = RoundedCornerShape(28.dp), source = source) {
            Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                // The cart is always here, empty or not, so shopping is one tap from Home (QA BUG-061).
                LocalCartAction.current?.let { c -> IconButton(onClick = c.open) { BadgedIcon(Icons.Outlined.ShoppingCart, pluralStringResource(R.plurals.g4_cd_cart_items, c.count, c.count), c.count, size = 22) } }
                // Inbox (Messages + Alerts in one place): one icon, its badge counts both; alerts-only opens on the Alerts side.
                val alerts = LocalNotifAction.current
                val total = unread + (alerts?.count ?: 0)
                IconButton(onClick = { if (unread == 0 && alerts != null && alerts.count > 0) alerts.open() else onMessages() }) {
                    BadgedIcon(Icons.Outlined.Inbox, if (total > 0) pluralStringResource(R.plurals.gl_cd_inbox_new, total, total) else stringResource(R.string.gl_inbox_title), total, size = 22, ring = true)
                }
            }
        }
    }
}

/** Pinned search entry inside the Home bottom sheet: search icon, "Search or ask" placeholder, and mic button. */
@Composable
private fun HomeBottomSearchPill(onSearch: () -> Unit, onVoice: () -> Unit, modifier: Modifier = Modifier) {
    val hint = stringResource(R.string.ai_home_hint)
    Surface(
        modifier.fillMaxWidth().padding(bottom = 10.dp).heightIn(min = 52.dp).clip(RoundedCornerShape(26.dp))
            .clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = hint, onClick = onSearch),
        shape = RoundedCornerShape(26.dp),
        color = MaterialTheme.colorScheme.surface,
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
    ) {
        Row(Modifier.padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Search, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface)
            Spacer(Modifier.width(10.dp))
            Text(hint, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            IconButton(onClick = onVoice) { Icon(Icons.Rounded.Mic, stringResource(R.string.ai_speak), Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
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
private fun largeText() = LocalDensity.current.fontScale > 1.3f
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

@OptIn(ExperimentalMaterial3Api::class)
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
    val me = vm.social.me
    val name = me?.name?.ifBlank { null } ?: s.user?.name.orEmpty()
    val unread = vm.unreadCount(chats)
    val locFixer = rememberLocationFixer(vm)
    val hostActivity = LocalContext.current.findActivity()
    BackHandler(enabled = hostActivity != null && (s.vehicleOnline || s.driverRide != null)) { hostActivity?.moveTaskToBack(true) }

    // Active vehicle delivery takes over Home once accepted (3 km ring card sits globally in BucksAppUi).
    if (s.driverRide != null && s.driverRide?.status != DriverRideStatus.RINGING) {
        DriverTripScreen(vm, onChatWith, onCall)
        return
    }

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

    var nearby by remember { mutableStateOf<List<SearchHit>>(emptyList()) }
    var nearbyLoading by remember { mutableStateOf(false) }
    var nearbyError by remember { mutableStateOf<String?>(null) }
    var refreshTick by remember { mutableIntStateOf(0) }
    var refreshing by remember { mutableStateOf(false) }
    var showAddresses by remember { mutableStateOf(false) }
    var startVoiceSearch by rememberSaveable { mutableStateOf(false) }
    val locKey = s.me?.let { (it.lat * 200).toInt() to (it.lng * 200).toInt() }
    LaunchedEffect(locKey, refreshTick) {
        val at = s.me ?: return@LaunchedEffect
        if (!vm.social.enabled) return@LaunchedEffect
        nearbyLoading = true
        nearbyError = null
        runCatching { Backend.search("", at, radiusM = 10_000, kinds = listOf("BUSINESS")) }
            .onSuccess { nearby = it }
            .onFailure { e -> nearbyError = e.message ?: "Could not load nearby businesses." }
        nearbyLoading = false
        refreshing = false
    }

    var showOnline by remember { mutableStateOf(false) }
    var searching by rememberSaveable { mutableStateOf(false) }
    var showActivity by remember { mutableStateOf(false) }
    val activity = activityItems(vm)
    val hasBike = vm.myListings.vehicles.any { it.kind == "BIKE" } || vm.canGoOnline || vm.providerOnline
    val hasBiz = vm.myListings.listings.isNotEmpty()
    val isPro = com.bucks.app.data.ProState.isPro
    val isBikePro = com.bucks.app.data.ProState.isBikePro
    val locality = areaOf(s.hereLabel) ?: me?.area?.substringBefore(',')?.ifBlank { null } ?: "Set location"
    val cart = LocalCartAction.current
    val alerts = LocalNotifAction.current
    val totalAlerts = unread + (alerts?.count ?: 0)
    val tabBarPadding = if (windowWidth() == Width.COMPACT) 96.dp else 24.dp

    val quickCats = remember {
        listOf(
            Triple("VEGETABLES", "Vegetables", Icons.Rounded.Eco),
            Triple("MEAT", "Meat", Icons.Rounded.KebabDining),
            Triple("GROCERY", "Grocery", Icons.Rounded.LocalGroceryStore),
            Triple("FOOD", "Food", Icons.Rounded.Restaurant),
            Triple("SHOPPING", "Shopping", Icons.Rounded.ShoppingBag),
            Triple("LOCAL_SERVICES", "Services", Icons.Rounded.Handyman),
        )
    }

    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        ContentColumn(Modifier.fillMaxSize()) {
            // Crisp V1 Header: Profile (YouHub) · Locality pill · Cart + Inbox
            Row(
                Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = Gutter, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Box(
                    Modifier.size(44.dp).clip(CircleShape)
                        .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape)
                        .clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = stringResource(R.string.you_title), onClick = onYouHub),
                    contentAlignment = Alignment.Center
                ) {
                    Avatar(initials(name.ifBlank { "?" }), size = 40, tinted = true, photoUrl = me?.photoUrl)
                }
                Row(
                    Modifier.weight(1f).heightIn(min = 40.dp).clip(CircleShape)
                        .background(MaterialTheme.colorScheme.surfaceContainerHigh)
                        .clickable { if (s.me == null) locFixer.turnOn() else showAddresses = true }
                        .padding(horizontal = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Rounded.LocationOn, null, Modifier.size(16.dp), tint = MaterialTheme.accent.colour)
                    Spacer(Modifier.width(6.dp))
                    Text(
                        locality,
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false)
                    )
                    Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Surface(
                    shape = RoundedCornerShape(24.dp),
                    color = MaterialTheme.colorScheme.surface,
                    border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
                ) {
                    Row(Modifier.heightIn(min = 44.dp).padding(horizontal = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                        cart?.let { c ->
                            IconButton(onClick = c.open) {
                                BadgedIcon(Icons.Outlined.ShoppingCart, pluralStringResource(R.plurals.g4_cd_cart_items, c.count, c.count), c.count, size = 21)
                            }
                        }
                        IconButton(onClick = { if (unread == 0 && alerts != null && alerts.count > 0) alerts.open() else onMessages() }) {
                            BadgedIcon(Icons.Outlined.Inbox, stringResource(R.string.gl_inbox_title), totalAlerts, size = 21, ring = true)
                        }
                    }
                }
            }

            PullToRefreshBox(
                isRefreshing = refreshing,
                onRefresh = {
                    refreshing = true
                    refreshTick++
                    if (vm.social.me != null) { vm.myListings.refresh(); vm.commerce.refreshMyOrders(quiet = true) }
                },
                modifier = Modifier.weight(1f)
            ) {
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState())
                    .padding(horizontal = Gutter)
                    .padding(bottom = tabBarPadding + if (activity.isNotEmpty() || (cart?.count ?: 0) > 0) 76.dp else 16.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                // Hero Search Pill (with voice mic shortcut & accessibility label)
                val searchHint = "Search vegetables, meat, food, shops…"
                Surface(
                    Modifier.fillMaxWidth().heightIn(min = 52.dp).clip(RoundedCornerShape(26.dp))
                        .clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = searchHint) {
                            startVoiceSearch = false
                            if (vm.social.enabled) searching = true else onSearch()
                        },
                    shape = RoundedCornerShape(26.dp),
                    color = MaterialTheme.colorScheme.surface,
                    border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
                ) {
                    Row(Modifier.padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Search, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface)
                        Spacer(Modifier.width(10.dp))
                        Text(
                            searchHint,
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f)
                        )
                        if (vm.social.enabled) {
                            IconButton(onClick = { startVoiceSearch = true; searching = true }) {
                                Icon(Icons.Rounded.Mic, stringResource(R.string.ai_speak), Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }

                // Delivery Vehicle Status Card (when attached or under review)
                if (vm.providerOnline || vm.canGoOnline) {
                    Surface(
                        shape = RoundedCornerShape(20.dp),
                        color = if (vm.providerOnline) MaterialTheme.status.goodTint else MaterialTheme.colorScheme.surfaceContainerHigh,
                        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).clickable { showOnline = true }
                    ) {
                        Row(Modifier.padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.size(10.dp).clip(CircleShape).background(if (vm.providerOnline) MaterialTheme.status.good else MaterialTheme.colorScheme.onSurfaceVariant))
                            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                Text(
                                    if (vm.providerOnline) "Online for deliveries" else "Delivery vehicle is offline",
                                    style = MaterialTheme.typography.titleSmall
                                )
                                Muted(if (vm.providerOnline) "Receiving ring alerts within 3 km" else "Tap to go online and receive orders")
                            }
                            SmallButton(if (vm.providerOnline) "Manage" else "Go online", tonal = vm.providerOnline) { showOnline = true }
                        }
                    }
                } else vm.waitingVehicle?.let { v ->
                    BucksCard(onClick = { vm.open(com.bucks.app.ui.nav.Routes.MY_VEHICLES) }, padding = 14) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Rounded.TwoWheeler, null, tint = MaterialTheme.colorScheme.primary)
                            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                Text(v.model.ifBlank { "Vehicle" } + " · " + v.plate, style = MaterialTheme.typography.titleSmall)
                                Muted(if (v.status == "SUSPENDED") "Needs attention before going online" else "Documents being checked")
                            }
                            Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }

                // Local Business Categories Grid (3×2)
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text("Shop nearby", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                        TextButton(onClick = { vm.discover.useService(null); onServices() }) { Text("See all") }
                    }
                    quickCats.chunked(3).forEach { row ->
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            row.forEach { (key, label, icon) ->
                                Surface(
                                    Modifier.weight(1f).heightIn(min = 84.dp).clip(RoundedCornerShape(20.dp))
                                        .clickable {
                                            vm.discover.useService(key)
                                            onServices()
                                        },
                                    shape = RoundedCornerShape(20.dp),
                                    color = MaterialTheme.colorScheme.surface,
                                    border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
                                ) {
                                    Column(
                                        Modifier.padding(10.dp),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.Center
                                    ) {
                                        Box(
                                            Modifier.size(38.dp).clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceContainerHigh),
                                            contentAlignment = Alignment.Center
                                        ) { Icon(icon, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface) }
                                        Spacer(Modifier.height(6.dp))
                                        Text(label, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                            }
                        }
                    }
                }

                // Daily Commute / Vehicle Booking Quick Strip
                BucksCard(padding = 14) {
                    Text(stringResource(R.string.ride_commute_title), style = MaterialTheme.typography.titleSmall)
                    Muted(stringResource(R.string.ride_commute_sub), Modifier.padding(top = 2.dp))
                    Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        VehicleKind.PASSENGER.forEach { k ->
                            SmallButton(k.label, tonal = k != VehicleKind.AUTO) {
                                vm.dispatch.clearPicks()
                                vm.setRideKind(k)
                                onRide()
                            }
                        }
                    }
                }

                // Dual Quick Launch Strip (Create Business / Attach 2-Wheeler)
                if (!hasBiz || !hasBike) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (!hasBiz) {
                            Surface(
                                Modifier.weight(1f).clip(RoundedCornerShape(20.dp))
                                    .clickable { vm.open(com.bucks.app.ui.nav.Routes.PRO_ONBOARD) },
                                shape = RoundedCornerShape(20.dp),
                                color = MaterialTheme.colorScheme.onSurface
                            ) {
                                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                        Icon(Icons.Rounded.Storefront, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.surface)
                                        if (!isPro) {
                                            Surface(shape = CircleShape, color = Color(0xFFFDE047)) {
                                                Text("PRO", style = MaterialTheme.typography.labelSmall, color = Color.Black, modifier = Modifier.padding(horizontal = 6.dp, vertical = 1.dp))
                                            }
                                        } else {
                                            Icon(Icons.Rounded.ArrowForward, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.surface.copy(alpha = 0.72f))
                                        }
                                    }
                                    Text("Create business", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.surface)
                                    Text(if (isPro) "Products · Services" else "1 mo free · then ₹499/mo", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.surface.copy(alpha = 0.78f))
                                }
                            }
                        }
                        if (!hasBike) {
                            Surface(
                                Modifier.weight(1f).clip(RoundedCornerShape(20.dp))
                                    .clickable {
                                        vm.open(com.bucks.app.ui.nav.Routes.vehicleEdit(null, "BIKE"))
                                    },
                                shape = RoundedCornerShape(20.dp),
                                color = MaterialTheme.colorScheme.surfaceContainerHigh
                            ) {
                                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                        Icon(Icons.Rounded.TwoWheeler, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface)
                                        if (!isBikePro) {
                                            Surface(shape = CircleShape, color = MaterialTheme.accent.colour) {
                                                Text("PRO", style = MaterialTheme.typography.labelSmall, color = Color.White, modifier = Modifier.padding(horizontal = 6.dp, vertical = 1.dp))
                                            }
                                        } else {
                                            Icon(Icons.Rounded.ArrowForward, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                        }
                                    }
                                    Text("Attach vehicle", style = MaterialTheme.typography.titleSmall)
                                    Muted(if (isBikePro) "Deliver · 3 km alerts" else "From ₹199/mo · 3 km alerts")
                                }
                            }
                        }
                    }
                }

                // Nearby Businesses Spotlight
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            if (locality != "Set location") "Businesses in $locality" else "Businesses near you",
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.weight(1f)
                        )
                        if (nearby.size > 4) {
                            TextButton(onClick = { vm.discover.useService(null); onServices() }) { Text("See all") }
                        }
                    }
                    when {
                        s.me == null && vm.social.enabled -> LocationNeeded(vm, stringResource(R.string.svc_loc_prompt))
                        nearbyLoading && nearby.isEmpty() -> SkeletonLines(3)
                        nearbyError != null && nearby.isEmpty() -> com.bucks.app.ui.screens.manage.LoadError(nearbyError!!) { refreshTick++ }
                        nearby.isEmpty() -> BucksCard {
                            Text("No businesses listed nearby yet", style = MaterialTheme.typography.titleSmall)
                            Muted("Be the first to list your shop or local service with 0% commission.", Modifier.padding(top = 4.dp, bottom = 10.dp))
                            SmallButton("Start your business", tonal = false) { vm.open(com.bucks.app.ui.nav.Routes.PRO_ONBOARD) }
                        }
                        else -> nearby.take(8).forEach { hit ->
                            V1BusinessCard(hit) { onListing(hit.id) }
                        }
                    }
                }

                // Social Pulse Card
                Surface(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp))
                        .clickable { onPost() },
                    shape = RoundedCornerShape(20.dp),
                    color = MaterialTheme.colorScheme.surfaceContainerHigh
                ) {
                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(
                            Modifier.size(40.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surface),
                            contentAlignment = Alignment.Center
                        ) { Icon(Icons.Rounded.Edit, null, Modifier.size(18.dp), tint = MaterialTheme.accent.colour) }
                        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                            Text("Share with your neighbourhood", style = MaterialTheme.typography.titleSmall)
                            Muted("Post an update, photo, or local recommendation")
                        }
                        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            }
        }

        // Bottom Floating Pills (Activity FAB + Cart Shortcut) hovering cleanly above bottom navbar
        val cartItems = cart?.count ?: 0
        if (activity.isNotEmpty() || cartItems > 0) {
            Row(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth().navigationBarsPadding()
                    .padding(horizontal = Gutter).padding(bottom = tabBarPadding),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                if (activity.isNotEmpty()) {
                    ActivityFab(activity) { if (activity.size == 1) vm.open(activity[0].route) else showActivity = true }
                }
                Spacer(Modifier.weight(1f))
                if (cartItems > 0 && cart != null) {
                    V1CartPill(cartItems, vm.commerce.subtotal, cart.open)
                }
            }
        }

        if (searching) {
            HomeSearchScreen(
                vm,
                onBack = { searching = false; startVoiceSearch = false },
                onSearchAll = { q -> searching = false; startVoiceSearch = false; onQuery(q) },
                onPlace = { searching = false; startVoiceSearch = false; onPlace() },
                startListening = startVoiceSearch
            )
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
            Icon(Icons.Rounded.ShoppingCart, null, Modifier.size(18.dp), tint = Color.White)
            Text(
                if (subtotal > 0) "$count · ${Money.format(subtotal)}" else "$count in cart",
                style = MaterialTheme.typography.labelLarge,
                color = Color.White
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
                Text(stringResource(R.string.g3_service_locked_body, st.supplyNoun, st.minSupply.toString(), st.radiusKm), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 16.dp))
                val progress = if (st.minSupply == 0) 1f else (st.supply.toFloat() / st.minSupply).coerceIn(0f, 1f)
                val shown by animateFloatAsState(progress, tween(Motion.LONG * 2, easing = Motion.Emphasized), label = "unlock")
                LinearProgressIndicator(progress = { shown }, Modifier.fillMaxWidth().padding(top = 14.dp).height(8.dp).clip(CircleShape))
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

    val bizServiceKeys = remember {
        listOf("VEGETABLES", "MEAT", "GROCERY", "FOOD", "SHOPPING", "LOCAL_SERVICES", "BIZ_PRO", "COMMUNITY", "INSTITUTIONS", "PROPERTIES")
    }
    val locKey = s.me?.let { (it.lat * 200).toInt() to (it.lng * 200).toInt() }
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
    val alerts = LocalNotifAction.current
    val unread = vm.unreadCount(chats) + (alerts?.count ?: 0)
    val locality = areaOf(s.hereLabel) ?: vm.social.me?.area?.substringBefore(',')?.ifBlank { null }
    val tabBarPadding = if (windowWidth() == Width.COMPACT) 96.dp else 24.dp

    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        ContentColumn(Modifier.fillMaxSize()) {
            GlassLargeTitle(stringResource(R.string.g4_tab_services)) {
                IconButton(onClick = onSearch) { Icon(Icons.Rounded.Search, stringResource(R.string.gl_cd_search_services)) }
                cart?.let { c ->
                    IconButton(onClick = c.open) { BadgedIcon(Icons.Outlined.ShoppingCart, pluralStringResource(R.plurals.g4_cd_cart_items, c.count, c.count), c.count, size = 22) }
                }
                IconButton(onClick = onMessages) { BadgedIcon(Icons.Outlined.Inbox, stringResource(R.string.g4_cd_messages), unread, size = 22) }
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
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Muted(
                    if (locality != null) "Explore businesses listed in $locality"
                    else "Browse vegetables, meat, grocery, food and services near you"
                )

                // Horizontal category chips with live local counts
                Row(
                    Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    val allLabel = if (localAll.isNotEmpty()) "${stringResource(R.string.svc_cat_all)} (${localAll.size})" else stringResource(R.string.svc_cat_all)
                    Chip(allLabel, selected = bizCat == "ALL") { bizCat = "ALL" }
                    bizServiceKeys.forEach { key ->
                        val def = serviceDef(key) ?: return@forEach
                        val n = counts[key] ?: 0
                        Chip(if (n > 0) "${def.label} ($n)" else def.label, selected = bizCat == key, icon = def.icon) { bizCat = key }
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
                        Muted("Be the first to list — 1 month FREE Business Pro (0% commission), then ₹499/mo.", Modifier.padding(top = 4.dp, bottom = 12.dp))
                        PrimaryButton(if (com.bucks.app.data.ProState.isPro) stringResource(R.string.svc_list_your_biz) else "Start 1 Month Free") {
                            vm.open(com.bucks.app.ui.nav.Routes.PRO_ONBOARD)
                        }
                    }
                    else -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        shown.forEach { hit ->
                            V1BusinessCard(hit) { vm.open(com.bucks.app.ui.nav.Routes.listing(hit.id)) }
                        }
                        if (!com.bucks.app.data.ProState.isPro) {
                            Surface(
                                Modifier.fillMaxWidth().padding(top = 6.dp).clip(RoundedCornerShape(18.dp))
                                    .clickable { vm.open(com.bucks.app.ui.nav.Routes.PRO_ONBOARD) },
                                shape = RoundedCornerShape(18.dp),
                                color = MaterialTheme.colorScheme.surfaceContainerHigh
                            ) {
                                Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Icon(Icons.Rounded.Storefront, null, Modifier.size(20.dp), tint = MaterialTheme.accent.colour)
                                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                        Text("Run a shop in your area?", style = MaterialTheme.typography.titleSmall)
                                        Muted("List free for 1 month (0% commission) · then ₹499/mo")
                                    }
                                    Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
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
