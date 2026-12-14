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
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.icon
import kotlinx.coroutines.delay

/** Keeps the picker's list in step with the pick-up and vehicle type while the choose-ride screen is open. */
@Composable
fun RideOptionsRefresher(vm: BucksViewModel, at: LatLng, kind: VehicleKind) {
    LaunchedEffect(kind, at.lat, at.lng) { while (true) { vm.dispatch.loadRideOptions(at, kind); delay(15_000) } }
}

/** "Ring 2 picked", "Ring all 4 nearby", or null when the server gives no list (the screen keeps its own button text). */
@Composable
fun rideBookTitle(vm: BucksViewModel, kind: VehicleKind): String? {
    val all = vm.dispatch.rideOptions.count { it.vehicle == kind }; val n = vm.dispatch.pickedOptions.count { it.vehicle == kind }
    return when {
        n > 0 -> pluralStringResource(R.plurals.gr_ring_picked, n, n)
        all > 0 -> pluralStringResource(R.plurals.gr_ring_all, all, all, kind.label.lowercase())
        else -> null
    }
}

/**
 * Choose your ride (ride_picker.sql): the free autos or cabs near the pick-up, nearest first, each with its vehicle number (last 4),
 * how far it is, its rate and the fare for this trip. Tick drivers to ring only them; with no ticks the booking rings all of them,
 * and whoever accepts first takes the trip. Shows nothing while the server gives no list (the booking then rings everyone, as before).
 */
@Composable
fun RideOptionsList(vm: BucksViewModel, kind: VehicleKind, km: Double, modifier: Modifier = Modifier) {
    val options = vm.dispatch.rideOptions.filter { it.vehicle == kind }
    val picks = vm.dispatch.picks
    if (options.isEmpty()) return
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.gr_free_near, options.size), style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold), modifier = Modifier.weight(1f))
            if (picks.isNotEmpty()) TextButton(onClick = { vm.dispatch.clearPicks() }) { Text(stringResource(R.string.gr_clear)) }
        }
        Muted(if (picks.isEmpty()) stringResource(R.string.gr_hint_all) else pluralStringResource(R.plurals.gr_hint_some, picks.size, picks.size))
        val list = @Composable { options.forEach { OptionRow(vm, it, it.pick in picks, km) } }
        if (options.size > 3) Column(Modifier.heightIn(max = 230.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) { list() }
        else Column(verticalArrangement = Arrangement.spacedBy(6.dp)) { list() }
    }
}

@Composable
private fun OptionRow(vm: BucksViewModel, o: RideOption, on: Boolean, km: Double) {
    val shape = RoundedCornerShape(16.dp)
    val fare = Money.format(o.fare(km))
    val name = o.model.ifBlank { o.vehicle.label }
    val detail = pluralStringResource(R.plurals.gr_away, o.minutesAway, o.minutesAway, (if (o.up > 0) "${o.up} 👍 · " else "") + o.distanceText)
    val rate = stringResource(R.string.gr_rate, Money.format(o.base), Money.format(o.perKm))
    val cd = stringResource(R.string.gr_cd_option, name, o.plate.takeLast(4), detail, fare, Money.format(o.base), Money.format(o.perKm))
    val hint = stringResource(if (on) R.string.gr_cd_pick_on else R.string.gr_cd_pick_off)
    val c = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().clip(shape)
            .background(if (on) c.primaryContainer else Color.Transparent)
            .border(if (on) 2.dp else 1.dp, if (on) c.primary else c.onSurface.copy(alpha = 0.08f), shape)
            .toggleable(value = on, role = Role.Checkbox) { vm.dispatch.togglePick(o.pick) }
            .clearAndSetSemantics { contentDescription = cd; selected = on; role = Role.Checkbox; onClick(hint) { vm.dispatch.togglePick(o.pick); true } }
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(22.dp).clip(RoundedCornerShape(6.dp)).background(if (on) c.onSurface else Color.Transparent)
                .border(2.dp, if (on) Color.Transparent else c.onSurface.copy(alpha = 0.3f), RoundedCornerShape(6.dp)), contentAlignment = Alignment.Center) {
            if (on) Icon(Icons.Rounded.Check, null, Modifier.size(14.dp), tint = c.surface)
        }
        Icon(o.vehicle.icon, null, Modifier.size(24.dp), tint = c.onSurface)
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(name, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                Text(o.plate, style = MaterialTheme.typography.labelSmall, color = c.onSurfaceVariant,
                    modifier = Modifier.clip(RoundedCornerShape(50)).background(c.onSurface.copy(alpha = 0.06f)).padding(horizontal = 6.dp, vertical = 2.dp))
            }
            Muted(detail, maxLines = 1)
        }
        Column(horizontalAlignment = Alignment.End) {
            Text(fare, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold))
            Text(rate, style = MaterialTheme.typography.labelSmall, color = c.onSurfaceVariant)
        }
    }
}

/** On the searching screen: only the drivers the rider picked are being rung; they can widen it to everyone nearby at any time. */
@Composable
fun RingEveryone(vm: BucksViewModel, r: com.bucks.app.data.Ride) {
    if (r.picked <= 0) return
    Muted(pluralStringResource(R.plurals.gr_searching_picked, r.picked, r.picked, r.kind.label.lowercase()), Modifier.padding(top = 10.dp))
    com.bucks.app.ui.components.PrimaryButton(stringResource(if (vm.dispatch.widening) R.string.gr_ringing_everyone else R.string.gr_ring_everyone), Modifier.padding(top = 12.dp), enabled = !vm.dispatch.widening) { vm.dispatch.ringEveryone() }
}
