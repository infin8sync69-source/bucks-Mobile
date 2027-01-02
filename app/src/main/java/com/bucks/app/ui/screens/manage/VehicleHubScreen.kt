package com.bucks.app.ui.screens.manage

import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.screens.RoutePoints
import com.bucks.app.ui.screens.ago
import com.bucks.app.ui.screens.booking.bookingStatusLabel
import com.bucks.app.ui.screens.booking.useLabel
import com.bucks.app.ui.screens.commerce.rupees
import com.bucks.app.ui.screens.isVehicleJobActive
import com.bucks.app.ui.theme.status
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

enum class VehicleHubTab(@StringRes val labelRes: Int) {
    VEHICLES(R.string.vh_tab_vehicles),
    JOBS(R.string.vh_tab_jobs),
    EARNINGS(R.string.vh_tab_earnings),
}

/**
 * Combined Vehicle, Delivery Jobs, Earnings, and Fleet Hub.
 * Consolidates the legacy Vehicles, Vehicle Stats, Vehicle Jobs, Fleet, and Earnings views
 * into one minimal 3-tab control deck accessible in one tap from YouHub, Home, or OnlineSheet.
 */
@Composable
fun VehicleHubScreen(
    vm: BucksViewModel,
    initialTab: VehicleHubTab = VehicleHubTab.VEHICLES,
    onBack: () -> Unit,
    onEdit: (id: String?) -> Unit = { vm.open(Routes.vehicleEdit(it)) },
    onMembers: (vehicleId: String) -> Unit = { vm.open(Routes.members("v:$it")) },
    onVehicleOffers: (vehicleId: String) -> Unit = { vm.open(Routes.vehicleOffers(it)) },
) {
    val s by vm.state.collectAsState()
    val m = vm.myListings
    val scope = rememberCoroutineScope()
    val meId = vm.social.me?.id
    val fleetEnabled = Features.has(Features.FLEET)

    var tab by rememberSaveable(initialTab) { mutableStateOf(initialTab) }
    var refreshTick by remember { mutableIntStateOf(0) }
    var deliveryTasks by remember { mutableStateOf<List<TaskGeoRow>>(emptyList()) }
    var tasksLoaded by remember { mutableStateOf(!vm.social.enabled) }
    var bookings by remember { mutableStateOf<List<VehicleJob>>(emptyList()) }
    var fleetDrivers by remember { mutableStateOf<List<FleetDriver>>(emptyList()) }
    var fleetPayouts by remember { mutableStateOf<List<FleetPayout>>(emptyList()) }
    // A failed read keeps what was shown and says "couldn't load" with Try again, never "no jobs yet".
    var jobsFailed by remember { mutableStateOf(false) }; var fleetFailed by remember { mutableStateOf(false) }
    var acceptTarget by remember { mutableStateOf<VehicleJob?>(null) }
    var completeTarget by remember { mutableStateOf<VehicleJob?>(null) }

    val openAttachVehicle = {
        if (!vm.social.enabled || ProState.isPro) onEdit(null) else vm.open(Routes.PRO_ONBOARD)
    }

    LaunchedEffect(meId, refreshTick) {
        m.refresh()
        m.refreshStats()
        if (vm.social.enabled && meId != null) {
            var jobs = false; var fleet = false
            try { deliveryTasks = Backend.myDeliveryTasks(meId, 40) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { jobs = true }
            tasksLoaded = true
            if (fleetEnabled) {
                try { bookings = Phase2.vehicleBookings() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { jobs = true }
                try { fleetDrivers = Phase2.fleetDrivers() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { fleet = true }
                try { fleetPayouts = Phase2.fleetPayouts() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { fleet = true }
            }
            jobsFailed = jobs; fleetFailed = fleet
        } else {
            tasksLoaded = true
        }
    }

    val totalEarned = if (vm.social.enabled) m.stats.sumOf { it.earnings } else s.earnings
    val totalCompleted = if (vm.social.enabled) m.stats.sumOf { it.completed } else s.rides.size
    val totalKm = m.stats.sumOf { it.km }
    val totalAccepted = m.stats.sumOf { it.accepted }
    val totalRejected = m.stats.sumOf { it.rejected }
    val actionableJobs = bookings.count { isVehicleJobActive(it.status) } +
        (if (s.driverRide != null) 1 else 0)

    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar(
            title = androidx.compose.ui.res.stringResource(R.string.vh_title),
            onBack = onBack,
            actions = {
                IconButton(onClick = { refreshTick++ }) {
                    Icon(Icons.Rounded.Refresh, androidx.compose.ui.res.stringResource(R.string.g7_cd_refresh))
                }
                IconButton(onClick = openAttachVehicle) {
                    Icon(Icons.Rounded.Add, androidx.compose.ui.res.stringResource(R.string.vh_btn_attach))
                }
            }
        )

        LazyColumn(
            modifier = Modifier.weight(1f),
            contentPadding = PaddingValues(horizontal = Gutter, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // 1. Live Duty Control + Pro Banner
            item {
                DutyControlCard(
                    vm = vm,
                    vehicles = m.vehicles,
                    driverRide = s.driverRide,
                    online = vm.dispatch.online || (!vm.dispatch.enabled && s.vehicleOnline),
                    activeVehicle = vm.dispatch.vehicle ?: m.vehicles.firstOrNull { it.status == "ACTIVE" },
                    hasPro = !vm.social.enabled || ProState.isPro,
                    onAttach = openAttachVehicle,
                    onUnlockPro = { vm.open(Routes.PRO_ONBOARD) },
                    onResumeDelivery = { vm.open(Routes.HOME) }
                )
            }

            // 2. Compact 30-day KPI Summary Strip
            item {
                VehicleKpiStrip(
                    earned = totalEarned,
                    trips = totalCompleted,
                    km = totalKm,
                    accepted = totalAccepted,
                    rejected = totalRejected
                )
            }

            // 3. Minimal 3-Segment View Switcher
            item {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    VehicleHubTab.entries.forEach { t ->
                        val count = when (t) {
                            VehicleHubTab.VEHICLES -> m.vehicles.size
                            VehicleHubTab.JOBS -> actionableJobs + deliveryTasks.size
                            VehicleHubTab.EARNINGS -> 0
                        }
                        val label = androidx.compose.ui.res.stringResource(t.labelRes) +
                            if (count > 0) " ($count)" else ""
                        Chip(
                            text = label,
                            selected = tab == t,
                            onClick = { tab = t }
                        )
                    }
                }
            }

            // 4. Tab Content
            when (tab) {
                VehicleHubTab.VEHICLES -> {
                    when {
                        m.loading && !m.loaded -> item { CenteredLoading() }
                        m.error != null && !m.loaded -> item { LoadError(m.error!!) { refreshTick++ } }
                        m.vehicles.isEmpty() -> item {
                            BucksCard {
                                InfoRow(
                                    Icons.Rounded.TwoWheeler,
                                    androidx.compose.ui.res.stringResource(R.string.g5_veh_none),
                                    androidx.compose.ui.res.stringResource(R.string.g5_veh_none_body)
                                )
                                PrimaryButton(
                                    if (!vm.social.enabled || ProState.isPro) androidx.compose.ui.res.stringResource(R.string.vh_btn_attach)
                                    else androidx.compose.ui.res.stringResource(R.string.vh_btn_unlock_pro),
                                    Modifier.padding(top = 12.dp),
                                    onClick = openAttachVehicle
                                )
                            }
                        }
                        else -> {
                            items(m.vehicles, key = { it.id }) { v ->
                                val owner = m.ownsVehicle(v.id)
                                val docsCount = m.vehicleDocs[v.id].orEmpty().size
                                val stat = m.stats.firstOrNull { it.vehicleId == v.id }
                                HubVehicleCard(
                                    v = v,
                                    owner = owner,
                                    docsCount = docsCount,
                                    stat = stat,
                                    fleetEnabled = fleetEnabled,
                                    onEdit = { onEdit(v.id) },
                                    onMembers = { onMembers(v.id) },
                                    onOffers = { onVehicleOffers(v.id) }
                                )
                            }
                            item {
                                SecondaryButton(
                                    androidx.compose.ui.res.stringResource(R.string.vh_btn_attach),
                                    onClick = openAttachVehicle
                                )
                            }
                        }
                    }
                }

                VehicleHubTab.JOBS -> {
                    if (jobsFailed) item { LoadFailedBar(kept = deliveryTasks.isNotEmpty() || bookings.isNotEmpty(), Modifier.fillMaxWidth()) { refreshTick++ } }
                    val dr = s.driverRide
                    if (dr != null) {
                        item {
                            SectionTitle(androidx.compose.ui.res.stringResource(R.string.vh_jobs_live))
                        }
                        item {
                            BucksCard(tint = true, onClick = { vm.open(Routes.HOME) }) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Avatar(icon = Icons.Rounded.TwoWheeler, size = 44)
                                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                        Text(
                                            dr.dropAt.ifBlank { androidx.compose.ui.res.stringResource(R.string.g7_drv_delivery) },
                                            style = MaterialTheme.typography.titleSmall,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                        Muted("${dr.status.name.lowercase().replace('_', ' ').replaceFirstChar { it.uppercase() }} · ${rupees(dr.fare)}")
                                    }
                                    SmallButton(androidx.compose.ui.res.stringResource(R.string.vh_btn_resume)) { vm.open(Routes.HOME) }
                                }
                            }
                        }
                    }

                    val liveBookings = bookings.filter { isVehicleJobActive(it.status) }
                    if (liveBookings.isNotEmpty()) {
                        if (dr == null) {
                            item { SectionTitle(androidx.compose.ui.res.stringResource(R.string.vh_jobs_live)) }
                        }
                        items(liveBookings, key = { "bk-${it.id}" }) { job ->
                            VehicleBookingActionCard(
                                job = job,
                                onDecline = {
                                    scope.launch {
                                        runCatching { Phase2.respond(job.id, false, null) }
                                            .onSuccess { refreshTick++ }
                                            .onFailure { vm.toast(com.bucks.app.data.friendlyError(it, Str.get(R.string.g5_something_wrong))) }
                                    }
                                },
                                onAccept = { acceptTarget = job },
                                onStart = {
                                    scope.launch {
                                        runCatching { Phase2.start(job.id) }
                                            .onSuccess { refreshTick++ }
                                            .onFailure { vm.toast(com.bucks.app.data.friendlyError(it, Str.get(R.string.g5_something_wrong))) }
                                    }
                                },
                                onComplete = { completeTarget = job }
                            )
                        }
                    }

                    val pastBookings = bookings.filterNot { isVehicleJobActive(it.status) }
                    val hasHistory = deliveryTasks.isNotEmpty() || pastBookings.isNotEmpty() || s.rides.isNotEmpty()
                    if (!tasksLoaded) {
                        item { CenteredLoading() }
                    } else if (!jobsFailed && !hasHistory && dr == null && liveBookings.isEmpty()) {
                        item {
                            BucksCard {
                                InfoRow(
                                    Icons.Rounded.DirectionsCar,
                                    androidx.compose.ui.res.stringResource(R.string.vh_tab_jobs),
                                    androidx.compose.ui.res.stringResource(R.string.vh_jobs_empty)
                                )
                            }
                        }
                    } else if (hasHistory) {
                        item {
                            SectionTitle(androidx.compose.ui.res.stringResource(R.string.vh_jobs_history))
                        }
                        items(deliveryTasks, key = { "t-${it.id}" }) { t ->
                            DeliveryTaskCard(t)
                        }
                        items(pastBookings, key = { "pb-${it.id}" }) { job ->
                            VehicleBookingActionCard(job = job)
                        }
                        if (!vm.social.enabled) {
                            items(s.rides, key = { "r-${it.id}" }) { r ->
                                BucksCard {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Icon(r.kind.icon, null, tint = MaterialTheme.colorScheme.primary)
                                        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                            Text(r.dest.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            Muted(r.status.name.lowercase().replaceFirstChar { it.uppercase() })
                                        }
                                        Text(Money.format(r.fare), style = MaterialTheme.typography.titleMedium)
                                    }
                                }
                            }
                        }
                    }
                }

                VehicleHubTab.EARNINGS -> {
                    if (fleetFailed) item { LoadFailedBar(kept = fleetDrivers.isNotEmpty() || fleetPayouts.isNotEmpty(), Modifier.fillMaxWidth()) { refreshTick++ } }
                    item {
                        BucksCard(tint = true) {
                            Muted(androidx.compose.ui.res.stringResource(R.string.vh_earn_today))
                            Text(
                                rupees(if (vm.social.enabled && totalEarned > s.earnings) totalEarned else s.earnings),
                                style = MaterialTheme.typography.displaySmall,
                                modifier = Modifier.padding(top = 2.dp)
                            )
                            Muted(androidx.compose.ui.res.stringResource(R.string.g7_pro_no_cut), Modifier.padding(top = 2.dp))
                        }
                    }

                    if (m.stats.isNotEmpty()) {
                        item {
                            SectionTitle(androidx.compose.ui.res.stringResource(R.string.vh_earn_30d_title))
                        }
                        items(m.stats, key = { "st-${it.vehicleId}" }) { vStat ->
                            BucksCard {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)) {
                                        Text(vStat.model.ifBlank { vStat.plate }, style = MaterialTheme.typography.titleSmall)
                                        Muted("${vStat.plate} · ${vehicleKindLabel(vStat.kind)}")
                                    }
                                    Text(rupees(vStat.earnings), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
                                }
                                Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                    PillGood("${vStat.completed} completed")
                                    PillGrey("${round1(vStat.km)} km")
                                    if (vStat.accepted + vStat.rejected > 0) {
                                        PillGrey(androidx.compose.ui.res.stringResource(R.string.vh_accept_rate, vStat.accepted, vStat.rejected))
                                    }
                                }
                            }
                        }
                    } else {
                        item {
                            BucksCard {
                                Muted(androidx.compose.ui.res.stringResource(R.string.vh_earn_no_stats))
                            }
                        }
                    }

                    if (m.vehicles.isNotEmpty()) {
                        item {
                            SectionTitle(androidx.compose.ui.res.stringResource(R.string.g7_pro_vehicle_docs))
                        }
                        items(m.vehicles, key = { "doc-${it.id}" }) { v ->
                            val docs = m.vehicleDocs[v.id].orEmpty()
                            BucksCard(onClick = { onEdit(v.id) }) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Icon(Icons.Rounded.VerifiedUser, null, tint = MaterialTheme.colorScheme.primary)
                                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                        Text("${v.model.ifBlank { vehicleKindLabel(v.kind) }} · ${v.plate}", style = MaterialTheme.typography.titleSmall)
                                        Muted("${docs.size} documents uploaded")
                                    }
                                    when (v.status) {
                                        "ACTIVE" -> PillGood(androidx.compose.ui.res.stringResource(R.string.g5_veh_active))
                                        "SUSPENDED" -> PillBad(androidx.compose.ui.res.stringResource(R.string.g5_veh_suspended))
                                        else -> PillWarn(androidx.compose.ui.res.stringResource(R.string.g5_veh_checking))
                                    }
                                }
                            }
                        }
                    }

                    if (fleetEnabled && fleetDrivers.isNotEmpty()) {
                        item { SectionTitle(androidx.compose.ui.res.stringResource(R.string.vh_earn_fleet_drivers)) }
                        items(fleetDrivers, key = { "${it.profileId}-${it.vehicleId}" }) { d ->
                            BucksCard {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)) {
                                        Text(d.name, style = MaterialTheme.typography.titleSmall)
                                        Muted("${d.plate} · ${d.role.lowercase()}" + if (d.online) " · online" else "")
                                    }
                                    Column(horizontalAlignment = Alignment.End) {
                                        Text("${d.jobs30d} trips", style = MaterialTheme.typography.labelLarge)
                                        perCurrency(d.earned30d).takeIf { it.isNotBlank() }?.let { Muted(it) }
                                    }
                                }
                            }
                        }
                    }

                    if (fleetEnabled && fleetPayouts.isNotEmpty()) {
                        item { SectionTitle(androidx.compose.ui.res.stringResource(R.string.vh_earn_fleet_payouts)) }
                        item { Muted(androidx.compose.ui.res.stringResource(R.string.gl_fl_payouts_note)) }
                        items(fleetPayouts, key = { "${it.vehicleId}-${it.driverId}-${it.currency}" }) { p ->
                            BucksCard {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)) {
                                        Text(p.driverName?.ifBlank { null } ?: p.plate, style = MaterialTheme.typography.titleSmall)
                                        Muted("${p.plate} · ${p.jobs} jobs")
                                    }
                                    Text(Money.formatIn(p.currency, p.gross), style = MaterialTheme.typography.titleMedium)
                                }
                            }
                        }
                    }
                }
            }

            item { Spacer(Modifier.height(24.dp)) }
        }
    }

    acceptTarget?.let { job ->
        DriverPickDialog(
            vm = vm,
            vehicleId = job.vehicleId,
            onDismiss = { acceptTarget = null },
            onPick = { driverId ->
                acceptTarget = null
                scope.launch {
                    runCatching { Phase2.respond(job.id, true, driverId) }
                        .onSuccess { refreshTick++ }
                        .onFailure { vm.toast(com.bucks.app.data.friendlyError(it, Str.get(R.string.g5_something_wrong))) }
                }
            }
        )
    }

    completeTarget?.let { job ->
        CompleteJobDialog(
            onDismiss = { completeTarget = null },
            onComplete = { waitMin, tolls ->
                completeTarget = null
                scope.launch {
                    runCatching { Phase2.complete(job.id, waitMin, tolls) }
                        .onSuccess { refreshTick++ }
                        .onFailure { vm.toast(com.bucks.app.data.friendlyError(it, Str.get(R.string.g5_something_wrong))) }
                }
            }
        )
    }
}

@Composable
private fun DutyControlCard(
    vm: BucksViewModel,
    vehicles: List<VehicleRow>,
    driverRide: DriverRide?,
    online: Boolean,
    activeVehicle: VehicleRow?,
    hasPro: Boolean,
    onAttach: () -> Unit,
    onUnlockPro: () -> Unit,
    onResumeDelivery: () -> Unit,
) {
    BucksCard(tint = online || driverRide != null) {
        if (driverRide != null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Avatar(icon = Icons.Rounded.TwoWheeler, size = 46)
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                    Text(androidx.compose.ui.res.stringResource(R.string.vh_duty_live_delivery), style = MaterialTheme.typography.titleSmall)
                    Muted("${driverRide.dropAt.ifBlank { driverRide.pickupAt }} · ${rupees(driverRide.fare)}")
                }
                SmallButton(androidx.compose.ui.res.stringResource(R.string.vh_btn_resume), onClick = onResumeDelivery)
            }
        } else {
            val leadVehicle = activeVehicle ?: vehicles.firstOrNull()
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier.size(44.dp).clip(CircleShape)
                        .background(if (online) MaterialTheme.status.goodTint else MaterialTheme.colorScheme.surfaceContainerHigh),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        leadVehicle?.let { vehicleIcon(it.kind) } ?: Icons.Rounded.TwoWheeler,
                        null,
                        tint = if (online) MaterialTheme.status.good else MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                    Text(
                        when {
                            leadVehicle != null -> "${leadVehicle.model.ifBlank { vehicleKindLabel(leadVehicle.kind) }} · ${leadVehicle.plate}"
                            else -> androidx.compose.ui.res.stringResource(R.string.vh_btn_attach)
                        },
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Muted(
                        when {
                            online -> androidx.compose.ui.res.stringResource(R.string.vh_duty_online)
                            !hasPro -> androidx.compose.ui.res.stringResource(R.string.vh_duty_no_active)
                            activeVehicle != null -> androidx.compose.ui.res.stringResource(R.string.vh_duty_offline)
                            leadVehicle != null -> androidx.compose.ui.res.stringResource(R.string.g5_veh_checking)
                            else -> androidx.compose.ui.res.stringResource(R.string.vh_duty_offline)
                        }
                    )
                }
                when {
                    leadVehicle == null -> SmallButton(androidx.compose.ui.res.stringResource(R.string.vh_btn_attach), onClick = onAttach)
                    !hasPro -> SmallButton(androidx.compose.ui.res.stringResource(R.string.vh_btn_unlock_pro), onClick = onUnlockPro)
                    online -> SmallButton(androidx.compose.ui.res.stringResource(R.string.g7_drv_offline), tonal = true) { vm.setOnline(false) }
                    activeVehicle != null -> SmallButton(androidx.compose.ui.res.stringResource(R.string.vh_btn_go_online)) { vm.setOnline(true, activeVehicle.plate) }
                    else -> PillWarn(androidx.compose.ui.res.stringResource(R.string.g5_veh_checking))
                }
            }
        }
    }
}

@Composable
private fun VehicleKpiStrip(earned: Int, trips: Int, km: Double, accepted: Int, rejected: Int) {
    BucksCard {
        Row(Modifier.fillMaxWidth()) {
            HubStatCell(rupees(earned), androidx.compose.ui.res.stringResource(R.string.vh_kpi_earned))
            HubStatCell("$trips", androidx.compose.ui.res.stringResource(R.string.vh_kpi_trips))
            HubStatCell("${round1(km)} km", androidx.compose.ui.res.stringResource(R.string.vh_kpi_distance))
        }
        if (accepted + rejected > 0) {
            Divider(Modifier.padding(vertical = 8.dp))
            Muted(androidx.compose.ui.res.stringResource(R.string.vh_accept_rate, accepted, rejected))
        }
    }
}

@Composable
private fun RowScope.HubStatCell(value: String, label: String) =
    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(value, style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold))
        Muted(label)
    }

@Composable
private fun HubVehicleCard(
    v: VehicleRow,
    owner: Boolean,
    docsCount: Int,
    stat: VehicleStat?,
    fleetEnabled: Boolean,
    onEdit: () -> Unit,
    onMembers: () -> Unit,
    onOffers: () -> Unit,
) {
    BucksCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            VehicleArtwork(v.kind, width = 70.dp, height = 50.dp)
            Column(Modifier.weight(1f).padding(start = 12.dp)) {
                Text(v.model.ifBlank { vehicleKindLabel(v.kind) }, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Muted("${v.plate} · ${vehicleKindLabel(v.kind)}")
            }
            when (v.status) {
                "ACTIVE" -> PillGood(androidx.compose.ui.res.stringResource(R.string.g5_veh_active))
                "SUSPENDED" -> PillBad(androidx.compose.ui.res.stringResource(R.string.g5_veh_suspended))
                else -> PillWarn(androidx.compose.ui.res.stringResource(R.string.g5_veh_checking))
            }
        }
        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (v.basePrice != null || v.perKmPrice != null) {
                PillGrey(androidx.compose.ui.res.stringResource(R.string.vh_rate_summary, v.basePrice ?: 20, v.perKmPrice ?: 8))
            }
            PillGrey("$docsCount docs")
            stat?.takeIf { it.completed > 0 }?.let {
                PillGood("${it.completed} trips · ${rupees(it.earnings)}")
            }
        }
        if (owner) {
            Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SmallButton(androidx.compose.ui.res.stringResource(R.string.g5_veh_edit), tonal = true, onClick = onEdit)
                SmallButton(androidx.compose.ui.res.stringResource(R.string.g5_veh_drivers), tonal = true, onClick = onMembers)
                if (fleetEnabled) {
                    SmallButton(androidx.compose.ui.res.stringResource(R.string.gl_fl_offers_btn), tonal = true, onClick = onOffers)
                }
            }
        }
    }
}

@Composable
private fun DeliveryTaskCard(t: TaskGeoRow) {
    BucksCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            PillPurple(androidx.compose.ui.res.stringResource(R.string.vh_jobs_delivery_badge))
            Spacer(Modifier.width(8.dp))
            Muted("${ago(t.createdAt)} · ${round1(t.km)} km", Modifier.weight(1f))
            Text(rupees(t.fare), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
        }
        Spacer(Modifier.height(8.dp))
        RoutePoints(
            pickup = t.pickupLabel.ifBlank { androidx.compose.ui.res.stringResource(R.string.g5_pickup_point) },
            drop = t.dropLabel.ifBlank { androidx.compose.ui.res.stringResource(R.string.g5_drop_point) }
        )
        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            when (t.status) {
                "COMPLETED", "PAID" -> PillGood(t.status.lowercase().replaceFirstChar { it.uppercase() })
                "CANCELLED", "NO_DRIVER" -> PillBad(t.status.lowercase().replace('_', ' ').replaceFirstChar { it.uppercase() })
                else -> PillWarn(t.status.lowercase().replace('_', ' ').replaceFirstChar { it.uppercase() })
            }
        }
    }
}

@Composable
private fun VehicleBookingActionCard(
    job: VehicleJob,
    onDecline: () -> Unit = {},
    onAccept: () -> Unit = {},
    onStart: () -> Unit = {},
    onComplete: () -> Unit = {},
) {
    BucksCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            PillGrey(useLabel(job.use))
            Spacer(Modifier.width(8.dp))
            Text(job.plate.ifBlank { androidx.compose.ui.res.stringResource(R.string.vh_jobs_booking_badge) }, style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
            (job.finalPrice ?: job.price)?.let { Text(Money.formatIn(job.currency, it), style = MaterialTheme.typography.titleMedium) }
        }
        RoutePoints(
            pickup = job.pickupLabel.ifBlank { androidx.compose.ui.res.stringResource(R.string.g5_pickup_point) },
            drop = job.dropLabel.ifBlank { androidx.compose.ui.res.stringResource(R.string.g5_drop_point) },
            modifier = Modifier.padding(top = 8.dp)
        )
        Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Muted(bookingStatusLabel(job.status) + if (job.customerName.isNotBlank()) " · ${job.customerName}" else "", Modifier.weight(1f))
            when (job.status) {
                "OFFERED" -> Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SmallButton(androidx.compose.ui.res.stringResource(R.string.vh_btn_decline), tonal = true, onClick = onDecline)
                    SmallButton(androidx.compose.ui.res.stringResource(R.string.vh_btn_accept), onClick = onAccept)
                }
                "BOOKED" -> SmallButton(androidx.compose.ui.res.stringResource(R.string.gl_fl_start), onClick = onStart)
                "IN_PROGRESS" -> SmallButton(androidx.compose.ui.res.stringResource(R.string.gl_fl_complete), onClick = onComplete)
            }
        }
    }
}

@Composable
private fun DriverPickDialog(vm: BucksViewModel, vehicleId: String?, onDismiss: () -> Unit, onPick: (String?) -> Unit) {
    val members = vehicleId?.let { vm.myListings.vehicleMembers[it] }.orEmpty()
    LaunchedEffect(vehicleId) { vehicleId?.let { vm.myListings.loadVehicleMembers(it) } }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(androidx.compose.ui.res.stringResource(R.string.gl_fl_driver)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                TextButton({ onPick(null) }, Modifier.fillMaxWidth()) {
                    Text(vm.social.me?.name ?: androidx.compose.ui.res.stringResource(R.string.g6_role_owner))
                }
                members.forEach { m ->
                    TextButton({ onPick(m.profileId) }, Modifier.fillMaxWidth()) {
                        Text(vm.social.nameOf(m.profileId))
                    }
                }
            }
        },
        confirmButton = { TextButton(onDismiss) { Text(androidx.compose.ui.res.stringResource(R.string.g6_cancel)) } }
    )
}

@Composable
private fun CompleteJobDialog(onDismiss: () -> Unit, onComplete: (Int, Double) -> Unit) {
    var wait by remember { mutableStateOf("0") }
    var tolls by remember { mutableStateOf("0") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(androidx.compose.ui.res.stringResource(R.string.gl_fl_complete)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = wait,
                    onValueChange = { wait = it.filter(Char::isDigit).take(4) },
                    label = { Text(androidx.compose.ui.res.stringResource(R.string.gl_fl_wait_min)) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = tolls,
                    onValueChange = { tolls = it.filter { ch: Char -> ch.isDigit() || ch == '.' }.take(8) },
                    label = { Text(androidx.compose.ui.res.stringResource(R.string.gl_fl_tolls)) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
            }
        },
        confirmButton = {
            TextButton({ onComplete(wait.toIntOrNull() ?: 0, tolls.toDoubleOrNull() ?: 0.0) }) {
                Text(androidx.compose.ui.res.stringResource(R.string.gl_fl_complete))
            }
        },
        dismissButton = { TextButton(onDismiss) { Text(androidx.compose.ui.res.stringResource(R.string.g6_cancel)) } }
    )
}

private fun round1(km: Double): String = String.format(java.util.Locale.US, "%.1f", ((km * 10).roundToInt() / 10.0))
