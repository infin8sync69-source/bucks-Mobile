package com.bucks.app.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.DriverRideStatus
import com.bucks.app.data.VehicleKind
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.screens.commerce.epochMillis

/** One active V1 task shown in the floating Activity pill: buyer order, shop order, 2-wheeler delivery, or team invite. */
data class ActivityItem(val key: String, val icon: ImageVector, val title: String, val status: String, val route: String, val needsYou: Boolean = false)

private val OPEN_ORDER = setOf("PLACED", "ACCEPTED", "READY", "PICKED_UP", "SHIPPED")
private val OPEN_BOOKING = setOf("OPEN", "OFFERED", "BOOKED", "IN_PROGRESS")
private val OPEN_VEHICLE_JOB = setOf("OFFERED", "BOOKED", "IN_PROGRESS")

internal fun isOrderStillWaiting(status: String, acceptBy: String, nowMs: Long = System.currentTimeMillis()): Boolean {
    if (status !in OPEN_ORDER) return false
    if (status != "PLACED") return true
    val ms = epochMillis(acceptBy)
    return ms == 0L || ms >= nowMs
}

internal fun isBookingActive(status: String): Boolean = status in OPEN_BOOKING
internal fun isVehicleJobActive(status: String): Boolean = status in OPEN_VEHICLE_JOB

/**
 * Everything open for me in V1 right now: active 2-wheeler deliveries, buyer orders, incoming shop orders,
 * and pending team invites.
 */
@Composable
fun activityItems(vm: BucksViewModel): List<ActivityItem> {
    val s by vm.state.collectAsState()
    val me = vm.social.me?.id
    val items = ArrayList<ActivityItem>()

    s.driverRide?.takeIf { it.status != DriverRideStatus.RINGING }?.let { d ->
        items += ActivityItem(
            key = "delivery-${d.id}",
            icon = Icons.Rounded.TwoWheeler,
            title = d.dropAt.ifBlank { d.pickupAt.ifBlank { stringResource(R.string.g7_drv_delivery) } },
            status = d.status.name.lowercase().replace('_', ' ').replaceFirstChar { it.uppercase() },
            route = Routes.HOME,
            needsYou = true
        )
    }

    val nowMs = System.currentTimeMillis()
    vm.commerce.myOrders.filter { (me == null || it.buyerId == me) && isOrderStillWaiting(it.status, it.acceptBy, nowMs) }.forEach { o ->
        val shop = vm.commerce.titleOf(o.listingId)
        val pickup = o.deliveryMode == "PICKUP"
        val text = when (o.status) {
            "PLACED" -> stringResource(R.string.g4_act_order_waiting, shop)
            "ACCEPTED" -> if (o.deliveryMode == "SHIP") stringResource(R.string.g4_act_order_accepted_ship) else stringResource(R.string.g4_act_order_accepted)
            "READY" -> if (pickup) stringResource(R.string.g4_act_order_ready_collect) else stringResource(R.string.g4_act_order_ready_rider)
            "PICKED_UP" -> stringResource(R.string.g4_act_order_on_way)
            "SHIPPED" -> stringResource(R.string.g4_act_order_shipped)
            else -> o.status.lowercase()
        }
        items += ActivityItem("order-${o.id}", Icons.Rounded.Storefront, stringResource(R.string.g4_act_order_from, shop), text, Routes.cloudOrder(o.id), needsYou = o.status == "READY" && pickup)
    }

    vm.myListings.activity.filter { it.ordersWaiting > 0 || it.ordersActive > 0 }.forEach { a ->
        val status = when {
            a.ordersWaiting > 0 && a.ordersActive > 0 -> stringResource(R.string.act_vendor_waiting_active, a.ordersWaiting, a.ordersActive)
            a.ordersWaiting > 0 -> stringResource(R.string.act_vendor_waiting, a.ordersWaiting)
            else -> stringResource(R.string.act_vendor_active, a.ordersActive)
        }
        items += ActivityItem("vendor-${a.listingId}", Icons.Rounded.ReceiptLong, a.title, status, Routes.vendorOrders(a.listingId), needsYou = a.ordersWaiting > 0)
    }

    if (vm.myListings.pendingCount > 0) {
        items += ActivityItem("invites", Icons.Rounded.MailOutline, stringResource(R.string.act_invites_title), stringResource(R.string.act_invites_count, vm.myListings.pendingCount), Routes.INVITES, needsYou = true)
    }
    return items
}

/** Floating pill shown above the bottom navbar while any order, delivery, or invite is active. */
@Composable
fun ActivityFab(items: List<ActivityItem>, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val first = items.first()
    val shape = RoundedCornerShape(28.dp)
    val one = items.size == 1
    val cdText = if (one) stringResource(R.string.g4_cd_activity_one, first.title, first.status) else pluralStringResource(R.plurals.g4_cd_activity_many, items.size, items.size)
    Row(
        modifier.widthIn(max = 248.dp).heightIn(min = 52.dp).breathe(enabled = items.any { it.needsYou }, amount = 0.03f, periodMs = 1200)
            .shadow(10.dp, shape).clip(shape).background(MaterialTheme.colorScheme.onSurface)
            .clickable(onClickLabel = stringResource(R.string.g4_act_see_activity), onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .semantics(mergeDescendants = true) { contentDescription = cdText },
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(first.icon, null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.surface)
        Column(Modifier.padding(start = 10.dp)) {
            Text(
                if (one) first.title else stringResource(R.string.g4_act_your_activity),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.surface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                if (one) first.status else stringResource(R.string.g4_act_in_progress, items.size),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.surface.copy(alpha = 0.8f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

/** Bottom sheet listing all open V1 orders, deliveries, and invites. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ActivitySheet(items: List<ActivityItem>, onOpen: (ActivityItem) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 24.dp)) {
            Text(stringResource(R.string.g4_act_your_activity), style = MaterialTheme.typography.titleLarge)
            Muted(stringResource(R.string.g4_act_tap_one), Modifier.padding(top = 2.dp, bottom = 8.dp))
            items.forEach { a ->
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 64.dp).clip(MaterialTheme.shapes.small).clickable { onOpen(a) }.padding(vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    ListingThumb(a.icon, size = 44)
                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                        Text(a.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Muted(a.status, maxLines = 2)
                    }
                    Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}
