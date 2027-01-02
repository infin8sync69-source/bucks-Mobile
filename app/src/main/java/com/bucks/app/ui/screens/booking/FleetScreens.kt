package com.bucks.app.ui.screens.booking

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.dial
import kotlinx.coroutines.launch

/*
 * Phase 2, owner / admin / driver side (docs/backend/PHASE_2.md; switch app_fleet): bookings for my vehicles, a vehicle's offers
 * set-up (uses, seats, capacity, service areas, rate card), and the fleet dashboard. Vehicle checks are today's: only an ACTIVE
 * vehicle gets offers or jobs; only adults drive.
 */

private fun errText(e: Throwable): String = com.bucks.app.data.friendlyError(e, Str.get(R.string.g5_something_wrong))

/** Bookings for my vehicles, waiting ones first: accept with a driver or decline, start, complete. */
@Composable
fun VehicleJobsScreen(vm: BucksViewModel, onBack: () -> Unit) {
    val scope = rememberCoroutineScope(); val ctx = LocalContext.current
    var rows by remember { mutableStateOf<List<VehicleJob>?>(null) }; var failed by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf<String?>(null) }; var tick by remember { mutableIntStateOf(0) }
    LaunchedEffect(tick) { try { rows = Phase2.vehicleBookings(); failed = false } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { failed = true } }
    LaunchedEffect(Unit) { vm.myListings.refresh() }
    LaunchedEffect(vm.myListings.vehicles) { if (vm.myListings.vehicles.isNotEmpty()) vm.myListings.loadAllVehicleMembers() }
    fun act(id: String, f: suspend () -> Unit) { if (busy != null) return; busy = id; scope.launch { runCatching { f() }.onFailure { vm.toast(errText(it)) }; busy = null; tick++ } }
    val me = vm.social.me?.id
    Column(Modifier.fillMaxSize()) {
        GlassBackHeader(stringResource(R.string.gl_fl_jobs), onBack)
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            val list = rows
            // A failed refresh keeps the jobs on screen, with Try again above them.
            if (failed) LoadFailedBar(kept = !list.isNullOrEmpty(), Modifier.fillMaxWidth()) { tick++ }
            when {
                list == null -> if (!failed) com.bucks.app.ui.screens.manage.CenteredLoading()
                list.isEmpty() -> if (!failed) Muted(stringResource(R.string.gl_fl_no_jobs))
                else -> list.forEach { j ->
                    var driver by remember(j.id) { mutableStateOf(me) }
                    var wait by remember(j.id) { mutableStateOf("") }; var tolls by remember(j.id) { mutableStateOf("") }
                    BucksCard {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(useLabel(j.use) + " · " + j.plate, style = MaterialTheme.typography.titleMedium)
                                Muted(listOfNotNull(j.customerName.ifBlank { null }, listOfNotNull(j.pickupLabel.ifBlank { null }, j.dropLabel.ifBlank { null }).joinToString(" → ").ifBlank { null }).joinToString(" · "))
                            }
                            (j.finalPrice ?: j.price)?.let { Text(Money.formatIn(j.currency, it), style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold)) }
                        }
                        Muted(listOfNotNull(bookingStatusLabel(j.status), if (j.km > 0) "${"%.0f".format(j.km)} km" else null, j.hours?.let { "${"%.1f".format(it)} h" }, j.passengers?.let { stringResource(R.string.gl_bk_seats, it) },
                            (j.goods["description"] as? kotlinx.serialization.json.JsonPrimitive)?.content?.ifBlank { null }, if (j.loadingHelp) stringResource(R.string.gl_bk_helpers, j.helpers) else null).joinToString(" · "), Modifier.padding(top = 6.dp))
                        if (j.notes.isNotBlank()) Text(j.notes, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 6.dp))
                        when (j.status) {
                            "OFFERED" -> {
                                val members = j.vehicleId?.let { vm.myListings.vehicleMembers[it] }.orEmpty()
                                if (members.size > 1) DropdownField(stringResource(R.string.gl_fl_driver), driver, members.map { it.profileId }, { vm.social.nameOf(it) }, { driver = it }, Modifier.padding(top = 10.dp))
                                Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Box(Modifier.weight(1f)) { PrimaryButton(stringResource(R.string.gl_accept), enabled = busy == null) { act(j.id) { Phase2.respond(j.id, true, driver) } } }
                                    Box(Modifier.weight(1f)) { BadButton(stringResource(R.string.gl_decline), enabled = busy == null) { act(j.id) { Phase2.respond(j.id, false, null) } } }
                                }
                            }
                            "BOOKED" -> Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                if (j.driverId == me) Box(Modifier.weight(1f)) { PrimaryButton(stringResource(R.string.gl_fl_start), enabled = busy == null) { act(j.id) { Phase2.start(j.id) } } }
                                Box(Modifier.weight(1f)) { SecondaryButton(stringResource(R.string.gl_bk_call)) { act(j.id) { Phase2.contact(j.id)?.let { dial(ctx, it) } ?: vm.toast(Str.get(R.string.gl_bk_no_contact)) } } }
                            }
                            "IN_PROGRESS" -> if (j.driverId == me) Column(Modifier.padding(top = 10.dp)) {
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    OutlinedTextField(wait, { wait = it.filter(Char::isDigit).take(3) }, Modifier.weight(1f), label = { Text(stringResource(R.string.gl_fl_wait_min)) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                                    OutlinedTextField(tolls, { tolls = it.filter { c -> c.isDigit() || c == '.' }.take(8) }, Modifier.weight(1f), label = { Text(stringResource(R.string.gl_fl_tolls)) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                                }
                                PrimaryButton(stringResource(R.string.gl_fl_complete), Modifier.padding(top = 8.dp), enabled = busy == null) { act(j.id) { Phase2.complete(j.id, wait.toIntOrNull() ?: 0, tolls.toDoubleOrNull() ?: 0.0) } }
                            }
                            else -> {}
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

/** One vehicle's offers set-up: what it does, its service areas and its rate card, with a price preview. */
@Composable
fun VehicleOffersScreen(vm: BucksViewModel, vehicleId: String, onBack: () -> Unit) {
    val scope = rememberCoroutineScope(); val st by vm.state.collectAsState()
    val v = vm.myListings.vehicles.firstOrNull { it.id == vehicleId }
    var uses by remember { mutableStateOf(setOf<String>()) }; var seats by rememberSaveable { mutableStateOf("") }; var capacity by rememberSaveable { mutableStateOf("") }
    var loadedProfile by rememberSaveable(vehicleId) { mutableStateOf(false) }
    var areas by remember { mutableStateOf<List<VehicleArea>?>(null) }; var rates by remember { mutableStateOf<List<VehicleRate>?>(null) }
    var busy by remember { mutableStateOf(false) }; var tick by remember { mutableIntStateOf(0) }
    var editRate by remember { mutableStateOf<VehicleRate?>(null) }; var addArea by remember { mutableStateOf(false) }; var loadFailed by remember { mutableStateOf(false) }
    LaunchedEffect(vehicleId, tick) {
        if (!loadedProfile) {
            runCatching { Phase2.fleetVehicles().firstOrNull { it.id == vehicleId } }.onSuccess { fv ->
                if (fv != null) { uses = fv.uses.toSet(); seats = fv.seats?.toString().orEmpty(); capacity = fv.capacityKg?.toString().orEmpty() }
                loadedProfile = true
            }
        }
        // A failed read keeps what was shown and says so with Try again, never "no areas" / "no rates yet".
        var bad = !loadedProfile
        try { areas = Phase2.areas(vehicleId) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { bad = true }
        try { rates = Phase2.rates(vehicleId) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { bad = true }
        loadFailed = bad
    }
    fun act(f: suspend () -> Unit) { if (busy) return; busy = true; scope.launch { runCatching { f() }.onFailure { vm.toast(errText(it)) }; busy = false; tick++ } }
    val currency = Global.countries?.firstOrNull()?.currency ?: "INR"
    Column(Modifier.fillMaxSize()) {
        GlassBackHeader(stringResource(R.string.gl_fl_offers_title, v?.plate ?: ""), onBack)
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (loadFailed) LoadFailedBar(kept = areas != null || rates != null, Modifier.fillMaxWidth()) { tick++ }
            if (v != null && v.status != "ACTIVE") Notice(stringResource(R.string.gl_fl_not_active))
            SectionTitle(stringResource(R.string.gl_fl_what))
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) { Phase2.USES.forEach { u -> Chip(useLabel(u), selected = u in uses) { uses = if (u in uses) uses - u else uses + u } } }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(seats, { seats = it.filter(Char::isDigit).take(3) }, Modifier.weight(1f), label = { Text(stringResource(R.string.gl_fl_seats)) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                OutlinedTextField(capacity, { capacity = it.filter(Char::isDigit).take(6) }, Modifier.weight(1f), label = { Text(stringResource(R.string.gl_fl_capacity)) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
            }
            SecondaryButton(stringResource(R.string.gl_fl_save), enabled = !busy) { act { Phase2.setVehicleProfile(vehicleId, uses.toList().takeIf { it.isNotEmpty() }, seats.toIntOrNull(), capacity.toIntOrNull(), null); vm.toast(Str.get(R.string.gl_fl_saved)) } }

            SectionTitle(stringResource(R.string.gl_fl_areas))
            areas.orEmpty().forEach { a -> ListRow(a.label.ifBlank { stringResource(R.string.gl_fl_area) }, listOf(stringResource(R.string.gl_fl_radius_km, a.radiusM / 1000), if (a.scope == "CITY") stringResource(R.string.gl_fl_scope_city) else stringResource(R.string.gl_fl_scope_intercity)).joinToString(" · "),
                leading = { Icon(Icons.Rounded.Place, null) }, trailing = { IconButton({ act { Phase2.deleteArea(a.id) } }) { Icon(Icons.Rounded.Delete, stringResource(R.string.g5_remove)) } }) }
            if (areas?.isEmpty() == true) Muted(stringResource(R.string.gl_fl_no_areas))
            SecondaryButton(stringResource(R.string.gl_fl_add_area)) { addArea = true }

            SectionTitle(stringResource(R.string.gl_fl_rates))
            rates.orEmpty().forEach { r -> ListRow(useLabel(r.use), rateLine(r), leading = { Icon(Icons.Rounded.Payments, null) }, onClick = { editRate = r },
                trailing = { IconButton({ act { Phase2.deleteRate(r.id) } }) { Icon(Icons.Rounded.Delete, stringResource(R.string.g5_remove)) } }) }
            if (rates?.isEmpty() == true) Muted(stringResource(R.string.gl_fl_no_rates))
            SecondaryButton(stringResource(R.string.gl_fl_add_rate)) { editRate = VehicleRate("", vehicleId, uses.firstOrNull() ?: "GOODS", currency = currency) }
            Muted(stringResource(R.string.gl_bk_pay_direct))
            Spacer(Modifier.height(16.dp))
        }
    }
    if (addArea) AreaSheet(onDismiss = { addArea = false }) { label, km, scope2 -> addArea = false; act { Phase2.setArea(vehicleId, st.me ?: vm.mePos, km * 1000, scope2, label) } }
    editRate?.let { r -> RateSheet(r, onDismiss = { editRate = null }) { nr -> editRate = null; act { Phase2.setRate(vehicleId, nr) } } }
}

@Composable
private fun rateLine(r: VehicleRate): String = listOfNotNull(
    r.base.takeIf { it > 0 }?.let { Money.formatIn(r.currency, it) + " " + stringResource(R.string.gl_fl_base) },
    r.perKm.takeIf { it > 0 }?.let { Money.formatIn(r.currency, it) + "/km" }, r.perHour.takeIf { it > 0 }?.let { Money.formatIn(r.currency, it) + "/h" },
    r.perDay.takeIf { it > 0 }?.let { Money.formatIn(r.currency, it) + "/" + stringResource(R.string.gl_fl_day) }, r.minFare.takeIf { it > 0 }?.let { stringResource(R.string.gl_fl_min, Money.formatIn(r.currency, it)) }).joinToString(" · ")

/** A service area around where I am now: a name, a radius and whether it covers trips leaving the city. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AreaSheet(onDismiss: () -> Unit, onSave: (String, Int, String) -> Unit) {
    var label by remember { mutableStateOf("") }; var km by remember { mutableStateOf("15") }; var scope by remember { mutableIntStateOf(0) }
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(stringResource(R.string.gl_fl_add_area), style = MaterialTheme.typography.titleLarge)
            Muted(stringResource(R.string.gl_fl_area_here))
            OutlinedTextField(label, { label = it.take(60) }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.gl_fl_area_name)) }, singleLine = true)
            OutlinedTextField(km, { km = it.filter(Char::isDigit).take(4) }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.gl_fl_radius)) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
            SegmentedControl(listOf(stringResource(R.string.gl_fl_scope_city), stringResource(R.string.gl_fl_scope_intercity)), scope, { scope = it })
            PrimaryButton(stringResource(R.string.gl_fl_save), enabled = (km.toIntOrNull() ?: 0) in 1..2000) { onSave(label.trim(), km.toInt(), if (scope == 0) "CITY" else "INTERCITY") }
        }
    }
}

/** The rate card for one use: base, per km, per hour, per day, minimum, waiting, night and empty-return percent, tolls. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun RateSheet(r: VehicleRate, onDismiss: () -> Unit, onSave: (VehicleRate) -> Unit) {
    var use by remember { mutableStateOf(r.use) }
    val fields = remember { mutableStateMapOf<String, String>().apply {
        listOf("base" to r.base, "per_km" to r.perKm, "per_hour" to r.perHour, "per_day" to r.perDay, "min_fare" to r.minFare, "wait_per_min" to r.waitPerMin,
            "night_pct" to r.nightPct, "empty_return_pct" to r.emptyReturnPct).forEach { (k, v) -> put(k, if (v == 0.0) "" else v.toString()) } } }
    var tolls by remember { mutableStateOf(r.tollsToCustomer) }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.gl_fl_rate_title, r.currency), style = MaterialTheme.typography.titleLarge)
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) { Phase2.USES.forEach { u -> Chip(useLabel(u), selected = use == u) { use = u } } }
            val labels = listOf("base" to R.string.gl_fl_f_base, "per_km" to R.string.gl_fl_f_per_km, "per_hour" to R.string.gl_fl_f_per_hour, "per_day" to R.string.gl_fl_f_per_day,
                "min_fare" to R.string.gl_fl_f_min, "wait_per_min" to R.string.gl_fl_f_wait, "night_pct" to R.string.gl_fl_f_night, "empty_return_pct" to R.string.gl_fl_f_empty)
            labels.chunked(2).forEach { pair -> Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { pair.forEach { (k, l) ->
                OutlinedTextField(fields[k].orEmpty(), { fields[k] = it.filter { c -> c.isDigit() || c == '.' }.take(9) }, Modifier.weight(1f), label = { Text(stringResource(l)) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal)) } } }
            Row(Modifier.fillMaxWidth().heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) { Text(stringResource(R.string.gl_fl_tolls_customer), Modifier.weight(1f)); Switch(tolls, { tolls = it }) }
            fun d(k: String) = fields[k]?.toDoubleOrNull() ?: 0.0
            PrimaryButton(stringResource(R.string.gl_fl_save)) { onSave(r.copy(use = use, base = d("base"), perKm = d("per_km"), perHour = d("per_hour"), perDay = d("per_day"), minFare = d("min_fare"),
                waitPerMin = d("wait_per_min"), nightPct = d("night_pct"), emptyReturnPct = d("empty_return_pct"), tollsToCustomer = tolls)) }
        }
    }
}

/** The fleet dashboard for vehicles I own: vehicles, drivers, jobs and what each collected (Bucks pays nothing out; it holds nothing). */
@Composable
fun FleetScreen(vm: BucksViewModel, onBack: () -> Unit, onVehicle: (String) -> Unit) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var vehicles by remember { mutableStateOf<List<FleetVehicle>?>(null) }; var drivers by remember { mutableStateOf<List<FleetDriver>?>(null) }
    var jobs by remember { mutableStateOf<List<FleetJob>?>(null) }; var payouts by remember { mutableStateOf<List<FleetPayout>?>(null) }; var failed by remember { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(retry) {
        var bad = false
        try { vehicles = Phase2.fleetVehicles() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { bad = true }
        try { drivers = Phase2.fleetDrivers() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { bad = true }
        try { jobs = Phase2.fleetJobs() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { bad = true }
        try { payouts = Phase2.fleetPayouts() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { bad = true }
        failed = bad
    }
    Column(Modifier.fillMaxSize()) {
        GlassBackHeader(stringResource(R.string.gl_fl_fleet), onBack)
        SegmentedControl(listOf(stringResource(R.string.gl_fl_t_vehicles), stringResource(R.string.gl_fl_t_drivers), stringResource(R.string.gl_fl_t_jobs), stringResource(R.string.gl_fl_t_payouts)), tab, { tab = it }, Modifier.padding(horizontal = Gutter))
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(top = 8.dp)) {
            if (failed) LoadFailedBar(kept = vehicles != null, Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) { retry++ }
            when (tab) {
                0 -> vehicles?.forEach { v -> ListRow("${kindLabel(v.kind)} · ${v.plate}", listOfNotNull(v.status, if (v.online) stringResource(R.string.gl_fl_online) else null,
                    stringResource(R.string.gl_fl_jobs_30d, v.jobs30d), perCurrency(v.earned30d).ifBlank { null }, stringResource(R.string.gl_fl_setup, v.areas, v.rates)).joinToString(" · "),
                    leading = { Icon(Icons.Rounded.LocalShipping, null) }, onClick = { onVehicle(v.id) }) } ?: run { if (!failed) com.bucks.app.ui.screens.manage.CenteredLoading() }
                1 -> drivers?.forEach { d -> ListRow(d.name, listOfNotNull(d.plate, d.role, if (d.online) stringResource(R.string.gl_fl_online) else null, stringResource(R.string.gl_fl_jobs_30d, d.jobs30d), perCurrency(d.earned30d).ifBlank { null }).joinToString(" · "),
                    leading = { Avatar(initials(d.name.ifBlank { "?" }), size = 40) }) } ?: run { if (!failed) com.bucks.app.ui.screens.manage.CenteredLoading() }
                2 -> jobs?.forEach { j -> ListRow("${j.plate} · ${j.status}", listOfNotNull(j.driverName, j.km?.let { "${"%.0f".format(it)} km" }, j.at.take(10)).joinToString(" · "),
                    leading = { Icon(if (j.source == "BOOKING") Icons.Rounded.EventAvailable else Icons.Rounded.DirectionsCar, null) },
                    trailing = { j.amount?.let { Text(Money.formatIn(j.currency, it), style = MaterialTheme.typography.titleSmall) } }) } ?: run { if (!failed) com.bucks.app.ui.screens.manage.CenteredLoading() }
                else -> { Muted(stringResource(R.string.gl_fl_payouts_note), Modifier.padding(horizontal = Gutter, vertical = 6.dp))
                    payouts?.forEach { p -> ListRow("${p.plate} · ${p.driverName ?: "—"}", stringResource(R.string.gl_fl_jobs_count, p.jobs), leading = { Icon(Icons.Rounded.Payments, null) },
                        trailing = { Text(Money.formatIn(p.currency, p.gross), style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.ExtraBold)) }) } ?: run { if (!failed) com.bucks.app.ui.screens.manage.CenteredLoading() } }
            }
        }
    }
}
