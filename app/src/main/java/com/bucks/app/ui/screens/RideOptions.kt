package com.bucks.app.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.LatLng
import com.bucks.app.data.Money
import com.bucks.app.data.RideOption
import com.bucks.app.data.VehicleKind
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.Chip
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.SmallButton
import com.bucks.app.ui.components.icon
import kotlinx.coroutines.delay

/** Keeps nearby online vehicles (all kinds when [kind] is null) synced every 15s while picker screens are open. */
@Composable
fun RideOptionsRefresher(vm: BucksViewModel, at: LatLng, kind: VehicleKind? = null) {
    LaunchedEffect(kind, at.lat, at.lng) {
        while (true) {
            vm.dispatch.loadRideOptions(at, kind)
            delay(15_000)
        }
    }
}

/**
 * Dynamic CTA text:
 * - 1 picked -> "Ring ••8247 · ₹XX" (using that vehicle's own pricing)
 * - 2+ picked -> "Ring 2 picked"
 * - 0 picked -> "Ring all N nearby · First to accept"
 */
@Composable
fun rideBookTitle(vm: BucksViewModel, kind: VehicleKind, km: Double = 0.0): String? {
    val all = vm.dispatch.rideOptions.count { it.vehicle == kind }
    val picked = vm.dispatch.pickedOptions.filter { it.vehicle == kind }
    return when {
        picked.size == 1 -> {
            val one = picked.first()
            val fareText = if (km > 0) Money.format(one.fare(km)) else "${Money.format(one.base)}+${Money.format(one.perKm)}/km"
            stringResource(R.string.ride_ring_one_fmt, one.plate.ifBlank { one.model.ifBlank { kind.label } }, fareText)
        }
        picked.size > 1 -> pluralStringResource(R.plurals.gr_ring_picked, picked.size, picked.size)
        all > 0 -> stringResource(R.string.ride_ring_all_fmt, all)
        else -> null
    }
}

private enum class RideSort { NEAREST, CHEAPEST }

/**
 * Nearby online vehicles for [kind] with live per-vehicle pricing (base + ₹/km) and exact trip fare.
 * Users can sort by Nearest or Lowest price, multi-select preferred drivers, tap Book on one specific
 * vehicle, or leave none selected to ring all nearby vehicles (first to accept picks up).
 */
@Composable
fun RideOptionsList(
    vm: BucksViewModel,
    kind: VehicleKind,
    km: Double,
    modifier: Modifier = Modifier,
    onBookSingle: ((RideOption) -> Unit)? = null,
) {
    val raw = vm.dispatch.rideOptions.filter { it.vehicle == kind }
    val picks = vm.dispatch.picks
    var sort by remember { mutableStateOf(RideSort.NEAREST) }
    val options = remember(raw, sort, km) {
        when (sort) {
            RideSort.NEAREST -> raw.sortedBy { it.distanceM }
            RideSort.CHEAPEST -> raw.sortedWith(compareBy({ it.fare(km) }, { it.distanceM }))
        }
    }
    if (options.isEmpty()) return

    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(
                stringResource(R.string.gr_free_near, options.size),
                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold),
                modifier = Modifier.weight(1f)
            )
            if (picks.isNotEmpty()) {
                TextButton(onClick = { vm.dispatch.clearPicks() }) {
                    Text(stringResource(R.string.gr_clear))
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Chip(stringResource(R.string.ride_sort_nearest), selected = sort == RideSort.NEAREST) { sort = RideSort.NEAREST }
            Chip(stringResource(R.string.ride_sort_cheapest), selected = sort == RideSort.CHEAPEST) { sort = RideSort.CHEAPEST }
        }
        Muted(
            if (picks.isEmpty()) stringResource(R.string.gr_hint_all)
            else pluralStringResource(R.plurals.gr_hint_some, picks.size, picks.size)
        )
        val list = @Composable {
            options.forEach { o ->
                OptionRow(
                    vm = vm,
                    o = o,
                    on = o.pick in picks,
                    km = km,
                    onBookSingle = onBookSingle?.let { cb -> { vm.dispatch.selectOnly(o.pick); cb(o) } }
                )
            }
        }
        if (options.size > 3) {
            Column(Modifier.heightIn(max = 260.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                list()
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                list()
            }
        }
    }
}

@Composable
private fun OptionRow(
    vm: BucksViewModel,
    o: RideOption,
    on: Boolean,
    km: Double,
    onBookSingle: (() -> Unit)? = null,
) {
    val shape = RoundedCornerShape(16.dp)
    val fare = Money.format(o.fare(km))
    val name = o.model.ifBlank { o.vehicle.label }
    val detail = pluralStringResource(R.plurals.gr_away, o.minutesAway, o.minutesAway, (if (o.up > 0) "${o.up} 👍 · " else "") + o.distanceText)
    val rate = stringResource(R.string.gr_rate, Money.format(o.base), Money.format(o.perKm))
    val cd = stringResource(R.string.gr_cd_option, name, o.plate.takeLast(4), detail, fare, Money.format(o.base), Money.format(o.perKm))
    val hint = stringResource(if (on) R.string.gr_cd_pick_on else R.string.gr_cd_pick_off)
    val c = MaterialTheme.colorScheme
    Row(
        Modifier.fillMaxWidth().clip(shape)
            .background(if (on) c.primaryContainer else Color.Transparent)
            .border(if (on) 2.dp else 1.dp, if (on) c.primary else c.onSurface.copy(alpha = 0.08f), shape)
            .toggleable(value = on, role = Role.Checkbox) { vm.dispatch.togglePick(o.pick) }
            .clearAndSetSemantics { contentDescription = cd; selected = on; role = Role.Checkbox; onClick(hint) { vm.dispatch.togglePick(o.pick); true } }
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Box(
            Modifier.size(20.dp).clip(RoundedCornerShape(6.dp))
                .background(if (on) c.onSurface else Color.Transparent)
                .border(2.dp, if (on) Color.Transparent else c.onSurface.copy(alpha = 0.3f), RoundedCornerShape(6.dp)),
            contentAlignment = Alignment.Center
        ) {
            if (on) Icon(Icons.Rounded.Check, null, Modifier.size(13.dp), tint = c.surface)
        }
        Icon(o.vehicle.icon, null, Modifier.size(22.dp), tint = c.onSurface)
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(name, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                Text(
                    o.plate,
                    style = MaterialTheme.typography.labelSmall,
                    color = c.onSurfaceVariant,
                    modifier = Modifier.clip(RoundedCornerShape(50)).background(c.onSurface.copy(alpha = 0.06f)).padding(horizontal = 6.dp, vertical = 2.dp)
                )
            }
            Muted(detail, maxLines = 1)
            Text(rate, style = MaterialTheme.typography.labelSmall, color = c.onSurfaceVariant)
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(fare, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold))
            if (onBookSingle != null) {
                SmallButton(stringResource(R.string.ride_book_this), onClick = onBookSingle)
            }
        }
    }
}

/** On the searching screen: only the drivers the rider picked are being rung; they can widen it to everyone nearby at any time. */
@Composable
fun RingEveryone(vm: BucksViewModel, r: com.bucks.app.data.Ride) {
    if (r.picked <= 0) return
    Muted(pluralStringResource(R.plurals.gr_searching_picked, r.picked, r.picked, r.kind.label.lowercase()), Modifier.padding(top = 10.dp))
    com.bucks.app.ui.components.PrimaryButton(
        stringResource(if (vm.dispatch.widening) R.string.gr_ringing_everyone else R.string.gr_ring_everyone),
        Modifier.padding(top = 12.dp),
        enabled = !vm.dispatch.widening
    ) { vm.dispatch.ringEveryone() }
}
