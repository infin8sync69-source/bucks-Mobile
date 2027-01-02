package com.bucks.app.ui.screens

import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ReceiptLong
import androidx.compose.material.icons.rounded.*
import com.bucks.app.ui.screens.manage.CenteredLoading
import com.bucks.app.ui.screens.manage.InfoRow
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.screens.booking.bookingStatusLabel
import com.bucks.app.ui.screens.booking.useLabel
import com.bucks.app.ui.screens.commerce.deliveryModeLabel
import com.bucks.app.ui.screens.commerce.orderLive
import com.bucks.app.ui.screens.commerce.OrderStatusPill
import com.bucks.app.ui.screens.commerce.orderStatusLabel
import com.bucks.app.ui.screens.commerce.rupees
import com.bucks.app.ui.screens.commerce.shortOrderId
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

enum class ActivityFilter(@StringRes val labelRes: Int) {
    ALL(R.string.act_filter_all),
    ORDERS(R.string.act_filter_orders),
    DELIVERIES(R.string.act_filter_deliveries),
}

/**
 * Unified Activity & Orders Hub combining:
 * - Needs-your-attention alerts (live deliveries, awaiting shop orders, ready pickups, team invites)
 * - Buyer orders (with 15s live auto-refresh while open)
 * - Shop incoming orders shortcuts for business owners
 * - Vehicle delivery tasks (cloud tasks_geo + optional Phase 2 bookings)
 */
@Composable
fun ActivityHubScreen(
    vm: BucksViewModel,
    modifier: Modifier = Modifier,
    initialFilter: ActivityFilter = ActivityFilter.ALL,
    embeddedInAccount: Boolean = false,
    onBack: (() -> Unit)? = null,
    onOrder: (String) -> Unit = {},
    onOpen: (String) -> Unit,
) {
    val s by vm.state.collectAsState()
    val commerce = vm.commerce
    val meId = vm.social.me?.id
    val bookingsEnabled = Features.has(Features.BOOKINGS)

    var filter by rememberSaveable(initialFilter) { mutableStateOf(initialFilter) }
    var refreshTick by remember { mutableIntStateOf(0) }
    var deliveryTasks by remember { mutableStateOf<List<TaskGeoRow>>(emptyList()) }
    var bookings by remember { mutableStateOf<List<Booking>>(emptyList()) }
    // A failed read keeps what was shown and says "couldn't load" with Try again, never "nothing yet".
    var deliveriesFailed by remember { mutableStateOf(false) }

    LaunchedEffect(meId, refreshTick) {
        while (true) {
            if (vm.social.enabled && meId != null) {
                val orders = commerce.refreshMyOrders(quiet = true)
                if (vm.myListings.listings.isEmpty()) vm.myListings.refresh()
                var failed = false
                try { deliveryTasks = Backend.myDeliveryTasks(meId, 30) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { failed = true }
                if (bookingsEnabled) {
                    try { bookings = Phase2.myBookings() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { failed = true }
                }
                deliveriesFailed = failed; orders.join()
            }
            delay(15_000)
        }
    }

    val openItems = activityItems(vm)
    val myBusinessActivity = vm.myListings.activity
    val myShops = vm.myListings.listings.filter { it.kind == "BUSINESS" }
    val liveOrders = commerce.myOrders.filter { orderLive(it.status) }
    val pastOrders = commerce.myOrders.filterNot { orderLive(it.status) }
    val ordersBadge = if (vm.social.enabled) liveOrders.size + myBusinessActivity.sumOf { it.ordersWaiting } else s.orders.count { !it.status.name.contains("DELIVER", true) }
    val ordersFailed = vm.social.enabled && commerce.myOrdersFailed
    val deliveriesCount = (if (s.driverRide != null) 1 else 0) + deliveryTasks.size + bookings.size + if (!vm.social.enabled) s.rides.size else 0

    @Composable
    fun body(bodyModifier: Modifier) {
        LazyColumn(
            modifier = bodyModifier,
            contentPadding = PaddingValues(horizontal = Gutter, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            item {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    ActivityFilter.entries.forEach { f ->
                        val count = when (f) {
                            ActivityFilter.ALL -> openItems.size
                            ActivityFilter.ORDERS -> ordersBadge
                            ActivityFilter.DELIVERIES -> deliveriesCount
                        }
                        val label = androidx.compose.ui.res.stringResource(f.labelRes) + if (count > 0) " ($count)" else ""
                        Chip(text = label, selected = filter == f) { filter = f }
                    }
                }
            }

            val failedHere = when (filter) { ActivityFilter.ALL -> ordersFailed || deliveriesFailed; ActivityFilter.ORDERS -> ordersFailed; ActivityFilter.DELIVERIES -> deliveriesFailed }
            if (failedHere) item {
                val kept = when (filter) { ActivityFilter.ORDERS -> commerce.myOrders.isNotEmpty(); ActivityFilter.DELIVERIES -> deliveryTasks.isNotEmpty() || bookings.isNotEmpty(); ActivityFilter.ALL -> commerce.myOrders.isNotEmpty() || deliveryTasks.isNotEmpty() || bookings.isNotEmpty() }
                LoadFailedBar(kept = kept, Modifier.fillMaxWidth()) { refreshTick++ }
            }

            when (filter) {
                ActivityFilter.ALL -> {
                    if (openItems.isNotEmpty()) {
                        item { SectionTitle(androidx.compose.ui.res.stringResource(R.string.act_needs_attention)) }
                        item {
                            BucksCard(tint = true) {
                                openItems.forEachIndexed { idx, a ->
                                    if (idx > 0) Divider(Modifier.padding(vertical = 6.dp))
                                    ActivityCompactRow(a.icon, a.title, a.status) { onOpen(a.route) }
                                }
                            }
                        }
                    }

                    if (vm.social.enabled && myShops.isNotEmpty()) {
                        item { SectionTitle(androidx.compose.ui.res.stringResource(R.string.act_shop_orders)) }
                        items(myShops, key = { "shop-${it.id}" }) { shop ->
                            val act = myBusinessActivity.firstOrNull { it.listingId == shop.id }
                            ShopInboxCard(
                                title = shop.title,
                                waiting = act?.ordersWaiting ?: 0,
                                active = act?.ordersActive ?: 0,
                                onClick = { onOpen(Routes.vendorOrders(shop.id)) }
                            )
                        }
                    }

                    val hasOrders = if (vm.social.enabled) commerce.myOrders.isNotEmpty() else s.orders.isNotEmpty()
                    val hasDeliveries = s.driverRide != null || deliveryTasks.isNotEmpty() || bookings.isNotEmpty() || (!vm.social.enabled && s.rides.isNotEmpty())

                    if (hasOrders) {
                        item {
                            SectionTitle(
                                androidx.compose.ui.res.stringResource(R.string.act_my_orders),
                                action = androidx.compose.ui.res.stringResource(R.string.g5_see_all),
                                onAction = { filter = ActivityFilter.ORDERS }
                            )
                        }
                        if (vm.social.enabled) {
                            items(commerce.myOrders.take(4), key = { "ord-${it.id}" }) { o ->
                                UnifiedOrderRow(vm, o) { onOpen(Routes.cloudOrder(o.id)) }
                            }
                        } else {
                            items(s.orders.take(4), key = { "dord-${it.id}" }) { o ->
                                BucksCard(onClick = { onOrder(o.id) }) {
                                    ActivityCompactRow(Icons.Rounded.ShoppingBag, o.providerName, "${Money.format(o.total)} · ${o.status.label}")
                                }
                            }
                        }
                    }

                    if (hasDeliveries) {
                        item {
                            SectionTitle(
                                androidx.compose.ui.res.stringResource(R.string.act_my_deliveries),
                                action = androidx.compose.ui.res.stringResource(R.string.g5_see_all),
                                onAction = { filter = ActivityFilter.DELIVERIES }
                            )
                        }
                        s.driverRide?.let { dr ->
                            item {
                                LiveDeliveryCard(dr) { onOpen(Routes.HOME) }
                            }
                        }
                        items(deliveryTasks.take(3), key = { "dt-${it.id}" }) { t ->
                            ActivityDeliveryRow(t)
                        }
                        items(bookings.take(2), key = { "bk-${it.id}" }) { b ->
                            ActivityBookingRow(b) { onOpen(Routes.booking(b.id)) }
                        }
                    }

                    if (!failedHere && openItems.isEmpty() && myShops.isEmpty() && !hasOrders && !hasDeliveries) {
                        item {
                            BucksCard {
                                InfoRow(
                                    Icons.AutoMirrored.Rounded.ReceiptLong,
                                    androidx.compose.ui.res.stringResource(R.string.act_title),
                                    androidx.compose.ui.res.stringResource(R.string.act_empty_all)
                                )
                                SmallButton(
                                    androidx.compose.ui.res.stringResource(R.string.g7_orders_find_shop),
                                    Modifier.padding(top = 12.dp)
                                ) { onOpen(Routes.SERVICES) }
                            }
                        }
                    }

                    if (vm.social.enabled) {
                        item {
                            BucksCard(onClick = { onOpen(Routes.MY_APPLICATIONS) }) {
                                ActivityCompactRow(
                                    Icons.Rounded.Work,
                                    androidx.compose.ui.res.stringResource(R.string.g5_acct_my_applications),
                                    androidx.compose.ui.res.stringResource(R.string.g5_acct_my_applications_sub)
                                )
                            }
                        }
                    }
                }

                ActivityFilter.ORDERS -> {
                    if (vm.social.enabled && myShops.isNotEmpty()) {
                        item { SectionTitle(androidx.compose.ui.res.stringResource(R.string.act_shop_orders)) }
                        items(myShops, key = { "shop-o-${it.id}" }) { shop ->
                            val act = myBusinessActivity.firstOrNull { it.listingId == shop.id }
                            ShopInboxCard(
                                title = shop.title,
                                waiting = act?.ordersWaiting ?: 0,
                                active = act?.ordersActive ?: 0,
                                onClick = { onOpen(Routes.vendorOrders(shop.id)) }
                            )
                        }
                    }

                    if (vm.social.enabled) {
                        when {
                            !commerce.myOrdersLoaded -> { if (!ordersFailed) item { CenteredLoading() } }
                            commerce.myOrders.isEmpty() -> if (!ordersFailed) item {
                                BucksCard {
                                    Column(Modifier.fillMaxWidth().padding(vertical = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                        Avatar(icon = Icons.Rounded.ShoppingBag, size = 64)
                                        Text(androidx.compose.ui.res.stringResource(R.string.g7_orders_empty), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp))
                                        Muted(androidx.compose.ui.res.stringResource(R.string.g7_orders_empty_sub), Modifier.padding(top = 4.dp), TextAlign.Center)
                                        SmallButton(androidx.compose.ui.res.stringResource(R.string.g7_orders_find_shop), Modifier.padding(top = 14.dp)) {
                                            if (onBack != null) onBack() else onOpen(Routes.SERVICES)
                                        }
                                    }
                                }
                            }
                            else -> {
                                if (liveOrders.isNotEmpty()) {
                                    item { SectionTitle(androidx.compose.ui.res.stringResource(R.string.g7_orders_in_progress)) }
                                    items(liveOrders, key = { "lo-${it.id}" }) { o ->
                                        UnifiedOrderRow(vm, o) { onOpen(Routes.cloudOrder(o.id)) }
                                    }
                                }
                                if (pastOrders.isNotEmpty()) {
                                    item { SectionTitle(androidx.compose.ui.res.stringResource(R.string.g7_orders_earlier)) }
                                    items(pastOrders, key = { "po-${it.id}" }) { o ->
                                        UnifiedOrderRow(vm, o) { onOpen(Routes.cloudOrder(o.id)) }
                                    }
                                }
                            }
                        }
                    } else if (s.orders.isEmpty()) {
                        item { Muted(androidx.compose.ui.res.stringResource(R.string.g5_acct_no_orders)) }
                    } else {
                        items(s.orders, key = { "do-${it.id}" }) { o ->
                            BucksCard(onClick = { onOrder(o.id) }) {
                                ActivityCompactRow(Icons.Rounded.ShoppingBag, o.providerName, "${Money.format(o.total)} · ${o.status.label}")
                            }
                        }
                    }
                }

                ActivityFilter.DELIVERIES -> {
                    s.driverRide?.let { dr ->
                        item { LiveDeliveryCard(dr) { onOpen(Routes.HOME) } }
                    }
                    if (deliveryTasks.isNotEmpty()) {
                        items(deliveryTasks, key = { "del-${it.id}" }) { t ->
                            ActivityDeliveryRow(t)
                        }
                    }
                    if (bookings.isNotEmpty()) {
                        items(bookings, key = { "bdel-${it.id}" }) { b ->
                            ActivityBookingRow(b) { onOpen(Routes.booking(b.id)) }
                        }
                    }
                    if (!vm.social.enabled && s.rides.isNotEmpty()) {
                        items(s.rides, key = { "dr-${it.id}" }) { r ->
                            BucksCard {
                                ActivityCompactRow(r.kind.icon, r.dest.name, "${Money.format(r.fare)} · ${r.status.name.lowercase().replaceFirstChar { it.uppercase() }}")
                            }
                        }
                    }
                    if (!deliveriesFailed && s.driverRide == null && deliveryTasks.isEmpty() && bookings.isEmpty() && (vm.social.enabled || s.rides.isEmpty())) {
                        item {
                            BucksCard {
                                InfoRow(
                                    Icons.Rounded.TwoWheeler,
                                    androidx.compose.ui.res.stringResource(R.string.act_my_deliveries),
                                    androidx.compose.ui.res.stringResource(R.string.act_empty_deliveries)
                                )
                            }
                        }
                    }
                }
            }

            item { Spacer(Modifier.height(24.dp)) }
        }
    }

    if (embeddedInAccount) {
        body(modifier.fillMaxSize())
    } else {
        ContentColumn(modifier.fillMaxHeight()) {
            BucksTopBar(
                title = androidx.compose.ui.res.stringResource(if (filter == ActivityFilter.ORDERS) R.string.g7_orders_title else R.string.act_title),
                onBack = onBack,
                actions = {
                    IconButton(onClick = { refreshTick++ }) {
                        Icon(Icons.Rounded.Refresh, androidx.compose.ui.res.stringResource(R.string.g7_cd_refresh))
                    }
                }
            )
            body(Modifier.weight(1f))
        }
    }
}

@Composable
private fun ShopInboxCard(title: String, waiting: Int, active: Int, onClick: () -> Unit) {
    BucksCard(tint = waiting > 0, onClick = onClick) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Avatar(icon = Icons.Rounded.Storefront, size = 40)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Muted(
                    if (waiting > 0 || active > 0) androidx.compose.ui.res.stringResource(R.string.act_shop_waiting, waiting, active)
                    else androidx.compose.ui.res.stringResource(R.string.act_shop_open_inbox)
                )
            }
            if (waiting > 0) PillWarn("$waiting new")
            else Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun UnifiedOrderRow(vm: BucksViewModel, o: OrderRow, onClick: () -> Unit) {
    val total = buyerTotal(o.subtotal, o.deliveryFee, o.feePaidBy, if (o.deliveryMode in setOf("PICKUP", "SHIP")) 0 else o.boostFee)
    BucksCard(onClick = onClick) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Avatar(icon = Icons.Rounded.Storefront, tinted = false, size = 42)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(vm.commerce.titleOf(o.listingId), style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Muted("${ago(o.createdAt)} · ${deliveryModeLabel(o.deliveryMode)} · ${shortOrderId(o.id)}")
            }
            Column(horizontalAlignment = Alignment.End) {
                Text(rupees(total), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
                Spacer(Modifier.height(4.dp))
                OrderStatusPill(o.status, o.deliveryMode)
            }
        }
    }
}

@Composable
private fun LiveDeliveryCard(dr: DriverRide, onClick: () -> Unit) {
    BucksCard(tint = true, onClick = onClick) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Avatar(icon = Icons.Rounded.TwoWheeler, size = 42)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(dr.dropAt.ifBlank { androidx.compose.ui.res.stringResource(R.string.g7_drv_delivery) }, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Muted(androidx.compose.ui.res.stringResource(R.string.act_resume_delivery))
            }
            Text(rupees(dr.fare), style = MaterialTheme.typography.titleMedium)
        }
    }
}

@Composable
private fun ActivityDeliveryRow(t: TaskGeoRow) {
    BucksCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Avatar(icon = Icons.Rounded.TwoWheeler, tinted = false, size = 40)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(
                    t.dropLabel.ifBlank { t.pickupLabel.ifBlank { androidx.compose.ui.res.stringResource(R.string.g7_drv_delivery) } },
                    style = MaterialTheme.typography.titleSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                val kmText = String.format(java.util.Locale.US, "%.1f", ((t.km * 10).roundToInt() / 10.0))
                Muted("${ago(t.createdAt)} · $kmText km")
            }
            Column(horizontalAlignment = Alignment.End) {
                Text(rupees(t.fare), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
                Spacer(Modifier.height(4.dp))
                when (t.status) {
                    "COMPLETED", "PAID" -> PillGood(t.status.lowercase().replaceFirstChar { it.uppercase() })
                    "CANCELLED", "NO_DRIVER" -> PillBad(t.status.lowercase().replace('_', ' ').replaceFirstChar { it.uppercase() })
                    else -> PillWarn(t.status.lowercase().replace('_', ' ').replaceFirstChar { it.uppercase() })
                }
            }
        }
    }
}

@Composable
private fun ActivityBookingRow(b: Booking, onClick: () -> Unit) {
    BucksCard(onClick = onClick) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Avatar(icon = if (b.use == "PEOPLE") Icons.Rounded.DirectionsCar else Icons.Rounded.LocalShipping, tinted = false, size = 40)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text("${useLabel(b.use)} · ${bookingStatusLabel(b.status)}", style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Muted(listOfNotNull(b.pickupLabel.ifBlank { null }, b.dropLabel.ifBlank { null }).joinToString(" → "))
            }
            (b.finalPrice ?: b.price)?.let { Text(Money.formatIn(b.currency, it), style = MaterialTheme.typography.titleSmall) }
        }
    }
}

@Composable
private fun ActivityCompactRow(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    sub: String,
    onClick: (() -> Unit)? = null
) {
    Row(
        Modifier.fillMaxWidth()
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Avatar(icon = icon, size = 36, tinted = false)
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Muted(sub, maxLines = 2)
        }
        if (onClick != null) {
            Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
