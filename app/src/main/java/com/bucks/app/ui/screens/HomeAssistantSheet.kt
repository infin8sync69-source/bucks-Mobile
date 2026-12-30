package com.bucks.app.ui.screens

import android.content.Context
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.automirrored.rounded.VolumeOff
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.Speaker
import com.bucks.app.ui.components.*
import com.bucks.app.ui.formatDistance
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.rememberVoiceInput
import com.bucks.app.ui.theme.status
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Persists the user's opt-in zero-click hands-free voice preference. */
object HandsFreePrefs {
    private const val FILE = "bucks_voice_prefs"
    private const val KEY = "hands_free"
    fun isEnabled(ctx: Context): Boolean =
        ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).getBoolean(KEY, false)
    fun setEnabled(ctx: Context, on: Boolean) {
        ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putBoolean(KEY, on).apply()
    }
}

private val VEHICLE_INTENT = Regex("\\b(auto|autos|rickshaw|bike|bikes|scooter|cab|cabs|taxi|ride|rides|vehicle|vehicles|commute|cheapest)\\b", RegexOption.IGNORE_CASE)
private val ORDER_INTENT = Regex("\\b(order|orders|delivery|deliveries|track|activity|earnings|vehicle hub|my shop|inbox)\\b", RegexOption.IGNORE_CASE)
private val ROUTE_INTENT = Regex("^(route|navigate|directions?|go|way)\\s+(to|for)\\s+(.+)$", RegexOption.IGNORE_CASE)
private val ONLINE_FILTER_WORDS = Regex("\\b(online|open now|open|live|available)\\b", RegexOption.IGNORE_CASE)
private val CLEAN_SEARCH_NOISE = Regex("\\b(find|search|show|me|near|nearby|around|online|open now|open|live|shops?|stores?|businesses?|services?|please|bucks)\\b", RegexOption.IGNORE_CASE)

private sealed interface ChatCardData {
    data class ListingCard(val hit: SearchHit, val point: LatLng?) : ChatCardData
    data class VehicleCard(val option: RideOption) : ChatCardData
    data class PlaceCard(val hit: MapServices.PlaceHit) : ChatCardData
    data class RouteLink(val title: String, val subtitle: String, val route: String, val icon: androidx.compose.ui.graphics.vector.ImageVector) : ChatCardData
}

private data class HomeChatTurn(
    val id: String,
    val mine: Boolean,
    val text: String,
    val cards: List<ChatCardData> = emptyList(),
    val ringAllKind: VehicleKind? = null,
    val ringAllCount: Int = 0,
    val followUps: List<String> = emptyList(),
)

/**
 * Interactive Search & Zero-Click Voice Chat Assistant anchored over the live Home Map.
 * Every search turn runs live against Supabase/OSM and updates the Home Map behind the sheet in real time.
 */
@Composable
fun HomeAssistantSheet(
    vm: BucksViewModel,
    mapCenter: LatLng,
    startListening: Boolean,
    initialQuery: String = "",
    onDismiss: () -> Unit,
    onMapResults: (List<SearchHit>, Map<String, LatLng>) -> Unit,
    onFocusPin: (SearchHit, LatLng?) -> Unit,
    onOpenListing: (String) -> Unit,
    onRouteTo: (String, LatLng) -> Unit,
    onBookVehicle: (VehicleKind, RideOption?) -> Unit,
    onShowVehiclesLayer: () -> Unit,
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()
    val focus = remember { FocusRequester() }
    val s by vm.state.collectAsState()

    var handsFree by remember { mutableStateOf(HandsFreePrefs.isEnabled(ctx)) }
    var muted by remember { mutableStateOf(false) }
    var input by remember { mutableStateOf(initialQuery) }
    var busy by remember { mutableStateOf(false) }
    var silenceCount by remember { mutableIntStateOf(0) }
    var awaitingRearm by remember { mutableStateOf(false) }
    var turns by remember { mutableStateOf<List<HomeChatTurn>>(emptyList()) }

    val speaker = remember { Speaker(ctx) }
    DisposableEffect(Unit) { onDispose { speaker.shutdown() } }

    fun say(text: String) {
        if (!muted && (handsFree || startListening)) {
            awaitingRearm = true
            speaker.say(text, s.voiceLang)
        }
    }

    suspend fun runQuery(raw: String, fromVoice: Boolean) {
        val q = raw.trim()
        if (q.isEmpty()) return
        silenceCount = 0
        val userTurn = HomeChatTurn(id = "u-${System.nanoTime()}", mine = true, text = q)
        turns = (turns + userTurn).takeLast(20)
        busy = true
        try {
            val routeMatch = ROUTE_INTENT.find(q)
            when {
                ORDER_INTENT.containsMatchIn(q) -> {
                    val cards = buildList {
                        s.driverRide?.let { dr ->
                            add(ChatCardData.RouteLink("Resume live delivery", dr.dropAt.ifBlank { dr.pickupAt }, Routes.HOME, Icons.Rounded.TwoWheeler))
                        }
                        add(ChatCardData.RouteLink("Activity & Orders", "${vm.commerce.myOrders.size} placed orders", Routes.ACTIVITY, Icons.Rounded.ShoppingBag))
                        add(ChatCardData.RouteLink("Vehicle Hub", "Vehicles, jobs & 30d earnings", Routes.MY_VEHICLES, Icons.Rounded.TwoWheeler))
                    }
                    val openCount = (if (s.driverRide != null) 1 else 0) + vm.commerce.myOrders.count { it.status !in setOf("DELIVERED", "CANCELLED", "REJECTED") }
                    val reply = ctx.getString(R.string.hc_activity_summary, openCount)
                    turns = (turns + HomeChatTurn("a-${System.nanoTime()}", false, reply, cards, followUps = listOf("Online shops", "Nearby autos", "Grocery"))).takeLast(20)
                    if (fromVoice || handsFree) say(reply)
                }

                VEHICLE_INTENT.containsMatchIn(q) -> {
                    val low = q.lowercase()
                    val kind = when {
                        "auto" in low || "rickshaw" in low -> VehicleKind.AUTO
                        "bike" in low || "scooter" in low -> VehicleKind.BIKE
                        "cab" in low || "taxi" in low -> VehicleKind.CAB
                        else -> null
                    }
                    val wantCheap = "cheap" in low || "lowest" in low || "price" in low || "rate" in low
                    onShowVehiclesLayer()
                    val rawOpts = runCatching { Backend.rideOptions(mapCenter, kind) }.getOrDefault(emptyList())
                    val opts = if (wantCheap) rawOpts.sortedWith(compareBy({ it.base + it.perKm }, { it.distanceM })) else rawOpts.sortedBy { it.distanceM }
                    if (opts.isEmpty()) {
                        val reply = ctx.getString(R.string.hc_no_vehicles)
                        turns = (turns + HomeChatTurn("a-${System.nanoTime()}", false, reply, listOf(ChatCardData.RouteLink("Vehicle Hub", "Attach or go online", Routes.MY_VEHICLES, Icons.Rounded.TwoWheeler)), followUps = listOf("Online shops", "Grocery"))).takeLast(20)
                        if (fromVoice || handsFree) say(reply)
                    } else {
                        val cheapest = opts.minByOrNull { it.base + it.perKm }!!
                        val reply = ctx.getString(R.string.hc_found_vehicles, opts.size, cheapest.base, cheapest.perKm)
                        val ringKind = kind ?: opts.first().vehicle
                        val ringCount = opts.count { it.vehicle == ringKind }
                        turns = (turns + HomeChatTurn(
                            id = "a-${System.nanoTime()}",
                            mine = false,
                            text = reply,
                            cards = opts.take(5).map { ChatCardData.VehicleCard(it) },
                            ringAllKind = ringKind,
                            ringAllCount = ringCount,
                            followUps = listOf("Cheapest ride", "Nearby autos", "Online shops")
                        )).takeLast(20)
                        if (fromVoice || handsFree) say(reply)
                    }
                }

                routeMatch != null -> {
                    val target = routeMatch.groupValues[3].trim()
                    val mapHits = runCatching { MapServices.search(target, mapCenter) }.getOrDefault(emptyList())
                    val localHits = if (vm.social.enabled) runCatching { Backend.searchPlaces(target, mapCenter) }.getOrDefault(emptyList()) else emptyList()
                    val combined = (localHits + mapHits).distinctBy { "${it.name}-${(it.at.lat * 1000).toInt()}" }.take(5)
                    val reply = if (combined.isNotEmpty()) ctx.getString(R.string.hc_route_ready, target)
                    else ctx.getString(R.string.hc_no_places, target)
                    turns = (turns + HomeChatTurn("a-${System.nanoTime()}", false, reply, combined.map { ChatCardData.PlaceCard(it) }, followUps = listOf("Online shops", "Nearby autos"))).takeLast(20)
                    if (fromVoice || handsFree) say(reply)
                }

                else -> {
                    val onlineOnly = ONLINE_FILTER_WORDS.containsMatchIn(q)
                    val cleaned = CLEAN_SEARCH_NOISE.replace(q, " ").replace(Regex("\\s+"), " ").trim()
                    val searchHits = if (vm.social.enabled) {
                        runCatching { Backend.search(cleaned, mapCenter, radiusM = 15_000) }.getOrDefault(emptyList())
                    } else emptyList()
                    val filtered = if (onlineOnly) searchHits.filter { it.online } else searchHits
                    val pts = if (vm.social.enabled && filtered.isNotEmpty()) {
                        runCatching { Backend.listingPoints(filtered.take(30).map { it.id }) }.getOrDefault(emptyMap())
                    } else emptyMap()
                    onMapResults(filtered, pts)

                    if (filtered.isEmpty()) {
                        val reply = ctx.getString(R.string.hc_no_places, q)
                        turns = (turns + HomeChatTurn("a-${System.nanoTime()}", false, reply, followUps = listOf("Online shops", "Nearby autos", "Grocery", "Services"))).takeLast(20)
                        if (fromVoice || handsFree) say(reply)
                    } else {
                        val onlineCount = filtered.count { it.online }
                        val subject = if (cleaned.isBlank()) "places" else cleaned
                        val reply = ctx.getString(R.string.hc_found_places, filtered.size, subject, onlineCount)
                        turns = (turns + HomeChatTurn(
                            id = "a-${System.nanoTime()}",
                            mine = false,
                            text = reply,
                            cards = filtered.take(6).map { ChatCardData.ListingCard(it, pts[it.id]) },
                            followUps = listOf("Online only", "Nearby autos", "My orders")
                        )).takeLast(20)
                        if (fromVoice || handsFree) say(reply)
                    }
                }
            }
        } finally {
            busy = false
        }
    }

    val (voice, listen) = rememberVoiceInput(
        lang = s.voiceLang,
        onResult = { heard ->
            input = ""
            scope.launch { runQuery(heard, fromVoice = true) }
        },
        onError = { msg ->
            if (handsFree && msg.contains("match", true)) {
                silenceCount++
            } else if (!handsFree) {
                vm.toast(msg)
            }
        }
    )

    // Zero-click auto-listen on open when hands-free is enabled or mic triggered it.
    LaunchedEffect(Unit) {
        if (initialQuery.isNotBlank()) {
            runQuery(initialQuery, fromVoice = false)
            input = ""
        } else if (startListening || handsFree) {
            delay(250)
            listen()
        } else {
            runCatching { focus.requestFocus() }
        }
    }

    // Continuous turn-taking: once TTS reply finishes, re-arm mic automatically when hands-free is ON.
    LaunchedEffect(speaker.speaking, awaitingRearm, handsFree, busy) {
        if (handsFree && awaitingRearm && !speaker.speaking && !busy && !voice.listening && silenceCount < 2) {
            delay(450)
            awaitingRearm = false
            listen()
        }
    }

    // Auto-scroll to latest message.
    LaunchedEffect(turns.size, busy) {
        if (turns.isNotEmpty()) {
            listState.animateScrollToItem(turns.lastIndex)
        }
    }

    val starters = listOf(
        stringResource(R.string.hc_chip_online),
        stringResource(R.string.hc_chip_auto),
        stringResource(R.string.hc_chip_cheapest),
        stringResource(R.string.hc_chip_grocery),
        stringResource(R.string.hc_chip_orders),
        stringResource(R.string.hc_chip_route),
    )

    fun sendText(q: String) {
        val t = q.trim()
        if (t.isEmpty()) return
        input = ""
        speaker.stop()
        awaitingRearm = false
        scope.launch { runQuery(t, fromVoice = false) }
    }

    Surface(
        modifier = Modifier.fillMaxWidth().fillMaxHeight(0.68f).imePadding(),
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
        color = MaterialTheme.colorScheme.surface,
        shadowElevation = 16.dp
    ) {
        Column(Modifier.fillMaxSize().navigationBarsPadding()) {
            // Drag/Header bar with Zero-click Hands-free Voice Toggle & Mute
            Row(
                Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 12.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Icon(Icons.Rounded.AutoAwesome, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary)
                Text(stringResource(R.string.hc_title), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), modifier = Modifier.weight(1f))
                Chip(
                    text = stringResource(if (handsFree) R.string.hc_hands_free_on else R.string.hc_hands_free),
                    selected = handsFree,
                    icon = Icons.Rounded.Mic
                ) {
                    val next = !handsFree
                    handsFree = next
                    silenceCount = 0
                    HandsFreePrefs.setEnabled(ctx, next)
                    if (next && !voice.listening) listen()
                    else if (!next && voice.listening) voice.cancel()
                }
                IconButton(onClick = { muted = !muted; if (muted) speaker.stop() }) {
                    Icon(
                        if (muted) Icons.AutoMirrored.Rounded.VolumeOff else Icons.AutoMirrored.Rounded.VolumeUp,
                        contentDescription = if (muted) "Unmute voice replies" else "Mute voice replies",
                        tint = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                IconButton(onClick = { speaker.stop(); voice.cancel(); onDismiss() }) {
                    Icon(Icons.Rounded.Close, stringResource(R.string.g4_cd_back))
                }
            }

            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)

            // Conversation stream + interactive action cards
            LazyColumn(
                state = listState,
                modifier = Modifier.weight(1f),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                if (turns.isEmpty()) {
                    item {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Muted(stringResource(R.string.hc_intro))
                            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                starters.forEach { chip -> Chip(chip, selected = false) { sendText(chip) } }
                            }
                        }
                    }
                }

                items(turns, key = { it.id }) { turn ->
                    Column(
                        Modifier.fillMaxWidth(),
                        horizontalAlignment = if (turn.mine) Alignment.End else Alignment.Start,
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Surface(
                            shape = RoundedCornerShape(18.dp),
                            color = if (turn.mine) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.surfaceContainer,
                            modifier = Modifier.widthIn(max = 310.dp)
                        ) {
                            Text(
                                turn.text,
                                color = if (turn.mine) MaterialTheme.colorScheme.surface else MaterialTheme.colorScheme.onSurface,
                                style = MaterialTheme.typography.bodyMedium,
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp)
                            )
                        }

                        // Interactive Search / Vehicle / Route / Activity cards inside chat!
                        turn.cards.forEach { c ->
                            when (c) {
                                is ChatCardData.ListingCard -> {
                                    val h = c.hit
                                    BucksCard(padding = 12) {
                                        Row(verticalAlignment = Alignment.CenterVertically) {
                                            Avatar(initials(h.title.ifBlank { "?" }), size = 38, photoUrl = Backend.listingPhoto(h.photoUrl))
                                            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                                                Text(h.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                val dist = h.distanceM.takeIf { it > 0 }?.let { formatDistance(it) }.orEmpty()
                                                val meta = listOfNotNull(h.category.ifBlank { null }, dist.ifBlank { null }).joinToString(" · ")
                                                if (meta.isNotBlank()) Muted(meta, maxLines = 1)
                                            }
                                            if (h.online) PillGood(stringResource(R.string.hmap_online_pill))
                                            else PillGrey(stringResource(R.string.hmap_offline_pill))
                                        }
                                        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            SmallButton(stringResource(R.string.hmap_open)) { onOpenListing(h.id) }
                                            c.point?.let { pt ->
                                                SmallButton(stringResource(R.string.hmap_route), tonal = true) { onRouteTo(h.title, pt) }
                                                SmallButton(stringResource(R.string.hmap_show_map), tonal = true) { onFocusPin(h, pt); onDismiss() }
                                            }
                                        }
                                    }
                                }
                                is ChatCardData.VehicleCard -> {
                                    val o = c.option
                                    BucksCard(padding = 12) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                            Icon(o.vehicle.icon, null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.primary)
                                            Column(Modifier.weight(1f)) {
                                                Text("${o.model.ifBlank { o.vehicle.label }} · ${o.plate}", style = MaterialTheme.typography.titleSmall, maxLines = 1)
                                                Muted("${o.minutesAway} min · ${o.distanceText}" + if (o.up > 0) " · ${o.up} 👍" else "")
                                                Text(stringResource(R.string.ride_starting_from, o.base, o.perKm), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                            }
                                            SmallButton(stringResource(R.string.hmap_book)) {
                                                speaker.stop()
                                                onBookVehicle(o.vehicle, o)
                                            }
                                        }
                                    }
                                }
                                is ChatCardData.PlaceCard -> {
                                    val p = c.hit
                                    BucksCard(padding = 12, onClick = { onRouteTo(p.name, p.at) }) {
                                        Row(verticalAlignment = Alignment.CenterVertically) {
                                            Icon(Icons.Rounded.Place, null, tint = MaterialTheme.colorScheme.primary)
                                            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                                                Text(p.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                if (p.detail.isNotBlank()) Muted(p.detail, maxLines = 1)
                                            }
                                            SmallButton(stringResource(R.string.hmap_route)) { onRouteTo(p.name, p.at) }
                                        }
                                    }
                                }
                                is ChatCardData.RouteLink -> {
                                    BucksCard(padding = 12, onClick = { speaker.stop(); vm.open(c.route); onDismiss() }) {
                                        Row(verticalAlignment = Alignment.CenterVertically) {
                                            Avatar(icon = c.icon, size = 36)
                                            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                                                Text(c.title, style = MaterialTheme.typography.titleSmall)
                                                Muted(c.subtitle)
                                            }
                                            Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                        }
                                    }
                                }
                            }
                        }

                        if (turn.ringAllKind != null && turn.ringAllCount > 0) {
                            PrimaryButton(stringResource(R.string.ride_ring_all_fmt, turn.ringAllCount)) {
                                speaker.stop()
                                onBookVehicle(turn.ringAllKind, null)
                            }
                        }

                        if (!turn.mine && turn.followUps.isNotEmpty()) {
                            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                turn.followUps.forEach { fu -> Chip(fu, selected = false) { sendText(fu) } }
                            }
                        }
                    }
                }

                if (busy) {
                    item {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                            Muted(stringResource(R.string.ai_thinking))
                        }
                    }
                }
            }

            // Speaking status pill
            if (speaker.speaking) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
                        .clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainer)
                        .padding(start = 12.dp, end = 4.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.AutoMirrored.Rounded.VolumeUp, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary)
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.ai_speaking), style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                    TextButton(onClick = { speaker.stop(); awaitingRearm = false }) { Text(stringResource(R.string.hc_stop_voice)) }
                }
            }

            // Live hands-free waveform strip when actively listening
            if (voice.listening) {
                val pulse by rememberInfiniteTransition(label = "vp").animateFloat(
                    initialValue = 0.85f, targetValue = 1.15f,
                    animationSpec = infiniteRepeatable(tween(650), RepeatMode.Reverse), label = "scale"
                )
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)
                        .clip(RoundedCornerShape(20.dp))
                        .background(MaterialTheme.colorScheme.primaryContainer)
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Box(
                        Modifier.size(32.dp).graphicsLayer { scaleX = pulse; scaleY = pulse }
                            .clip(CircleShape).background(MaterialTheme.colorScheme.primary),
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(Icons.Rounded.Mic, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onPrimary)
                    }
                    Text(
                        voice.partial.ifBlank { stringResource(R.string.hc_listening_now) },
                        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                        color = MaterialTheme.colorScheme.onPrimaryContainer,
                        maxLines = 2,
                        modifier = Modifier.weight(1f)
                    )
                    TextButton(onClick = { voice.stop() }) { Text(stringResource(R.string.ai_voice_done)) }
                }
            } else if (handsFree && silenceCount >= 2) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp), horizontalArrangement = Arrangement.Center) {
                    Chip(stringResource(R.string.hc_tap_to_speak), selected = true, icon = Icons.Rounded.Mic) {
                        silenceCount = 0
                        listen()
                    }
                }
            }

            // Composer bar
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)
                    .clip(RoundedCornerShape(28.dp))
                    .background(MaterialTheme.colorScheme.surfaceContainer)
                    .border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(28.dp))
                    .padding(start = 16.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                BasicTextField(
                    value = input,
                    onValueChange = { input = it },
                    modifier = Modifier.weight(1f).padding(vertical = 12.dp).focusRequester(focus),
                    singleLine = true,
                    textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface),
                    cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(onSend = { sendText(input) }),
                    decorationBox = { inner ->
                        Box {
                            if (input.isEmpty()) {
                                Text(
                                    stringResource(R.string.hc_ask_hint),
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                            inner()
                        }
                    }
                )
                IconButton(onClick = {
                    silenceCount = 0
                    speaker.stop()
                    listen()
                }) {
                    if (voice.listening) ListeningIcon(stringResource(R.string.ai_stop_listening))
                    else Icon(Icons.Rounded.Mic, stringResource(R.string.ai_speak), tint = MaterialTheme.colorScheme.primary)
                }
                IconButton(onClick = { sendText(input) }, enabled = input.isNotBlank()) {
                    Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.ai_send))
                }
            }
        }
    }
}
