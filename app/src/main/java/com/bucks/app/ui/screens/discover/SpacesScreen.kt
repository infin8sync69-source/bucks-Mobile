package com.bucks.app.ui.screens.discover

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Apartment
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.bucks.app.R
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.formatDistance
import com.bucks.app.ui.str
import kotlinx.coroutines.delay

/**
 * Spaces (board "Spaces"; spec v1.1 §6a): homes, shops, offices and land on ASSET listings, worldwide. Existing calls only:
 * search_listings (kinds = ASSET, 50 km around a point) and the place search (MapServices) to move that point to a typed city or area.
 * Rent / Lease / Buy split the results by details.mode (RENT and PG / LEASE / SELL). Type filters by category. A card opens the listing.
 * "By owner" / "By agent" comes from details.listed_by (spec v1.2), set in the listing editor. Not built: Budget and Size filters, map view.
 */
/** The board's six space types, each covering the Studio categories a lister picks from (the same as iOS SpaceDeal.types). */
val SPACE_TYPES: List<Triple<String, Int, Set<String>>> = listOf(
    Triple("HOME", R.string.gl_space_type_home, setOf("House", "Flat", "Villa")),
    Triple("ROOM", R.string.gl_space_type_room, setOf("PG / Room")),
    Triple("SHOP", R.string.gl_space_type_shop, setOf("Shop", "Commercial space")),
    Triple("OFFICE", R.string.gl_space_type_office, setOf("Office")),
    Triple("WAREHOUSE", R.string.gl_space_type_warehouse, setOf("Warehouse")),
    Triple("LAND", R.string.gl_space_type_land, setOf("Plot / Land")),
)
/** Rent / Lease / Buy, in the order of the segmented control (Services and Spaces). */
val SPACE_DEALS = listOf("RENT", "LEASE", "SELL")

/** [startDeal] and [startType] (a [SPACE_TYPES] key) come from the Services panel's Rent / Lease / Buy switch and type chips. */
@Composable
fun SpacesScreen(vm: BucksViewModel, onBack: () -> Unit, onListing: (String) -> Unit, onList: () -> Unit, startDeal: String? = null, startType: String? = null) {
    val st by vm.state.collectAsState()
    var deal by rememberSaveable { mutableIntStateOf(SPACE_DEALS.indexOf(startDeal).coerceAtLeast(0)) }
    var group by rememberSaveable { mutableStateOf(startType) }
    val groupCats = SPACE_TYPES.firstOrNull { it.first == group }?.third
    var q by rememberSaveable { mutableStateOf("") }
    var place by remember { mutableStateOf<MapServices.PlaceHit?>(null) }
    var rows by remember { mutableStateOf<List<SearchHit>?>(null) }; var failed by remember { mutableStateOf(false) }; var loading by remember { mutableStateOf(false) }
    var type by rememberSaveable { mutableStateOf<String?>(null) }
    val mine = st.me ?: vm.mePos
    // A typed city, area or address moves the search there (first place match); clearing it comes back to me.
    LaunchedEffect(q) {
        val t = q.trim()
        if (t.isEmpty()) { place = null; return@LaunchedEffect }
        if (t.length < 3) return@LaunchedEffect
        delay(500); place = runCatching { MapServices.search(t, mine).firstOrNull() }.getOrNull()
    }
    val center = place?.at ?: mine
    LaunchedEffect(center) {
        loading = true; failed = false
        rows = runCatching { Backend.search("", center, radiusM = 50_000, kinds = listOf("ASSET")) }.onFailure { failed = true }.getOrNull()
        loading = false
    }
    val modes = listOf(setOf("RENT", "PG"), setOf("LEASE"), setOf("SELL"))
    val inDeal = rows.orEmpty().filter { (it.details.str("mode") ?: "").uppercase() in modes[deal] }
    val inGroup = inDeal.filter { groupCats == null || it.category in groupCats }
    val types = inGroup.mapNotNull { it.category.ifBlank { null } }.distinct().sorted()
    val shown = inGroup.filter { type == null || it.category == type }

    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = Gutter).padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            GlassBackButton(onBack)
            Text(stringResource(R.string.gl_svc_spaces), style = MaterialTheme.typography.headlineMedium.copy(fontWeight = FontWeight.ExtraBold), modifier = Modifier.weight(1f).padding(horizontal = 12.dp).semantics { heading() })
            GlassSurface(Modifier.heightIn(min = 44.dp).clip(CircleShape).clickable(role = Role.Button, onClick = onList), tier = GlassTier.REGULAR, shape = CircleShape) {
                Row(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Add, null, Modifier.size(16.dp)); Text(stringResource(R.string.gl_spaces_list), style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.ExtraBold), modifier = Modifier.padding(start = 6.dp)) }
            }
        }
        val hint = stringResource(R.string.gl_spaces_hint)
        Row(Modifier.padding(horizontal = Gutter).padding(top = 12.dp).fillMaxWidth().heightIn(min = 48.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surface)
            .border(1.dp, MaterialTheme.colorScheme.outline, CircleShape).padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Search, null, Modifier.size(18.dp)); Spacer(Modifier.width(10.dp))
            BasicTextField(q, { q = it.take(80) }, Modifier.weight(1f).padding(vertical = 12.dp).semantics { contentDescription = hint }, singleLine = true,
                textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface), cursorBrush = SolidColor(MaterialTheme.colorScheme.onSurface),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                decorationBox = { inner -> Box { if (q.isEmpty()) Text(hint, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1); inner() } })
            if (q.isNotEmpty()) IconButton({ q = "" }) { Icon(Icons.Rounded.Close, stringResource(R.string.g3_cd_clear)) }
        }
        place?.let { Muted(stringResource(R.string.gl_spaces_near, it.name), Modifier.padding(horizontal = Gutter).padding(top = 6.dp)) }
        SegmentedControl(listOf(stringResource(R.string.gl_spaces_rent), stringResource(R.string.gl_spaces_lease), stringResource(R.string.gl_spaces_buy)), deal, { deal = it; type = null },
            Modifier.padding(horizontal = Gutter).padding(top = 12.dp))
        // The type picked on Services stays as a chip until it is cleared.
        SPACE_TYPES.firstOrNull { it.first == group }?.let { (_, label, _) ->
            Row(Modifier.padding(horizontal = Gutter).padding(top = 10.dp)) { Chip(stringResource(label), selected = true, icon = Icons.Rounded.Close) { group = null; type = null } }
        }
        if (types.size > 1) DropdownField(stringResource(R.string.gl_spaces_type), type, listOf<String?>(null) + types, { it ?: Str.get(R.string.gl_spaces_any) }, { type = it },
            Modifier.padding(horizontal = Gutter).padding(top = 12.dp), placeholder = stringResource(R.string.gl_spaces_any))
        if (loading) LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp).height(2.dp)) else Spacer(Modifier.height(10.dp))
        when {
            failed -> Muted(stringResource(R.string.gl_spaces_failed), Modifier.padding(Gutter))
            rows != null && shown.isEmpty() -> Column(Modifier.padding(Gutter)) {
                Muted(stringResource(R.string.gl_spaces_empty))
                SecondaryButton(stringResource(R.string.gl_svc_spaces_list), Modifier.padding(top = 12.dp), onClick = onList) }
            else -> LazyColumn(contentPadding = PaddingValues(start = Gutter, end = Gutter, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                items(shown, key = { it.id }) { h -> SpaceCard(h) { onListing(h.id) } }
            }
        }
    }
}

@Composable
private fun SpaceCard(h: SearchHit, onOpen: () -> Unit) {
    val shape = RoundedCornerShape(24.dp)
    Column(Modifier.fillMaxWidth().clip(shape).background(MaterialTheme.colorScheme.surface).border(1.dp, MaterialTheme.colorScheme.outline, shape).clickable(role = Role.Button, onClick = onOpen)) {
        Box(Modifier.fillMaxWidth().height(150.dp).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
            val photo = Backend.listingPhoto(h.photoUrl)
            if (photo != null) AsyncImage(photo, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            else Icon(Icons.Rounded.Apartment, null, Modifier.size(36.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            listedByLabel(h.details.str("listed_by"))?.let { by -> GlassSurface(Modifier.align(Alignment.TopStart).padding(10.dp), tier = GlassTier.REGULAR, shape = CircleShape) {
                Text(by, style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold), modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)) } }
        }
        Column(Modifier.padding(horizontal = 14.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(com.bucks.app.ui.screens.manage.assetPriceLine(h.details), style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold), maxLines = 2)
            Text(listOfNotNull(h.title, h.category.ifBlank { null }).joinToString(" · "), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold), maxLines = 2, overflow = TextOverflow.Ellipsis)
            Muted(listOfNotNull(h.area.ifBlank { null }, h.distanceM.takeIf { it > 0 }?.let { formatDistance(it) }).joinToString(" · "), maxLines = 1)
        }
    }
}

/** "Listed by owner" / "Listed by agent" from ASSET details.listed_by; null when the lister didn't say. */
@Composable
internal fun listedByLabel(v: String?): String? = when (v?.uppercase()) {
    "OWNER" -> stringResource(R.string.gl_listed_owner_line); "AGENT" -> stringResource(R.string.gl_listed_agent_line); else -> null }
