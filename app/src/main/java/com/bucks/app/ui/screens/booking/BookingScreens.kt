package com.bucks.app.ui.screens.booking

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import android.app.DatePickerDialog
import android.app.TimePickerDialog
import com.bucks.app.R
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.dial
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonPrimitive

/*
 * Phase 2 bookings with offers (docs/backend/PHASE_2.md; boards "Send goods", "Offers from owners"; switch app_bookings).
 * A customer describes a job; every eligible owner's own rate card prices it; the customer picks an offer or the best match; the owner
 * accepts with a driver; the driver completes it. No escrow and no Bucks Protect: the customer pays the owner directly (spec v1.2).
 * Instant rides and deliveries (request_ride, the driver ring, platform fares) are unchanged and stay where they are.
 */

private fun errText(e: Throwable): String = com.bucks.app.data.friendlyError(e, Str.get(R.string.g5_something_wrong))

/** The vehicle kinds that fit a use, in the order the customer sees them. */
private fun kindsFor(use: String): List<String> = when (use) {
    "PEOPLE" -> listOf("AUTO", "CAB", "SUV_VAN", "BUS", "AMBULANCE")
    "GOODS" -> listOf("CARGO_BIKE", "MINI_TRUCK", "PICKUP", "TRUCK", "TRAILER", "TOW_TRUCK")
    "EQUIPMENT" -> listOf("TRACTOR", "CRANE", "TOW_TRUCK", "OTHER")
    else -> listOf("CAB", "SUV_VAN", "MINI_TRUCK", "PICKUP", "TRUCK", "BUS", "TRACTOR", "OTHER")
}

@Composable
fun kindLabel(k: String): String = stringResource(when (k) {
    "BIKE" -> R.string.gl_vk_bike; "AUTO" -> R.string.gl_vk_auto; "CAB" -> R.string.gl_vk_cab; "CARGO_BIKE" -> R.string.gl_vk_cargo_bike
    "MINI_TRUCK" -> R.string.gl_vk_mini_truck; "PICKUP" -> R.string.gl_vk_pickup; "TRUCK" -> R.string.gl_vk_truck; "TRAILER" -> R.string.gl_vk_trailer
    "TRACTOR" -> R.string.gl_vk_tractor; "TOW_TRUCK" -> R.string.gl_vk_tow_truck; "CRANE" -> R.string.gl_vk_crane; "AMBULANCE" -> R.string.gl_vk_ambulance
    "BUS" -> R.string.gl_vk_bus; "SUV_VAN" -> R.string.gl_vk_suv_van; else -> R.string.gl_vk_other })

@Composable
fun useLabel(u: String): String = stringResource(when (u) { "PEOPLE" -> R.string.gl_use_people; "GOODS" -> R.string.gl_use_goods; "RENT" -> R.string.gl_use_rent; else -> R.string.gl_use_equipment })

@Composable
fun bookingStatusLabel(s: String): String = stringResource(when (s) {
    "OPEN" -> R.string.gl_bk_open; "OFFERED" -> R.string.gl_bk_offered; "BOOKED" -> R.string.gl_bk_booked; "IN_PROGRESS" -> R.string.gl_bk_in_progress
    "COMPLETED" -> R.string.gl_bk_completed; "CANCELLED" -> R.string.gl_bk_cancelled; else -> R.string.gl_bk_expired })

/** 1 · Describe the job: what (people, goods, rent, equipment), from where to where, what fits, extras. Then "See offers". */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun NewBookingScreen(vm: BucksViewModel, initialUse: String, onBack: () -> Unit, onCreated: (String) -> Unit) {
    val scope = rememberCoroutineScope(); val ctx = LocalContext.current; val st by vm.state.collectAsState()
    val uses = Phase2.USES
    var use by rememberSaveable { mutableStateOf(initialUse.takeIf { it in uses } ?: "GOODS") }
    var kinds by remember(use) { mutableStateOf(setOf<String>()) }
    val here = st.me ?: vm.mePos
    var pickup by remember { mutableStateOf<MapServices.PlaceHit?>(null) }; var drop by remember { mutableStateOf<MapServices.PlaceHit?>(null) }
    var picking by remember { mutableStateOf<String?>(null) }
    var size by rememberSaveable { mutableStateOf<String?>(null) }; var kg by rememberSaveable { mutableStateOf("") }; var what by rememberSaveable { mutableStateOf("") }
    var passengers by rememberSaveable { mutableStateOf("1") }; var hours by rememberSaveable { mutableStateOf("") }
    var loadingHelp by rememberSaveable { mutableStateOf(false) }; var helpers by rememberSaveable { mutableIntStateOf(0) }; var notes by rememberSaveable { mutableStateOf("") }
    var later by rememberSaveable { mutableStateOf(false) }; var whenMs by rememberSaveable { mutableLongStateOf(System.currentTimeMillis() + 3_600_000L) }
    var busy by remember { mutableStateOf(false) }
    val needsDrop = use == "PEOPLE" || use == "GOODS"
    val needsHours = use == "RENT" || use == "EQUIPMENT"
    val pickupLabel = pickup?.name ?: stringResource(R.string.gl_bk_here)
    val ready = !busy && (!needsDrop || drop != null) && (!needsHours || (hours.toDoubleOrNull() ?: 0.0) > 0)
    Column(Modifier.fillMaxSize()) {
        GlassBackHeader(stringResource(R.string.gl_bk_new_title), onBack)
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SegmentedControl(uses.map { useLabel(it) }, uses.indexOf(use), { use = uses[it] })
            // Where: pick-up (here unless changed) and, for people and goods, the drop.
            PlaceLine(stringResource(R.string.gl_bk_from), pickupLabel) { picking = "pickup" }
            if (needsDrop) PlaceLine(stringResource(R.string.gl_bk_to), drop?.name ?: stringResource(R.string.gl_bk_choose_drop)) { picking = "drop" }
            Label(stringResource(R.string.gl_bk_vehicle))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                kindsFor(use).forEach { k -> Chip(kindLabel(k), selected = k in kinds) { kinds = if (k in kinds) kinds - k else kinds + k } } }
            Muted(stringResource(R.string.gl_bk_vehicle_any))
            when (use) {
                "PEOPLE" -> OutlinedTextField(passengers, { passengers = it.filter(Char::isDigit).take(3) }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.gl_bk_passengers)) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                "GOODS" -> {
                    Label(stringResource(R.string.gl_bk_size))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf("S", "M", "L", "XL").forEach { s -> Chip(s, selected = size == s) { size = if (size == s) null else s } } }
                    OutlinedTextField(kg, { kg = it.filter(Char::isDigit).take(6) }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.gl_bk_weight)) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                    OutlinedTextField(what, { what = it.take(300) }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.gl_bk_what)) }, minLines = 2)
                    SwitchLine(stringResource(R.string.gl_bk_loading_help), loadingHelp) { loadingHelp = it }
                    if (loadingHelp) Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.gl_bk_helpers, helpers), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                        IconButton({ helpers = (helpers - 1).coerceAtLeast(0) }) { Icon(Icons.Rounded.Remove, stringResource(R.string.gl_cd_less)) }
                        IconButton({ helpers = (helpers + 1).coerceAtMost(10) }) { Icon(Icons.Rounded.Add, stringResource(R.string.gl_cd_more)) } }
                }
                else -> OutlinedTextField(hours, { hours = it.filter { c -> c.isDigit() || c == '.' }.take(5) }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.gl_bk_hours)) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
            }
            Label(stringResource(R.string.gl_bk_when))
            SwitchLine(stringResource(R.string.gl_bk_later), later) {
                later = it
                if (it && whenMs < System.currentTimeMillis() + 300_000L) whenMs = System.currentTimeMillis() + 3_600_000L
            }
            if (later) {
                val formatted = remember(whenMs) { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(whenMs)) }
                SecondaryButton(stringResource(R.string.gl_bk_scheduled_for, formatted)) {
                    val cal = Calendar.getInstance().apply { timeInMillis = whenMs }
                    DatePickerDialog(ctx, { _, y, m, d ->
                        val pickedCal = Calendar.getInstance().apply { timeInMillis = whenMs; set(y, m, d) }
                        TimePickerDialog(ctx, { _, h, min ->
                            pickedCal.set(Calendar.HOUR_OF_DAY, h); pickedCal.set(Calendar.MINUTE, min); pickedCal.set(Calendar.SECOND, 0)
                            val maxMs = System.currentTimeMillis() + 30L * 86_400_000L
                            whenMs = pickedCal.timeInMillis.coerceIn(System.currentTimeMillis() + 300_000L, maxMs)
                        }, cal.get(Calendar.HOUR_OF_DAY), cal.get(Calendar.MINUTE), false).show()
                    }, cal.get(Calendar.YEAR), cal.get(Calendar.MONTH), cal.get(Calendar.DAY_OF_MONTH)).apply {
                        datePicker.minDate = System.currentTimeMillis() - 1000
                        datePicker.maxDate = System.currentTimeMillis() + 30L * 86_400_000L
                    }.show()
                }
            }
            OutlinedTextField(notes, { notes = it.take(500) }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.gl_bk_notes)) }, minLines = 2)
            Muted(stringResource(R.string.gl_bk_pay_direct))
            Spacer(Modifier.height(8.dp))
        }
        PinnedActionBar {
            PrimaryButton(stringResource(R.string.gl_bk_see_offers), enabled = ready) {
                busy = true; scope.launch {
                    val p = pickup?.at ?: here
                    runCatching { Phase2.createBooking(BookingDraft(use, kinds.toList(), p to pickupLabel, drop?.let { it.at to it.name }, null, hours.toDoubleOrNull(),
                        if (later) formatBookingScheduledAt(whenMs) else null,
                        passengers.toIntOrNull()?.takeIf { use == "PEOPLE" }, size, kg.toIntOrNull(), what, loadingHelp, if (loadingHelp) helpers else 0, notes)) }
                        .onSuccess { onCreated(it.id) }.onFailure { vm.toast(errText(it)) }
                    busy = false }
            }
        }
    }
    picking?.let { which -> PlacePickerSheet(here, onPick = { h -> if (which == "pickup") pickup = h else drop = h; picking = null }, onDismiss = { picking = null }) }
}

@Composable
private fun PlaceLine(label: String, value: String, onClick: () -> Unit) =
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clip(RoundedCornerShape(16.dp)).background(MaterialTheme.colorScheme.surface).border(1.dp, MaterialTheme.colorScheme.outline, RoundedCornerShape(16.dp))
        .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) { Muted(label); Text(value, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        Icon(Icons.Rounded.Search, null)
    }

@Composable
private fun SwitchLine(text: String, on: Boolean, onChange: (Boolean) -> Unit) =
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) { Text(text, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f)); Switch(on, onChange) }

/** A place search (the app's map search: Bucks places, localities, then the map) in a sheet. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PlacePickerSheet(near: LatLng, onPick: (MapServices.PlaceHit) -> Unit, onDismiss: () -> Unit) {
    var q by remember { mutableStateOf("") }; var hits by remember { mutableStateOf<List<MapServices.PlaceHit>>(emptyList()) }
    LaunchedEffect(q) { if (q.trim().length < 3) { hits = emptyList(); return@LaunchedEffect }; delay(400); hits = runCatching { MapServices.search(q.trim(), near) }.getOrDefault(emptyList()) }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 24.dp)) {
            OutlinedTextField(q, { q = it.take(80) }, Modifier.fillMaxWidth(), placeholder = { Text(stringResource(R.string.gl_bk_search_place)) }, singleLine = true, leadingIcon = { Icon(Icons.Rounded.Search, null) })
            hits.forEach { h -> ListRow(h.name, h.detail, leading = { Icon(Icons.Rounded.Place, null) }, onClick = { onPick(h) }) }
        }
    }
}

/** 2 · One booking: its offers while open, then its state, contact, cancel and ↑/↓ for the other side once completed. */
@Composable
fun BookingScreen(vm: BucksViewModel, id: String, onBack: () -> Unit) {
    val scope = rememberCoroutineScope(); val ctx = LocalContext.current
    var b by remember { mutableStateOf<Booking?>(null) }; var failed by remember { mutableStateOf(false) }
    var offers by remember { mutableStateOf<List<BookingOffer>?>(null) }; var sort by rememberSaveable { mutableIntStateOf(0) }
    var picked by remember { mutableStateOf<String?>(null) }; var busy by remember { mutableStateOf(false) }; var tick by remember { mutableIntStateOf(0) }
    // A failed read keeps the booking and offers on screen and says "couldn't load" with Try again, never "no offers yet".
    var offersFailed by remember { mutableStateOf(false) }
    LaunchedEffect(id, tick) {
        try { b = Phase2.myBookings().firstOrNull { it.id == id }; failed = false }
        catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { failed = true }
        if (b?.status == "OPEN") {
            try { offers = Phase2.offers(id); offersFailed = false }
            catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { offersFailed = true }
        }
    }
    // While the owner is answering (15 minutes) or the job is on, look again every 20 seconds.
    LaunchedEffect(b?.status) { if (b?.status in setOf("OFFERED", "BOOKED", "IN_PROGRESS")) { delay(20_000); tick++ } }
    fun act(f: suspend () -> Unit) { if (busy) return; busy = true; scope.launch { runCatching { f() }.onFailure { vm.toast(errText(it)) }; busy = false; tick++ } }
    Column(Modifier.fillMaxSize()) {
        val cur = b
        GlassBackHeader(cur?.let { useLabel(it.use) } ?: stringResource(R.string.gl_bk_title), onBack)
        if (cur == null) { if (failed) LoadFailedBar(kept = false, Modifier.fillMaxWidth().padding(Gutter)) { tick++ } else com.bucks.app.ui.screens.manage.CenteredLoading(); return@Column }
        if (failed || offersFailed) LoadFailedBar(kept = true, Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) { tick++ }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Muted(listOfNotNull(cur.pickupLabel.ifBlank { null }, cur.dropLabel.ifBlank { null }).joinToString(" → ") + (if (cur.km > 0) " · ${"%.0f".format(cur.km)} km" else ""))
            Box(Modifier.clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(horizontal = 12.dp, vertical = 6.dp)) { Text(bookingStatusLabel(cur.status), style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.ExtraBold)) }
            when (cur.status) {
                "OPEN" -> {
                    val list = offers
                    // Best = the server's order (currency, price, owner's trust, nearest). The other sorts reorder the full list (at most 30).
                    SegmentedControl(listOf(stringResource(R.string.gl_bk_best), stringResource(R.string.gl_bk_cheapest), stringResource(R.string.gl_bk_most_recommended), stringResource(R.string.gl_bk_nearest)), sort, { sort = it })
                    Muted(stringResource(R.string.gl_bk_offers_note))
                    when {
                        list == null -> if (!offersFailed) com.bucks.app.ui.screens.manage.CenteredLoading()
                        list.isEmpty() -> if (!offersFailed) Muted(stringResource(R.string.gl_bk_no_offers))
                        else -> {
                            val shown = when (sort) { 1 -> list.sortedBy { it.price }; 2 -> list.sortedByDescending { o -> val t = o.ownerTrustUp + o.ownerTrustDown; if (t == 0) -1.0 else o.ownerTrustUp.toDouble() / t }
                                3 -> list.sortedBy { it.distanceM ?: Double.MAX_VALUE }; else -> list }
                            if (picked == null) picked = list.firstOrNull { it.best }?.vehicleId ?: list.first().vehicleId
                            shown.forEach { o -> OfferCard(o, o.vehicleId == picked) { picked = o.vehicleId } }
                        }
                    }
                }
                "OFFERED" -> Muted(stringResource(R.string.gl_bk_waiting_owner))
                "BOOKED", "IN_PROGRESS" -> {
                    cur.price?.let { Text(Money.formatIn(cur.currency, it), style = MaterialTheme.typography.headlineSmall) }
                    SecondaryButton(stringResource(R.string.gl_bk_call)) { act { Phase2.contact(id)?.let { dial(ctx, it) } ?: vm.toast(Str.get(R.string.gl_bk_no_contact)) } }
                }
                "COMPLETED" -> {
                    (cur.finalPrice ?: cur.price)?.let { Text(Money.formatIn(cur.currency, it), style = MaterialTheme.typography.headlineSmall) }
                    RateOtherSide(vm, id)
                }
                else -> Muted(stringResource(R.string.gl_bk_closed))
            }
            Muted(stringResource(R.string.gl_bk_pay_direct))
            Spacer(Modifier.height(8.dp))
        }
        PinnedActionBar {
            when (cur.status) {
                "OPEN" -> {
                    val o = offers?.firstOrNull { it.vehicleId == picked }
                    PrimaryButton(if (o != null) stringResource(R.string.gl_bk_book_offer, kindLabel(o.kind), Money.formatIn(o.currency, o.price)) else stringResource(R.string.gl_bk_book_best), Modifier.weight(1f), enabled = !busy && !offers.isNullOrEmpty()) {
                        act { Phase2.chooseOffer(id, picked) } }
                    Spacer(Modifier.width(8.dp)); Box(Modifier.weight(0.6f)) { BadButton(stringResource(R.string.gl_bk_cancel), enabled = !busy) { act { Phase2.cancelBooking(id) } } }
                }
                "OFFERED", "BOOKED" -> BadButton(stringResource(R.string.gl_bk_cancel), enabled = !busy) { act { Phase2.cancelBooking(id) } }
                else -> SecondaryButton(stringResource(R.string.gl_bk_done), onClick = onBack)
            }
        }
    }
}

@Composable
private fun OfferCard(o: BookingOffer, on: Boolean, onPick: () -> Unit) {
    val shape = RoundedCornerShape(22.dp); val total = o.ownerTrustUp + o.ownerTrustDown
    Column(Modifier.fillMaxWidth().clip(shape).background(MaterialTheme.colorScheme.surface).border(if (on) 2.dp else 1.dp, if (on) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.outline, shape)
        .clickable(role = Role.RadioButton, onClick = onPick).padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            VehicleArtwork(o.kind, width = 56.dp, height = 40.dp)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(o.ownerName, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold), maxLines = 1, overflow = TextOverflow.Ellipsis)
                Muted(listOfNotNull(if (total > 0) stringResource(R.string.gl_rec_pct, o.ownerTrustUp * 100 / total) else null, kindLabel(o.kind), o.model.ifBlank { null }).joinToString(" · "), maxLines = 1)
            }
            Column(horizontalAlignment = Alignment.End) {
                Text(Money.formatIn(o.currency, o.price), style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold))
                if (o.best) Text(stringResource(R.string.gl_bk_best_match), style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold))
            }
        }
        Muted(listOfNotNull(o.areaLabel.ifBlank { null }, o.capacityKg?.let { stringResource(R.string.gl_bk_up_to_kg, it) }, o.seats?.let { stringResource(R.string.gl_bk_seats, it) }).joinToString(" · "))
        offerPartsLine(o)?.let { Muted(it) }
    }
}

internal fun formatBookingScheduledAt(epochMs: Long): String =
    SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date(epochMs))

/** Formats the fare breakdown components returned by booking_offers (base, distance, night, min fare, tolls). */
internal fun parseOfferParts(
    parts: JsonElement?,
    currency: String,
    baseLabel: (String) -> String,
    distanceLabel: (String) -> String,
    nightLabel: (String) -> String,
    minFareLabel: String,
    tollsExtraLabel: String,
    tollsIncludedLabel: String,
): String? {
    val obj = parts as? JsonObject ?: return null
    fun num(k: String): Double? = obj[k]?.let { runCatching { it.jsonPrimitive.doubleOrNull }.getOrNull() }
    val out = buildList {
        num("base")?.takeIf { it > 0 }?.let { add(baseLabel(Money.formatIn(currency, it))) }
        num("distance")?.takeIf { it > 0 }?.let { add(distanceLabel(Money.formatIn(currency, it))) }
        num("night")?.takeIf { it > 0 }?.let { add(nightLabel(Money.formatIn(currency, it))) }
        if (obj["min_fare_applied"]?.let { runCatching { it.jsonPrimitive.booleanOrNull }.getOrNull() } == true) add(minFareLabel)
        when (obj["tolls"]?.let { runCatching { it.jsonPrimitive.content }.getOrNull() }) {
            "CUSTOMER" -> add(tollsExtraLabel)
            "INCLUDED" -> add(tollsIncludedLabel)
        }
    }
    return out.takeIf { it.isNotEmpty() }?.joinToString(" · ")
}

@Composable
private fun offerPartsLine(o: BookingOffer): String? {
    val ctx = LocalContext.current
    return parseOfferParts(
        parts = o.parts,
        currency = o.currency,
        baseLabel = { ctx.getString(R.string.gl_bk_part_base, it) },
        distanceLabel = { ctx.getString(R.string.gl_bk_part_distance, it) },
        nightLabel = { ctx.getString(R.string.gl_bk_part_night, it) },
        minFareLabel = stringResource(R.string.gl_bk_part_min_fare),
        tollsExtraLabel = stringResource(R.string.gl_bk_part_tolls_extra),
        tollsIncludedLabel = stringResource(R.string.gl_bk_part_tolls_included),
    )
}

/** ↑/↓ on the other side once a booking is completed (rate_booking; a ↓ needs a reason). Once. */
@Composable
private fun RateOtherSide(vm: BucksViewModel, booking: String) {
    val scope = rememberCoroutineScope()
    var vote by remember { mutableIntStateOf(0) }; var reason by remember { mutableStateOf<String?>(null) }; var comment by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }; var done by remember { mutableStateOf(false) }
    BucksCard {
        Text(stringResource(R.string.gl_bk_rate), style = MaterialTheme.typography.titleMedium)
        if (done) { Muted(stringResource(R.string.gl_rate_buyer_done)); return@BucksCard }
        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            VoteMini(true, vote == 1, null, Modifier.weight(1f)) { vote = if (vote == 1) 0 else 1 }
            VoteMini(false, vote == -1, null, Modifier.weight(1f)) { vote = if (vote == -1) 0 else -1 } }
        if (vote == -1) Box(Modifier.padding(top = 10.dp)) { ReasonChips(reason) { reason = it } }
        if (vote != 0) {
            OutlinedTextField(comment, { comment = it.take(300) }, Modifier.fillMaxWidth().padding(top = 10.dp), placeholder = { Text(stringResource(R.string.g5_comment_optional)) }, minLines = 2)
            PrimaryButton(stringResource(R.string.g5_post_feedback), Modifier.padding(top = 10.dp), enabled = !busy && (vote == 1 || reason != null)) {
                busy = true; scope.launch { runCatching { Phase2.rateBooking(booking, vote, comment.trim(), if (vote == -1) reason else null) }.onSuccess { done = true }.onFailure { vm.toast(errText(it)) }; busy = false } }
        }
    }
}

/** 3 · My bookings, newest first. */
@Composable
fun MyBookingsScreen(vm: BucksViewModel, onBack: () -> Unit, onOpen: (String) -> Unit, onNew: () -> Unit) {
    var rows by remember { mutableStateOf<List<Booking>?>(null) }; var failed by remember { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(retry) { try { rows = Phase2.myBookings(); failed = false } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { failed = true } }
    Column(Modifier.fillMaxSize()) {
        GlassBackHeader(stringResource(R.string.gl_bk_mine), onBack)
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
            val list = rows
            when {
                failed -> LoadFailedBar(kept = false, Modifier.fillMaxWidth().padding(Gutter)) { retry++ }
                list == null -> com.bucks.app.ui.screens.manage.CenteredLoading()
                list.isEmpty() -> Muted(stringResource(R.string.gl_bk_none), Modifier.padding(Gutter))
                else -> list.forEach { b -> ListRow(useLabel(b.use) + " · " + bookingStatusLabel(b.status),
                    listOfNotNull(b.pickupLabel.ifBlank { null }, b.dropLabel.ifBlank { null }).joinToString(" → ").ifBlank { null },
                    leading = { Icon(if (b.use == "PEOPLE") Icons.Rounded.DirectionsCar else Icons.Rounded.LocalShipping, null) },
                    trailing = { (b.finalPrice ?: b.price)?.let { Text(Money.formatIn(b.currency, it), style = MaterialTheme.typography.titleSmall) } }, onClick = { onOpen(b.id) }) }
            }
        }
        PinnedActionBar { PrimaryButton(stringResource(R.string.gl_bk_new_title), onClick = onNew) }
    }
}
