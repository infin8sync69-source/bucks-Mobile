package com.bucks.app.ui.screens.discover

import androidx.compose.ui.res.pluralStringResource
import com.bucks.app.R
import androidx.compose.ui.res.stringResource
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Place
import androidx.compose.material.icons.rounded.SearchOff
import androidx.compose.material.icons.rounded.Map
import androidx.compose.material.icons.rounded.ViewList
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.bucks.app.data.VehicleKind
import com.bucks.app.data.listingPoints
import com.bucks.app.ui.screens.MeColor
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.KindFilter
import com.bucks.app.ui.RADIUS_CHOICES
import com.bucks.app.ui.components.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val RIDE_WORDS = Regex("\\b(auto|cab|taxi|ride|rickshaw|bike|scooter|commute|vehicle|tempo|van)\\b", RegexOption.IGNORE_CASE)

/**
 * Cloud search over live listings near me. Typing searches after a 300 ms pause; an empty query browses
 * everything nearby. Group chips (All / Shops / Local services / Companies / NGOs and groups / Institutions / Pros / Buy & rent / Drivers)
 * and radius chips (3 / 10 / 25 km) search at once.
 */
@Composable
fun CloudSearchScreen(vm: BucksViewModel, onBack: () -> Unit, onOpenListing: (String) -> Unit, onRide: (VehicleKind) -> Unit, onPlace: () -> Unit = {}) {
    val d = vm.discover; val s by vm.state.collectAsState(); val social = vm.social
    val openPerson = com.bucks.app.ui.social.LocalOpenPerson.current
    val focus = remember { FocusRequester() }
    var pickArea by remember { mutableStateOf(false) }
    var people by remember { mutableStateOf<List<com.bucks.app.data.PersonHit>>(emptyList()) }
    var allPeople by remember { mutableStateOf(false) }
    var peopleFailed by remember { mutableStateOf(false) }
    var peopleRetry by remember { mutableIntStateOf(0) }
    val sentSync = remember { mutableStateMapOf<String, Boolean>() }
    // A query typed on Home or Services arrives through the view model; take it once, then it's ours.
    LaunchedEffect(Unit) {
        val q = vm.s.query.trim()
        if (q.isNotBlank()) { d.query = q; vm.setQuery("") } else runCatching { focus.requestFocus() }
        d.refreshSyncs()
    }
    LaunchedEffect(social.me?.id) { if (social.me != null) social.refreshSyncs() }
    LaunchedEffect(d.query) { if (d.query.isNotBlank()) delay(300); d.search() }
    LaunchedEffect(d.query, d.kind, d.service, social.me?.id, peopleRetry) {
        allPeople = false; peopleFailed = false
        val t = com.bucks.app.ui.social.peopleQuery(d.query)
        if (d.kind != KindFilter.ALL || d.service != null || t.length < 2 || social.me == null) { people = emptyList(); return@LaunchedEffect }
        delay(300)
        try {
            val found = com.bucks.app.data.BackendSafety.searchPeople(t)
            people = found
            if (found.isNotEmpty()) runCatching { social.namesFor(found.map { it.id }) }
        } catch (e: kotlinx.coroutines.CancellationException) { throw e }
        catch (_: Throwable) { people = emptyList(); peopleFailed = true }
    }
    // Places (streets, landmarks, towns) from the map search sit under the same bar; tapping one opens it on the map with directions.
    var places by remember { mutableStateOf<List<com.bucks.app.data.MapServices.PlaceHit>>(emptyList()) }
    LaunchedEffect(d.query) {
        places = emptyList(); val q = d.query.trim(); if (q.length < 3) return@LaunchedEffect
        delay(600); val near = s.me ?: vm.mePos
        // Only places near you: "sugar" matched sugar factories 400 km away (QA BUG-031). They follow the listings, not lead them.
        places = com.bucks.app.data.MapServices.search(q, near).filter { near == null || com.bucks.app.data.Geo.distanceKm(near, it.at) <= PLACES_KM }.take(4)
    }
    val wantsRide = d.kind == KindFilter.DRIVERS || RIDE_WORDS.containsMatchIn(d.query)
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()
    var inviteGap by remember { mutableStateOf<com.bucks.app.ui.SearchGap?>(null) }
    val gapArea = s.hereLabel ?: s.user?.area ?: social.me?.area
    inviteGap?.let { gap ->
        ContextualInviteSheet(
            gap = gap,
            shortCode = social.me?.shortCode.orEmpty(),
            uuid = social.me?.id.orEmpty(),
            onDismiss = { inviteGap = null },
            onToast = { vm.toast(it) },
        )
    }
    // List or map (QA BUG-072): on the map every result is a dot, the nearest with a small label; a tap opens its card.
    var onMap by rememberSaveable { mutableStateOf(false) }
    var compareSort by rememberSaveable { mutableStateOf("BEST") }
    val displayResults = remember(d.results, compareSort) {
        when (compareSort) {
            "LOWEST" -> d.results.sortedWith(compareBy({ it.matchedPrice?.takeIf { p -> p > 0 } ?: it.minPrice?.takeIf { p -> p > 0 } ?: Int.MAX_VALUE }, { it.distanceM }))
            "NEAREST" -> d.results.sortedBy { it.distanceM }
            "RECOMMENDED" -> d.results.sortedWith(compareByDescending<com.bucks.app.data.SearchHit> { it.trustUp - it.trustDown }.thenBy { it.distanceM })
            else -> d.results
        }
    }
    val pricedMatches = remember(d.results) { d.results.filter { it.matchedItem != null && (it.matchedPrice ?: 0) > 0 } }
    val lowestPrice = pricedMatches.minOfOrNull { it.matchedPrice!! }
    val closestOpenId = remember(d.results) { d.results.filter { it.matchedItem != null && it.online }.minByOrNull { it.distanceM }?.id }

    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar(stringResource(R.string.g1_search_title), onBack = onBack)
        Row(Modifier.padding(horizontal = Gutter).fillMaxWidth().glassSearchField().padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Search, null, Modifier.size(24.dp)); Spacer(Modifier.width(14.dp))
            BasicTextField(d.query, { d.query = it }, Modifier.weight(1f).focusRequester(focus), singleLine = true, textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface), cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { com.bucks.app.data.Prefs.recordSearch(d.query); d.search() }),
                decorationBox = { inner -> Box { if (d.query.isEmpty()) Text(stringResource(R.string.g1_search_hint), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1); inner() } })
            if (d.query.isNotEmpty()) IconButton({ d.clear() }) { Icon(Icons.Rounded.Close, stringResource(R.string.g1_cd_clear_search), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(start = Gutter, end = Gutter, top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            // Opened from a Services tile: that service is the first chip; tapping it widens the search to everything.
            d.service?.let { key -> com.bucks.app.ui.serviceDef(key)?.let { def -> Chip(stringResource(R.string.g1_search_chip_remove, def.label), selected = true, icon = def.icon) { d.useService(null); d.search() } } }
            KindFilter.entries.forEach { k -> Chip(k.label, selected = d.kind == k && d.service == null, icon = k.icon) { d.useService(null); d.selectKind(k); d.search() } }
        }
        d.service?.let { vm.services.state(it) }?.takeIf { it.delivery && !it.deliveryNow }?.let {
            Column(Modifier.padding(start = Gutter, end = Gutter, top = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Notice(stringResource(R.string.g1_search_no_riders))
                SmallButton("Invite a delivery rider", tonal = true) {
                    inviteGap = com.bucks.app.ui.SearchGapClassifier.classify(
                        surface = "DELIVERY",
                        serviceKey = d.service,
                        area = gapArea,
                    )
                }
            }
        }
        if (pickArea) AreaSheet(d.area?.first ?: "", s.me, s.hereLabel, onPick = { label, at -> pickArea = false; d.chooseArea(label, at) }) { pickArea = false }
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(start = Gutter, end = Gutter, top = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            // Where to search: near me, or any area picked by name (tier 2/3 towns, a relative's locality).
            Chip(d.area?.let { stringResource(R.string.g1_search_chip_remove, it.first) } ?: stringResource(R.string.g1_search_near_me), selected = d.area != null, icon = androidx.compose.material.icons.Icons.Rounded.Place) { if (d.area != null) d.chooseArea(null, null) else pickArea = true }
            Muted(stringResource(R.string.g1_search_within)); RADIUS_CHOICES.forEach { km -> Chip(stringResource(R.string.g1_search_km, km), selected = d.radiusKm == km) { d.setRadius(km) } }
        }
        // Fixed-height slot so the list doesn't jump while a search runs.
        Box(Modifier.fillMaxWidth().height(12.dp).padding(horizontal = Gutter, vertical = 4.dp)) { if (d.searching) LinearProgressIndicator(Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.primary) }
        if (onMap && d.results.isNotEmpty()) {
            Row(Modifier.padding(horizontal = Gutter, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.g1_search_results_for, d.query.trim().ifBlank { "…" }), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f), maxLines = 1)
                Chip(stringResource(R.string.gl_search_list), icon = Icons.Rounded.ViewList) { onMap = false }
            }
            SearchResultsMap(d.results, center = d.area?.second ?: s.me ?: vm.mePos, radiusKm = d.radiusKm, onOpenListing = onOpenListing, modifier = Modifier.weight(1f))
        } else LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = 24.dp)) {
            if (!s.locationGranted) item { Notice(stringResource(R.string.g1_search_location_off), Modifier.padding(horizontal = Gutter, vertical = 4.dp)) }
            if (wantsRide) item {
                val queryLower = d.query.lowercase()
                val autoFilter = when {
                    "auto" in queryLower || "rickshaw" in queryLower -> VehicleKind.AUTO
                    "cab" in queryLower || "taxi" in queryLower -> VehicleKind.CAB
                    else -> null
                }
                NearbyVehiclesSearchCard(
                    vm = vm,
                    near = s.me ?: vm.mePos,
                    initialKind = autoFilter,
                    area = gapArea,
                    onRide = onRide,
                    onInvite = { inviteGap = it },
                )
            }
            if (peopleFailed || people.isNotEmpty()) {
                item {
                    Text(stringResource(R.string.r1_people), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(start = Gutter, end = Gutter, top = 12.dp, bottom = 6.dp))
                }
                if (peopleFailed) item {
                    LoadFailedBar(kept = false, Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 4.dp)) { peopleRetry++ }
                } else {
                    val shownPeople = if (allPeople) people else people.take(3)
                    items(shownPeople, key = { "person-" + it.id }) { h ->
                        val st = when {
                            h.synced || social.synced.any { it.id == h.id } -> "SYNCED"
                            social.incoming.any { it.id == h.id } -> "INCOMING"
                            sentSync[h.id] == true -> "SENT"
                            else -> "NONE"
                        }
                        Box(Modifier.padding(start = Gutter, end = Gutter, bottom = 8.dp)) {
                            com.bucks.app.ui.social.PersonResultCard(
                                vm, h, st,
                                onOpen = { com.bucks.app.data.Analytics.log(com.bucks.app.data.Analytics.PEOPLE_RESULT_TAP); openPerson(h.id) },
                                onSync = { if (st == "INCOMING") social.acceptSync(h.id) else { sentSync[h.id] = true; social.syncWith(h.id, h.name) } },
                                onMessage = { social.openDirect(h.id) { vm.open(com.bucks.app.ui.nav.Routes.chat(it)) } }
                            )
                        }
                    }
                    if (!allPeople && people.size > 3) item {
                        TextButton({ allPeople = true }, Modifier.padding(horizontal = Gutter)) {
                            Text(pluralStringResource(R.plurals.r1_more_people, people.size - 3, people.size - 3))
                        }
                    }
                }
            }
            item {
                Row(Modifier.padding(horizontal = Gutter, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(if (d.query.isBlank()) stringResource(R.string.g1_search_everything) else stringResource(R.string.g1_search_results_for, d.query.trim()), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                    if (d.results.isNotEmpty()) { Chip(stringResource(R.string.gl_search_map), selected = onMap, icon = Icons.Rounded.Map) { onMap = !onMap }; Spacer(Modifier.width(8.dp)) }
                    if (d.results.isNotEmpty()) Muted(d.area?.let { pluralStringResource(R.plurals.g1_search_count_area, d.results.size, d.results.size, d.radiusKm, it.first) } ?: pluralStringResource(R.plurals.g1_search_count, d.results.size, d.results.size, d.radiusKm))
                }
            }
            if (pricedMatches.size >= 2) item {
                Column(Modifier.padding(horizontal = Gutter).padding(bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        lowestPrice?.let { lp -> Chip("Lowest ₹$lp", selected = compareSort == "LOWEST") { compareSort = if (compareSort == "LOWEST") "BEST" else "LOWEST" } }
                        Chip("Nearest", selected = compareSort == "NEAREST") { compareSort = if (compareSort == "NEAREST") "BEST" else "NEAREST" }
                        Chip("Most recommended", selected = compareSort == "RECOMMENDED") { compareSort = if (compareSort == "RECOMMENDED") "BEST" else "RECOMMENDED" }
                    }
                    Muted("Compare prices across shops — each shop checks out separately.")
                }
            }
            if (d.searchFailed && !d.searching) item { LoadFailedBar(kept = false, Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 4.dp)) { d.search() } }
            items(displayResults, key = { it.id }) { h ->
                Box(Modifier.padding(start = Gutter, end = Gutter, bottom = 12.dp)) {
                    ListingCard(
                        h,
                        isLowest = pricedMatches.size >= 2 && lowestPrice != null && h.matchedPrice == lowestPrice,
                        isClosest = pricedMatches.size >= 2 && closestOpenId != null && h.id == closestOpenId,
                    ) { onOpenListing(h.id) }
                }
            }
            if (d.searched && !d.searching && !d.searchFailed && d.results.isEmpty() && people.isEmpty() && !peopleFailed) item {
                EmptyResults(
                    vm = vm,
                    area = gapArea,
                    suppressInvite = wantsRide,
                    center = d.area?.second ?: s.me ?: vm.mePos,
                    onInvite = { inviteGap = it },
                )
            }
            if (places.isNotEmpty()) {
                item { Text(stringResource(R.string.g1_search_places), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(horizontal = Gutter, vertical = 8.dp)) }
                items(places, key = { "p" + it.name + it.at.lat + it.at.lng }) { h ->
                    ListRow(h.name, h.detail, leading = { Avatar(icon = Icons.Rounded.Place, size = 40) }, trailing = { Muted(stringResource(R.string.g1_search_directions)) }, onClick = { com.bucks.app.ui.screens.MapsPick.place = h; onPlace() })
                    Divider()
                }
            }
        }
    }
}

/** How far a map place may be to show under search results. */
private const val PLACES_KM = 50.0

@Composable
private fun NearbyVehiclesSearchCard(
    vm: BucksViewModel,
    near: com.bucks.app.data.LatLng,
    initialKind: VehicleKind?,
    area: String?,
    onRide: (VehicleKind) -> Unit,
    onInvite: (com.bucks.app.ui.SearchGap) -> Unit,
) {
    var selectedKind by remember(initialKind) { mutableStateOf(initialKind) }
    var sortMode by remember { mutableStateOf("NEAREST") }
    var readiness by remember { mutableStateOf<com.bucks.app.data.LocalityReadiness?>(null) }

    LaunchedEffect(near.lat, near.lng) {
        readiness = com.bucks.app.data.ResilienceBackend.localityReadiness(near.lat, near.lng)
        while (true) {
            vm.dispatch.loadRideOptions(near, null)
            delay(15_000)
        }
    }

    val all = vm.dispatch.rideOptions.filter { it.vehicle.carriesPassengers }
    val filtered = remember(all, selectedKind, sortMode) {
        val f = if (selectedKind == null) all else all.filter { it.vehicle == selectedKind }
        when (sortMode) {
            "CHEAPEST" -> f.sortedWith(compareBy({ it.base + it.perKm * 3 }, { it.distanceM }))
            "RECOMMENDED" -> f.sortedWith(compareByDescending<com.bucks.app.data.RideOption> { it.up - it.down }.thenBy { it.distanceM })
            else -> f.sortedBy { it.distanceM }
        }
    }
    val picked = vm.dispatch.picks.intersect(filtered.map { it.pick }.toSet())

    Box(Modifier.padding(horizontal = Gutter, vertical = 6.dp)) {
        BucksCard(tint = true) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(stringResource(R.string.ride_nearby_vehicles), style = MaterialTheme.typography.titleMedium)
                    Muted(
                        if (picked.isEmpty()) "Tick specific drivers to ring only them, or ring everyone at once."
                        else "Ringing only the ${picked.size} selected driver${if (picked.size == 1) "" else "s"}.",
                        Modifier.padding(top = 2.dp)
                    )
                }
                if (picked.isNotEmpty()) {
                    TextButton({ vm.dispatch.clearPicks() }) { Text("Clear") }
                }
            }
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Chip(stringResource(R.string.ride_all_kinds), selected = selectedKind == null) { selectedKind = null }
                VehicleKind.PASSENGER.forEach { k ->
                    val n = all.count { it.vehicle == k }
                    Chip(if (n > 0) "${k.label} ($n)" else k.label, selected = selectedKind == k) { selectedKind = k }
                }
            }
            if (filtered.isNotEmpty()) {
                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Chip(stringResource(R.string.ride_sort_nearest), selected = sortMode == "NEAREST") { sortMode = "NEAREST" }
                    Chip(stringResource(R.string.ride_sort_cheapest), selected = sortMode == "CHEAPEST") { sortMode = "CHEAPEST" }
                    Chip("Most recommended", selected = sortMode == "RECOMMENDED") { sortMode = "RECOMMENDED" }
                }
                Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    filtered.take(8).forEach { o ->
                        val isPicked = o.pick in picked
                        Row(
                            Modifier.fillMaxWidth()
                                .clip(MaterialTheme.shapes.small)
                                .background(MaterialTheme.colorScheme.surface)
                                .padding(horizontal = 8.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Checkbox(checked = isPicked, onCheckedChange = { vm.dispatch.togglePick(o.pick) })
                            Icon(o.vehicle.icon, null, Modifier.size(20.dp), tint = com.bucks.app.ui.theme.VehicleLive)
                            Column(Modifier.weight(1f)) {
                                Text("${o.model.ifBlank { o.vehicle.label }} · ${o.plate}", style = MaterialTheme.typography.titleSmall, maxLines = 1)
                                Muted("${o.minutesAway} min · ${o.distanceText}" + if (o.up > 0) " · ${o.up} 👍" else "")
                                Text(stringResource(R.string.ride_starting_from, o.base, o.perKm), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            SmallButton("Ring this") {
                                vm.setRideKind(o.vehicle)
                                vm.dispatch.selectOnly(o.pick)
                                onRide(o.vehicle)
                            }
                        }
                    }
                }
                val ringKind = selectedKind ?: filtered.first().vehicle
                val ringCount = filtered.count { it.vehicle == ringKind }
                if (picked.isNotEmpty()) {
                    PrimaryButton("Ring ${picked.size} selected ${if (picked.size == 1) ringKind.label.lowercase() else ringKind.label.lowercase() + "s"}", Modifier.padding(top = 10.dp)) {
                        onRide(ringKind)
                    }
                } else {
                    PrimaryButton(stringResource(R.string.ride_ring_all_fmt, ringCount), Modifier.padding(top = 10.dp)) {
                        vm.dispatch.clearPicks()
                        onRide(ringKind)
                    }
                }
            } else {
                val rideState: String?
                val rideReg: Int
                when (selectedKind) {
                    VehicleKind.AUTO -> { rideState = readiness?.autoRideState; rideReg = readiness?.autosRegistered ?: 0 }
                    VehicleKind.CAB -> { rideState = readiness?.cabRideState; rideReg = readiness?.cabsRegistered ?: 0 }
                    else -> {
                        val aReg = readiness?.autosRegistered ?: 0
                        val cReg = readiness?.cabsRegistered ?: 0
                        rideReg = aReg + cReg
                        rideState = when {
                            readiness == null -> null
                            readiness?.autoRideState == "AVAILABLE" || readiness?.cabRideState == "AVAILABLE" -> "AVAILABLE"
                            rideReg > 0 -> "OFFLINE_NOW"
                            else -> "NO_LOCAL_SUPPLY"
                        }
                    }
                }
                val gap = com.bucks.app.ui.SearchGapClassifier.classify(
                    surface = "RIDE",
                    kindFilter = selectedKind?.name,
                    readinessState = rideState,
                    registeredCount = rideReg,
                    area = area,
                )
                Column(Modifier.padding(top = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Muted(gap.headline)
                    Muted(gap.subtitle)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        SmallButton(stringResource(R.string.g1_ride_auto)) { vm.dispatch.clearPicks(); onRide(VehicleKind.AUTO) }
                        SmallButton(stringResource(R.string.g1_ride_cab), tonal = true) { vm.dispatch.clearPicks(); onRide(VehicleKind.CAB) }
                    }
                    SmallButton(gap.ctaLabel, tonal = true) { onInvite(gap) }
                }
            }
        }
    }
}

/** No results: says why and offers the next step (widen the radius, drop the kind filter, notify me, or invite). */
@Composable
private fun EmptyResults(
    vm: BucksViewModel,
    area: String?,
    suppressInvite: Boolean,
    center: com.bucks.app.data.LatLng,
    onInvite: (com.bucks.app.ui.SearchGap) -> Unit,
) {
    val d = vm.discover; val wider = d.widerRadius; val q = d.query.trim()
    val scope = rememberCoroutineScope()
    var notifying by remember(q, d.kind, d.service, d.radiusKm) { mutableStateOf(false) }
    var notified by remember(q, d.kind, d.service, d.radiusKm) { mutableStateOf(false) }
    val gap = remember(q, d.kind, d.service, area) {
        com.bucks.app.ui.SearchGapClassifier.classify(
            query = q,
            surface = "SEARCH",
            kindFilter = d.kind.name,
            serviceKey = d.service,
            serviceLabel = d.service?.let { com.bucks.app.ui.serviceDef(it)?.label },
            area = area,
        )
    }
    Column(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(Icons.Rounded.SearchOff, null, Modifier.size(40.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(if (q.isBlank()) stringResource(R.string.g1_search_empty_all, d.radiusKm) else stringResource(R.string.g1_search_empty_query, q, d.radiusKm), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 12.dp))
        Muted(when {
            wider != null -> stringResource(R.string.g1_search_empty_widen)
            q.isBlank() -> stringResource(R.string.g1_search_empty_first)
            else -> stringResource(R.string.g1_search_empty_try)
        }, Modifier.padding(top = 6.dp), align = TextAlign.Center)
        if (wider != null) SmallButton(stringResource(R.string.g1_search_wider, wider), Modifier.padding(top = 14.dp)) { d.setRadius(wider) }
        if (d.kind != KindFilter.ALL) TextButton({ d.selectKind(KindFilter.ALL) }, Modifier.heightIn(min = 48.dp)) { Text(stringResource(R.string.g1_search_show_all)) }
        if (!suppressInvite) {
            SearchGapInviteCard(
                gap = gap,
                modifier = Modifier.padding(top = 14.dp),
                showHeadline = false,
                notifying = notifying,
                notified = notified,
                onNotify = if (gap.canNotify && vm.social.me != null && gap.sanitizedQuery != null) {
                    {
                        val wantQ = gap.sanitizedQuery
                        scope.launch {
                            notifying = true
                            try {
                                com.bucks.app.data.ResilienceBackend.wantNotify(wantQ, center.lat, center.lng, d.radiusKm * 1000)
                                notified = true
                                vm.toast("We'll notify you when \"$wantQ\" joins nearby.")
                            } catch (e: kotlinx.coroutines.CancellationException) {
                                throw e
                            } catch (t: Throwable) {
                                vm.toast(t.message?.take(90) ?: "Couldn't save notification.")
                            } finally {
                                notifying = false
                            }
                        }
                    }
                } else null,
                onInvite = { onInvite(gap) },
            )
        }
        // Ask my Syncs (Brief 2): pages my Syncs recommended for these words, and an ask with the words filled in.
        com.bucks.app.ui.social.AskFromSearch(vm, q, center)
    }
}

/** Pick an area to search around (LocationPicker in a sheet). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AreaSheet(current: String, fix: com.bucks.app.data.LatLng?, fixLabel: String?, onPick: (String, com.bucks.app.data.LatLng) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 24.dp)) {
            Text(stringResource(R.string.g1_search_area_title), style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(bottom = 12.dp))
            com.bucks.app.ui.screens.LocationPicker(current, fix, fixLabel, onPick)
        }
    }
}

/**
 * Search results on a map (QA BUG-072): each result with a place is a dot; the ten nearest carry a small label (name, and the price when a
 * product matched) so the map reads at a glance. Tapping one shows its card at the bottom; the card opens the page. Places come from
 * listing_points in one call; a result without a place (one that only ships) stays in the list.
 */
@Composable
private fun SearchResultsMap(results: List<com.bucks.app.data.SearchHit>, center: com.bucks.app.data.LatLng?, radiusKm: Int, onOpenListing: (String) -> Unit, modifier: Modifier = Modifier) {
    val cmds = remember { com.bucks.app.ui.components.MapCommands() }
    var points by remember { mutableStateOf<Map<String, com.bucks.app.data.LatLng>>(emptyMap()) }
    var loaded by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf<String?>(null) }
    val ids = results.map { it.id }
    LaunchedEffect(ids) {
        loaded = false; selected = null
        points = runCatching { com.bucks.app.data.Backend.listingPoints(ids) }.getOrDefault(emptyMap()); loaded = true
        // Frame the search: its centre, zoomed to the radius searched.
        (center ?: points.values.firstOrNull())?.let { cmds.moveTo(it, mapZoomFor(radiusKm)) }
    }
    val primary = MaterialTheme.colorScheme.primary
    val shown = results.filter { it.id in points }
    val pins = buildList {
        center?.let { add(pinAt(it, stringResource(R.string.g8_you), MeColor, big = true)) }
        shown.forEachIndexed { i, h ->
            val label = h.matchedItem?.let { item -> (h.matchedPrice ?: h.minPrice)?.let { "${item.take(14)} · ₹$it" } ?: item.take(18) } ?: h.title.take(18)
            add(pinAt(points.getValue(h.id), h.title, primary).copy(id = h.id, badge = if (i < 10 || h.id == selected) label else null, selected = h.id == selected))
        }
    }
    Box(modifier.fillMaxWidth()) {
        BucksMap(Modifier.fillMaxSize(), pins, commands = cmds, recentre = false, onPinTap = { p -> p.id?.let { id -> selected = id; points[id]?.let { cmds.moveTo(it) } } })
        if (loaded && shown.size < results.size) Surface(Modifier.align(Alignment.TopCenter).padding(10.dp), shape = androidx.compose.foundation.shape.RoundedCornerShape(16.dp), shadowElevation = 4.dp, color = MaterialTheme.colorScheme.surface) {
            Muted(pluralStringResource(R.plurals.gl_search_not_on_map, results.size - shown.size, results.size - shown.size), Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
        }
        results.firstOrNull { it.id == selected }?.let { h ->
            Box(Modifier.align(Alignment.BottomCenter).padding(Gutter).navigationBarsPadding()) {
                Surface(shape = androidx.compose.foundation.shape.RoundedCornerShape(20.dp), shadowElevation = 8.dp, color = MaterialTheme.colorScheme.surface) {
                    Box { ListingCard(h) { onOpenListing(h.id) }
                        IconButton({ selected = null }, Modifier.align(Alignment.TopEnd)) { Icon(Icons.Rounded.Close, stringResource(R.string.g1_cd_clear_search)) } }
                }
            }
        }
    }
}

/** A map zoom that shows about [km] around the centre. */
private fun mapZoomFor(km: Int) = when { km <= 2 -> 14.5; km <= 5 -> 13.5; km <= 10 -> 12.5; km <= 25 -> 11.0; else -> 10.0 }
