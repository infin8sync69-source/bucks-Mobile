package com.bucks.app.ui.screens.commerce

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.bucks.app.data.Backend
import com.bucks.app.data.DeliverySupply
import com.bucks.app.data.OrderUiState
import com.bucks.app.data.ResilienceBackend
import com.bucks.app.data.TeamAdmin
import com.bucks.app.data.asItemChangeOffer
import com.bucks.app.data.buyerClaimPayment
import com.bucks.app.data.myOrderReview
import com.bucks.app.data.resilienceErr
import com.bucks.app.data.vendorConfirmPayment
import com.bucks.app.ui.theme.status
import com.bucks.app.data.CloudOrderRow
import com.bucks.app.data.OrderContactRow
import com.bucks.app.data.TaskRow
import com.bucks.app.data.liveOrder
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.secondsSince
import com.bucks.app.data.CancelReasons
import com.bucks.app.ui.components.*
import com.bucks.app.ui.dial
import com.bucks.app.ui.screens.ago
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import com.bucks.app.R
import androidx.compose.ui.res.stringResource

/**
 * The order page. For the buyer: lines and totals, a status timeline, pay the shop by UPI, call the shop, track the delivery,
 * cancel while the shop hasn't answered. For the shop owner or an admin opening it from the inbox (the viewer is not the buyer):
 * the same order in the shop's words, with accept / reject / packed / collected, "Call <customer>" and cancel for an accepted
 * order no rider has taken. Follows the row live and also polls every 10 seconds; a failed load keeps retrying.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CloudOrderScreen(vm: BucksViewModel, orderId: String, onBack: () -> Unit, onTrack: (String) -> Unit, onOpenListing: (String) -> Unit) {
    val commerce = vm.commerce; val social = vm.social; val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    val o = commerce.orders[orderId]
    var missing by remember { mutableStateOf(false) }
    // The last load threw (no signal, timeout, token refresh) and nothing is cached yet: not the same as "no such order".
    var loadFailed by remember { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    var task by remember { mutableStateOf<TaskRow?>(null) }
    var contact by remember { mutableStateOf<OrderContactRow?>(null) }
    var confirmCancel by remember { mutableStateOf(false) }
    var confirmReject by remember { mutableStateOf(false) }
    var showShip by remember { mutableStateOf(false) }
    var selfPin by remember { mutableStateOf<String?>(null) }
    var returnPin by remember { mutableStateOf<String?>(null) }
    var proofUrl by remember { mutableStateOf<String?>(null) }
    var showNoteEdit by remember { mutableStateOf(false) }
    var showIssue by remember { mutableStateOf(false) }
    var showResolveIssue by remember { mutableStateOf(false) }
    var showSmartAccept by remember { mutableStateOf(false) }
    var showAssign by remember { mutableStateOf(false) }
    var showUnavailable by remember { mutableStateOf(false) }
    var showPinEntry by remember { mutableStateOf(false) }
    var showMore by remember { mutableStateOf(false) }
    var showClaimPay by remember { mutableStateOf(false) }
    var payRefInput by remember { mutableStateOf("") }
    var supply by remember { mutableStateOf<DeliverySupply?>(null) }
    var admins by remember { mutableStateOf<List<TeamAdmin>>(emptyList()) }
    var resBusy by remember { mutableStateOf(false) }
    val reload: () -> Unit = { scope.launch { runCatching { commerce.order(orderId) } } }
    // First load, then a 10-second poll: status, the delivery task once accepted, and contact details while live.
    LaunchedEffect(orderId, attempt) {
        while (true) {
            val res = runCatching { commerce.order(orderId) }
            res.exceptionOrNull()?.let { if (it is CancellationException) throw it }   // "Try again" restarted the loop
            val row = res.getOrNull()
            // Only a query that worked and found no row means the order is not ours; a failure is retried on the next round.
            if (res.isSuccess && row == null && commerce.orders[orderId] == null) { missing = true; break }
            loadFailed = res.isFailure && commerce.orders[orderId] == null
            val cur = row ?: commerce.orders[orderId]
            if (cur != null) {
                val mine = cur.buyerId == social.me?.id
                if (mine && cur.deliveryMode !in setOf("PICKUP", "SHIP", "SELF_DELIVERY") && cur.status in setOf("FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP", "DELIVERED") && task?.status != "COMPLETED") task = runCatching { commerce.taskForOrder(orderId) }.getOrNull() ?: task
                if (mine && cur.deliveryMode == "SELF_DELIVERY" && cur.status in setOf("ACCEPTED", "READY", "PICKED_UP") && selfPin == null) selfPin = ResilienceBackend.myDeliveryPin(orderId)
                if (!mine && cur.status == "DELIVERY_FAILED" && cur.returnStatus == "RETURNING" && returnPin == null) returnPin = ResilienceBackend.myOrderReturnPin(orderId)
                if (!cur.proofPhotoUrl.isNullOrBlank() && proofUrl == null) proofUrl = runCatching { Backend.signedUrl("delivery-proofs", cur.proofPhotoUrl) }.getOrNull()
                if (!mine && cur.status == "PLACED" && supply == null) supply = runCatching { ResilienceBackend.nearbyDeliverySupply(cur.listingId) }.getOrNull()
                if (!mine && admins.isEmpty()) admins = runCatching { ResilienceBackend.teamAdmins(cur.listingId) }.getOrDefault(emptyList())
                if (hasContact(cur)) contact = runCatching { commerce.contactFor(orderId) }.getOrNull() ?: contact
                if (orderDone(cur.status) && (!hasContact(cur) || contact != null)) break
            }
            delay(10_000)
        }
    }
    DisposableEffect(orderId) {
        val (channel, flow) = Backend.liveOrder(orderId)
        val job = scope.launch { runCatching { flow.collect { commerce.orders[it.id] = it } } }
        onDispose { job.cancel(); Backend.releaseChannel(channel) }
    }

    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar(stringResource(R.string.g6_order_title), onBack = onBack)
        when {
            missing -> Column(Modifier.fillMaxWidth().padding(Gutter).padding(top = 60.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(stringResource(R.string.g6_order_missing), style = MaterialTheme.typography.titleLarge); Muted(stringResource(R.string.g6_order_missing_detail), Modifier.padding(top = 6.dp), TextAlign.Center)
                SmallButton(stringResource(R.string.g6_go_back), Modifier.padding(top = 18.dp), onClick = onBack) }
            o == null && loadFailed -> Column(Modifier.fillMaxWidth().padding(Gutter).padding(top = 60.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(stringResource(R.string.g6_order_load_failed), style = MaterialTheme.typography.titleLarge); Muted(stringResource(R.string.g6_order_load_failed_detail), Modifier.padding(top = 6.dp), TextAlign.Center)
                SmallButton(stringResource(R.string.g6_try_again), Modifier.padding(top = 18.dp)) { loadFailed = false; attempt++ } }
            o == null -> Box(Modifier.fillMaxWidth().padding(top = 80.dp), contentAlignment = Alignment.Center) { BucksLoader() }
            else -> Column(Modifier.verticalScroll(rememberScrollState()).padding(Gutter)) {
                val title = commerce.titleOf(o.listingId); val acting = commerce.isActing(o.id)
                // Anyone but the buyer who can read the order runs the shop (owner, admin); they get the shop's view.
                val vendor = o.buyerId != social.me?.id
                val customer = social.nameOf(o.buyerId).takeIf { it != "…" && it.isNotBlank() }
                Row(Modifier.fillMaxWidth().clickable { onOpenListing(o.listingId) }, verticalAlignment = Alignment.CenterVertically) {
                    Avatar(icon = Icons.Rounded.Storefront, tinted = false)
                    Column(Modifier.weight(1f).padding(horizontal = 14.dp)) { Text(title, style = MaterialTheme.typography.titleLarge); Muted(stringResource(R.string.g6_order_header_line, shortOrderId(o.id), ago(o.createdAt), deliveryModeLabel(o.deliveryMode))) }
                    Icon(Icons.Rounded.ChevronRight, stringResource(R.string.g6_cd_open_shop), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (vendor) Row(Modifier.padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Person, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant); Text(" " + (if (customer != null) stringResource(R.string.g6_order_for_name, customer) else stringResource(R.string.g6_order_for_customer)), style = MaterialTheme.typography.titleSmall)
                }
                Row(Modifier.padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    OrderStatusPill(o.status, o.deliveryMode); Spacer(Modifier.width(8.dp)); PillGrey(paymentLabel(o.payment))
                    when (o.paymentState) {
                        "CONFIRMED" -> { Spacer(Modifier.width(8.dp)); PillPurple("Paid") }
                        "CLAIMED" -> { Spacer(Modifier.width(8.dp)); PillGrey("Sent · verify") }
                        "DISPUTED" -> { Spacer(Modifier.width(8.dp)); PillGrey("Not received") }
                    }
                }
                OrderStepStrip(o.status, o.deliveryMode, Modifier.padding(top = 12.dp))
                if (!o.issueFlag.isNullOrBlank()) Column(Modifier.padding(top = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    IssueFlagBanner(o.issueFlag, o.issueNote)
                    if (o.issueFlag != "ITEM_UNAVAILABLE") {
                        SmallButton(if (resBusy) "Updating…" else "Mark issue resolved", tonal = true, enabled = !resBusy) {
                            showResolveIssue = true
                        }
                    }
                } else if (o.issueNote.isNotBlank() || (!o.resolutionActor.isNullOrBlank() && o.status !in setOf("CANCELLED", "REJECTED", "DELIVERY_FAILED"))) {
                    BucksCard(Modifier.padding(top = 10.dp), padding = 12) {
                        Row(verticalAlignment = Alignment.Top) {
                            Icon(Icons.Rounded.CheckCircle, null, Modifier.size(18.dp), tint = MaterialTheme.status.good)
                            Column(Modifier.padding(start = 8.dp)) {
                                val actorLabel = when (o.resolutionActor) {
                                    "BUYER" -> "customer"
                                    "SHOP" -> "shop"
                                    "DRIVER" -> "driver"
                                    "SYSTEM" -> "system"
                                    else -> o.resolutionActor?.lowercase().orEmpty()
                                }
                                Text(
                                    if (actorLabel.isNotBlank()) "Issue resolved by $actorLabel" else "Issue resolved",
                                    style = MaterialTheme.typography.titleSmall,
                                    color = MaterialTheme.status.good
                                )
                                if (o.issueNote.isNotBlank()) Muted(o.issueNote, Modifier.padding(top = 2.dp))
                            }
                        }
                    }
                }

                // Buyer-only private PIN for shop self-delivery handover.
                if (!vendor && o.deliveryMode == "SELF_DELIVERY" && o.status in setOf("ACCEPTED", "READY", "PICKED_UP") && !selfPin.isNullOrBlank()) {
                    SelfDeliveryPinCard(selfPin.orEmpty(), Modifier.padding(top = 10.dp))
                }
                // Buyer-only action banners: Pickup Offer or Unavailable Items proposal.
                if (!vendor && o.pickupOfferedAt != null && o.status in setOf("PLACED", "FINDING_RIDER", "ACCEPTED")) {
                    PickupOfferBanner(busy = resBusy, onAccept = {
                        resBusy = true; scope.launch { runCatching { ResilienceBackend.respondPickupOffer(o.id, true) }.onSuccess { reload(); vm.toast("Switched to Pickup (₹0 fee).") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false }
                    }, onDecline = {
                        resBusy = true; scope.launch { runCatching { ResilienceBackend.respondPickupOffer(o.id, false) }.onSuccess { reload(); vm.toast("Order cancelled free.") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false }
                    }, modifier = Modifier.padding(top = 10.dp))
                }
                val itemOffer = o.itemChange?.asItemChangeOffer()
                if (!vendor && orderLive(o.status) && itemOffer != null) {
                    ItemChangeBanner(itemOffer, busy = resBusy, onAccept = {
                        resBusy = true; scope.launch { runCatching { ResilienceBackend.approveOrderItemChange(o.id, true) }.onSuccess { reload(); vm.toast("Updated order confirmed.") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false }
                    }, onCancel = {
                        resBusy = true; scope.launch { runCatching { ResilienceBackend.approveOrderItemChange(o.id, false) }.onSuccess { reload(); vm.toast("Order cancelled free.") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false }
                    }, modifier = Modifier.padding(top = 10.dp))
                }

                // Buyer Escape Panel: never leave the customer stuck on slow shop, FINDING_RIDER, NO_DRIVER, or overdue SHIP.
                val curTask = task
                val taskWaitS = curTask?.let { secondsSince(it.statusAt.ifBlank { it.createdAt }) } ?: 0L
                val placedAgeS = secondsSince(o.createdAt) ?: 0L
                val shipAgeS = o.acceptedAt?.let { secondsSince(it) } ?: 0L
                val canEscape = !vendor && (
                    (o.status == "PLACED" && placedAgeS >= 180L) ||
                    o.status == "FINDING_RIDER" ||
                    (o.status in setOf("ACCEPTED", "READY") && curTask != null && curTask.status in setOf("NO_DRIVER", "SEARCHING") && taskWaitS >= 90L) ||
                    (o.deliveryMode == "SHIP" && o.status == "ACCEPTED" && shipAgeS >= 48L * 3600L)
                )
                val totalQty = o.lines.sumOf { it.qty }
                val isLargeOrder = totalQty >= 8 || o.subtotal >= 1500
                val canAutoOffer = !vendor && !o.allowAutoDelivery && o.deliveryMode == "MARKETPLACE" &&
                    o.status in setOf("PLACED", "FINDING_RIDER", "ACCEPTED", "READY") &&
                    curTask != null && curTask.status in setOf("SEARCHING", "NO_DRIVER")
                if (canAutoOffer) {
                    var autoQuote by remember(o.id, curTask?.status) { mutableStateOf<com.bucks.app.data.AutoDeliveryQuote?>(null) }
                    LaunchedEffect(o.id, curTask?.status, o.deliveryMode, o.allowAutoDelivery) {
                        autoQuote = ResilienceBackend.autoDeliveryQuote(o.id)
                    }
                    autoQuote?.let { q ->
                        if (q.autoFee > 0 && q.autosOnline > 0) {
                            val titleText = when {
                                q.autoSuggestReason == "LARGE_ORDER" || isLargeOrder -> "Large order — optional Auto delivery"
                                q.autoSuggestReason == "NO_BIKE" || q.autoSuggested -> "No bike rider nearby — voluntary Auto delivery"
                                else -> "Optional Auto delivery"
                            }
                            BucksCard(Modifier.padding(top = 10.dp), padding = 14) {
                                Text(titleText, style = MaterialTheme.typography.titleSmall)
                                Muted(
                                    "Bike riders are tried first. Upfront Auto price: ₹${q.autoFee} (${if (q.extraFee > 0) "+₹${q.extraFee} vs bike ₹${q.bikeFee}" else "same as bike"}) · ${q.distanceKm} km · ${q.autosOnline} auto${if (q.autosOnline == 1) "" else "s"} online. We only switch if you approve.",
                                    Modifier.padding(top = 4.dp)
                                )
                                SmallButton(
                                    if (resBusy) "Updating…" else "Approve Auto delivery · ₹${q.autoFee}",
                                    Modifier.padding(top = 10.dp),
                                    enabled = !resBusy
                                ) {
                                    resBusy = true
                                    scope.launch {
                                        runCatching { ResilienceBackend.buyerChooseAutoDelivery(o.id) }
                                            .onSuccess {
                                                reload()
                                                task = runCatching { commerce.taskForOrder(orderId) }.getOrNull()
                                                vm.toast("Auto delivery approved at ₹${q.autoFee} — ringing nearby autos!")
                                            }
                                            .onFailure { vm.toast(resilienceErr(it)) }
                                        resBusy = false
                                    }
                                }
                            }
                        }
                    }
                } else if (!vendor && o.allowAutoDelivery && curTask != null && curTask.status in setOf("SEARCHING", "NO_DRIVER")) {
                    Notice("Auto delivery approved — ringing nearby autos.", Modifier.padding(top = 10.dp))
                }
                if (canEscape) {
                    val canBoost = curTask != null && curTask.status in setOf("SEARCHING", "NO_DRIVER")
                    val canPickup = o.deliveryMode in setOf("MARKETPLACE", "STORE_RIDER", "SELF_DELIVERY")
                    BuyerEscapePanel(canBoost = canBoost, canPickup = canPickup, boostTotal = o.boostFee, busy = resBusy,
                        onBoost = { amt -> resBusy = true; scope.launch { runCatching { ResilienceBackend.buyerEscapeOrder(o.id, "BOOST", amt) }.onSuccess { reload(); task = runCatching { commerce.taskForOrder(orderId) }.getOrNull(); vm.toast("Added +₹$amt — ringing riders again!") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false } },
                        onPickup = { resBusy = true; scope.launch { runCatching { ResilienceBackend.buyerEscapeOrder(o.id, "PICKUP", 0) }.onSuccess { reload(); vm.toast("Switched to Pickup (₹0 fee).") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false } },
                        onCancel = { resBusy = true; scope.launch { runCatching { ResilienceBackend.buyerEscapeOrder(o.id, "CANCEL", 0) }.onSuccess { reload(); vm.toast("Order cancelled free.") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false } },
                        modifier = Modifier.padding(top = 10.dp))
                }

                BucksCard(Modifier.padding(top = 14.dp)) {
                    o.lines.forEach { OrderLineRow(it) }
                    OrderTotals(o, forShop = vendor)
                    if (o.deliveryMode !in setOf("PICKUP", "SHIP") && o.dropLabel.isNotBlank()) Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.Place, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant); Muted(" ${o.dropLabel}") }
                }

                if (o.deliveryMode != "PICKUP") LocationNoteCard(o.locationNote, canEdit = orderLive(o.status), onEdit = { showNoteEdit = true }, modifier = Modifier.padding(top = 12.dp))
                if (!vendor && o.deliveryMode !in setOf("PICKUP", "SHIP") && orderLive(o.status)) {
                    BucksCard(Modifier.padding(top = 10.dp), padding = 14) {
                        Text("Drop preferences", style = MaterialTheme.typography.titleSmall)
                        Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf("HAND_TO_ME" to "Hand to me", "LEAVE_AT_DOOR" to "Doorstep", "SECURITY" to "Security").forEach { (code, label) ->
                                FilterChip(
                                    selected = o.handoverMode == code,
                                    onClick = {
                                        if (resBusy) return@FilterChip
                                        resBusy = true
                                        scope.launch {
                                            runCatching { ResilienceBackend.setDropInstructions(o.id, code, o.ringBell) }
                                                .onSuccess { reload(); vm.toast("Drop preference saved.") }
                                                .onFailure { vm.toast(resilienceErr(it)) }
                                            resBusy = false
                                        }
                                    },
                                    label = { Text(label) }
                                )
                            }
                        }
                        Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("Ring doorbell", style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                            Switch(checked = o.ringBell, enabled = !resBusy, onCheckedChange = { next ->
                                resBusy = true
                                scope.launch {
                                    runCatching { ResilienceBackend.setDropInstructions(o.id, o.handoverMode, next) }
                                        .onSuccess { reload() }
                                        .onFailure { vm.toast(resilienceErr(it)) }
                                    resBusy = false
                                }
                            })
                        }
                    }
                }
                if (vendor && o.status == "DELIVERY_FAILED" && o.returnStatus == "RETURNING") {
                    BucksCard(Modifier.padding(top = 10.dp), padding = 14) {
                        Text("Return to shop", style = MaterialTheme.typography.titleSmall)
                        Muted(
                            if (returnPin != null) "Share return PIN $returnPin with the rider, or tap below once you receive the parcel."
                            else "Confirm below once the rider returns the parcel.",
                            Modifier.padding(top = 4.dp)
                        )
                        SmallButton(if (resBusy) "Confirming…" else "Confirm parcel returned", Modifier.padding(top = 10.dp), enabled = !resBusy) {
                            resBusy = true
                            scope.launch {
                                runCatching { ResilienceBackend.confirmDeliveryReturn(o.id) }
                                    .onSuccess { reload(); returnPin = null; vm.toast("Parcel return confirmed.") }
                                    .onFailure { vm.toast(resilienceErr(it)) }
                                resBusy = false
                            }
                        }
                    }
                } else if (o.status == "DELIVERY_FAILED" && o.returnStatus == "RETURNED") {
                    Notice("Parcel returned to shop and confirmed.", Modifier.padding(top = 10.dp))
                }
                if (!o.proofPhotoUrl.isNullOrBlank()) {
                    val viewUrl = proofUrl
                    val uriHandler = androidx.compose.ui.platform.LocalUriHandler.current
                    BucksCard(Modifier.padding(top = 10.dp), padding = 14) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Rounded.PhotoCamera, null, tint = MaterialTheme.status.good)
                            Column(Modifier.weight(1f).padding(start = 10.dp)) {
                                Text("Doorstep photo proof", style = MaterialTheme.typography.titleSmall)
                                Muted("Uploaded by your delivery rider.")
                            }
                            if (viewUrl != null) SmallButton("View", tonal = true) { runCatching { uriHandler.openUri(viewUrl) } }
                        }
                    }
                }
                ShipToCard(o, Modifier.padding(top = 12.dp))
                ShipmentCard(o, Modifier.padding(top = 12.dp))
                SectionTitle(stringResource(R.string.g6_order_progress), Modifier.padding(top = 22.dp, bottom = 10.dp))
                if (o.status == "PLACED" && !vendor) AcceptCountdown(o.acceptBy)
                OrderTimeline(o.status, o.deliveryMode, task, forShop = vendor, cancelledBy = o.cancelledBy, carrier = o.carrier, ringWindowS = vm.dispatch.ringWindowS)
                if (!vendor && o.status == "DELIVERED") OrderReviewCard(vm, o.id, o.listingId, commerce.titleOf(o.listingId))
                // Phase 1b B5 (switch app_person_trust): the shop rates the customer once, within 30 days of delivery (rate_buyer).
                if (vendor && o.status == "DELIVERED" && com.bucks.app.data.Features.has(com.bucks.app.data.Features.PERSON_TRUST)) BuyerVoteCard(vm, o.id)

                if (!vendor) {
                    // The shop is paid for what it sells (and its own rider's fee); a Bucks rider's fee goes to the rider at the door.
                    val payable = o.payment == "UPI" && o.status in setOf("ACCEPTED", "READY", "PICKED_UP", "SHIPPED", "DELIVERED")
                    val riderNote = if (o.feeAtDoor > 0) stringResource(R.string.g6_order_rider_note, rupees(o.feeAtDoor)) else ""
                    fun withNote(text: String) = if (riderNote.isEmpty()) text else "$text $riderNote"
                    val msgNoUpiApp = stringResource(R.string.g6_order_no_upi_app)
                    if (payable) {
                        val upi = contact?.upiUri
                        PrimaryButton(stringResource(R.string.g6_order_pay_upi_btn, rupees(o.toShop)), Modifier.padding(top = 18.dp), enabled = upi != null) {
                            if (upi == null) return@PrimaryButton
                            if (!openUpi(ctx, upiPayUri(upi, o.toShop, "Bucks order ${shortOrderId(o.id)}"))) vm.toast(msgNoUpiApp)
                        }
                        Muted(when { upi != null -> withNote(stringResource(R.string.g6_order_upi_opens, title)); contact == null -> stringResource(R.string.g6_order_upi_loading); else -> withNote(stringResource(R.string.g6_order_upi_none, title)) }, Modifier.padding(top = 6.dp).fillMaxWidth(), TextAlign.Center)
                        when (o.paymentState) {
                            "CONFIRMED" -> Notice("Payment confirmed by $title.", Modifier.padding(top = 10.dp))
                            "CLAIMED" -> Notice("Payment marked sent" + (o.paymentRef?.takeIf { it.isNotBlank() }?.let { " (Ref: $it)" } ?: "") + " — waiting for $title to confirm.", Modifier.padding(top = 10.dp))
                            "DISPUTED" -> Notice("$title hasn't received payment yet. Check your UPI app or call the shop.", Modifier.padding(top = 10.dp))
                        }
                        if (o.paymentState != "CONFIRMED") {
                            SmallButton(
                                if (resBusy) "Updating…" else if (o.paymentState == "CLAIMED") "Update payment reference" else "I've paid",
                                Modifier.fillMaxWidth().padding(top = 8.dp), tonal = true, enabled = !resBusy
                            ) { payRefInput = o.paymentRef.orEmpty(); showClaimPay = true }
                        }
                    } else if (o.payment == "UPI" && o.status == "PLACED") Muted(withNote(stringResource(R.string.g6_order_upi_after_accept, title)), Modifier.padding(top = 18.dp).fillMaxWidth(), TextAlign.Center)
                    else if (o.payment == "COD" && orderLive(o.status)) Notice(stringResource(R.string.g6_order_cod_ready, rupees(o.total)), Modifier.padding(top = 18.dp))

                    if (o.shipped && o.status == "SHIPPED") PrimaryButton(stringResource(R.string.g6_order_received), Modifier.padding(top = 10.dp)) { commerce.markDelivered(o.id) }
                    if (orderDone(o.status) && o.lines.isNotEmpty()) {
                        TintButton("Order again", Modifier.padding(top = 10.dp)) {
                            commerce.reorder(o) { vm.open(com.bucks.app.ui.nav.Routes.CLOUD_CART) }
                        }
                    }
                    val t = task
                    if (t != null && t.status != "COMPLETED" && t.status != "PAID" && t.status != "CANCELLED") TintButton(stringResource(R.string.g6_order_track), Modifier.padding(top = 10.dp)) { onTrack(t.id) }
                } else when (o.status) {
                    "PLACED" -> Column(Modifier.padding(top = 18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (o.deliveryMode in setOf("MARKETPLACE", "STORE_RIDER")) DeliverySupplyBanner(supply)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            SmallButton(if (acting || resBusy) stringResource(R.string.g6_order_working) else if (o.deliveryMode in setOf("MARKETPLACE", "STORE_RIDER")) "Accept / Deliver" else stringResource(R.string.g6_accept), Modifier.weight(1f), enabled = !acting && !resBusy) {
                                if (o.deliveryMode in setOf("MARKETPLACE", "STORE_RIDER")) showSmartAccept = true else commerce.respondOrder(o.id, true)
                            }
                            SmallButton(stringResource(R.string.g6_order_reject), Modifier.weight(1f), tonal = true, enabled = !acting && !resBusy) { confirmReject = true }
                        }
                    }
                    "FINDING_RIDER" -> Notice("Finding a delivery rider first. We'll ring you as soon as one confirms.", Modifier.padding(top = 18.dp))
                    "ACCEPTED" -> Column(Modifier.padding(top = 18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (o.shipped) PrimaryButton(if (acting) stringResource(R.string.g6_order_working) else stringResource(R.string.g6_order_mark_shipped), enabled = !acting) { showShip = true }
                        else if (o.deliveryMode == "SELF_DELIVERY") PrimaryButton(if (resBusy) stringResource(R.string.g6_order_working) else "Enter customer PIN to finish", enabled = !resBusy) { showPinEntry = true }
                        else PrimaryButton(if (acting) stringResource(R.string.g6_order_working) else if (o.deliveryMode == "PICKUP") stringResource(R.string.g6_order_btn_ready) else stringResource(R.string.g6_order_btn_packed), enabled = !acting) { commerce.updateOrderStatus(o.id, "READY") }
                    }
                    "SHIPPED" -> if (o.shipped) PrimaryButton(if (acting) stringResource(R.string.g6_order_working) else stringResource(R.string.g6_order_mark_delivered), Modifier.padding(top = 18.dp), enabled = !acting) { commerce.markDelivered(o.id) }
                    "READY" -> if (o.deliveryMode == "PICKUP") PrimaryButton(if (acting) stringResource(R.string.g6_order_working) else stringResource(R.string.g6_order_btn_collected), Modifier.padding(top = 18.dp), enabled = !acting) { commerce.updateOrderStatus(o.id, "DELIVERED") }
                               else if (o.deliveryMode == "SELF_DELIVERY") PrimaryButton(if (resBusy) stringResource(R.string.g6_order_working) else "Enter customer PIN to finish", Modifier.padding(top = 18.dp), enabled = !resBusy) { showPinEntry = true }
                    else -> {}
                }
                if (vendor && o.status !in setOf("CANCELLED", "REJECTED")) {
                    Spacer(Modifier.height(10.dp))
                    if (o.paymentState == "CONFIRMED") {
                        Notice("Payment confirmed" + (o.paymentRef?.takeIf { it.isNotBlank() }?.let { " (Ref: $it)" } ?: "") + ".")
                    } else if (o.status != "PLACED" || o.paymentState == "CLAIMED") {
                        BucksCard {
                            Text(
                                when (o.paymentState) {
                                    "CLAIMED" -> "Customer says they paid ${rupees(o.toShop)}"
                                    "DISPUTED" -> "Payment not verified yet"
                                    else -> "Payment confirmation (${paymentLabel(o.payment)})"
                                },
                                style = MaterialTheme.typography.titleSmall
                            )
                            val refTxt = o.paymentRef?.takeIf { it.isNotBlank() }
                            Muted(
                                if (refTxt != null) "Reference: $refTxt · check your bank/UPI app before confirming."
                                else "Confirm once you receive ${rupees(if (o.payment == "COD") o.total else o.toShop)}.",
                                Modifier.padding(top = 2.dp)
                            )
                            Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                SmallButton(if (resBusy) "Saving…" else "Payment received", Modifier.weight(1f), enabled = !resBusy) {
                                    resBusy = true; scope.launch {
                                        runCatching { Backend.vendorConfirmPayment(o.id, true) }
                                            .onSuccess { reload(); vm.toast("Payment confirmed.") }
                                            .onFailure { vm.toast(resilienceErr(it)) }
                                        resBusy = false
                                    }
                                }
                                if (o.paymentState == "CLAIMED") {
                                    SmallButton("Not received", Modifier.weight(1f), tonal = true, enabled = !resBusy) {
                                        resBusy = true; scope.launch {
                                            runCatching { Backend.vendorConfirmPayment(o.id, false) }
                                                .onSuccess { reload(); vm.toast("Customer notified to check payment.") }
                                                .onFailure { vm.toast(resilienceErr(it)) }
                                            resBusy = false
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if (hasContact(o)) {
                    val phone = contact?.phone
                    val who = if (vendor) (if (phone != null && customer != null) customer else null) else (if (phone != null) title else null)
                    GhostButton(if (who != null) stringResource(R.string.g6_order_call_name, who) else stringResource(if (vendor) R.string.g6_order_call_customer else R.string.g6_order_call_shop), Modifier.padding(top = 10.dp), enabled = phone != null) { phone?.let { dial(ctx, it) } }
                }
                // Secondary, rare & destructive actions live under one calm sheet so the main CTA always stands out.
                TextButton({ showMore = true }, Modifier.fillMaxWidth().padding(top = 6.dp).heightIn(min = 48.dp)) {
                    Text(if (vendor) "More order options" else "Need help?")
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }
    // The order as the shop sees it (null for the buyer): decides which cancel the dialog runs.
    val shopOrder = commerce.orders[orderId]?.takeIf { it.buyerId != social.me?.id }
    val shopSide = shopOrder != null
    var busy by remember { mutableStateOf(false) }
    if (confirmCancel) CancelSheet(
        title = stringResource(R.string.g6_order_cancel_title),
        message = when {
            shopOrder == null -> stringResource(R.string.g6_order_cancel_msg_buyer)
            shopOrder.shipped -> stringResource(if (shopOrder.payment == "UPI") R.string.g6_order_cancel_msg_ship_upi else R.string.g6_order_cancel_msg_ship)
            shopOrder.deliveryMode == "PICKUP" -> stringResource(if (shopOrder.payment == "UPI") R.string.g6_order_cancel_msg_pickup_upi else R.string.g6_order_cancel_msg_pickup)
            else -> stringResource(if (shopOrder.payment == "UPI") R.string.g6_order_cancel_msg_rider_upi else R.string.g6_order_cancel_msg_rider)
        },
        reasons = if (shopSide) CancelReasons.shop else CancelReasons.buyer, requireReason = shopSide, confirmLabel = stringResource(R.string.g6_order_cancel), busy = busy,
        onConfirm = { code, _ -> busy = true
            val done = { ok: Boolean -> busy = false; if (ok) confirmCancel = false }
            if (shopSide) commerce.updateOrderStatus(orderId, "CANCELLED", code, done) else commerce.cancelOrder(orderId, code, done) },
        onDismiss = { confirmCancel = false })
    if (showShip) ShipSheet({ showShip = false }) { c, t, u -> showShip = false; commerce.shipOrder(orderId, c, t, u) }
    if (confirmReject) CancelSheet(
        title = stringResource(R.string.g6_order_reject_title), message = stringResource(R.string.g6_order_reject_msg),
        reasons = CancelReasons.shopReject, requireReason = true, confirmLabel = stringResource(R.string.g6_order_reject_btn), reasonTitle = stringResource(R.string.g6_order_reject_reason), busy = busy,
        onConfirm = { code, _ -> busy = true; commerce.respondOrder(orderId, false, code) { ok -> busy = false; if (ok) confirmReject = false } },
        onDismiss = { confirmReject = false })
    if (showNoteEdit && o != null) LocationNoteSheet(o.locationNote, busy = resBusy, onDismiss = { showNoteEdit = false }) { note ->
        resBusy = true; scope.launch { runCatching { ResilienceBackend.confirmLocationNote("ORDER", orderId, note) }.onSuccess { showNoteEdit = false; reload(); vm.toast("Directions saved.") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false }
    }
    if (showIssue) ReportIssueSheet(busy = resBusy, onDismiss = { showIssue = false }) { issue, note ->
        resBusy = true; scope.launch { runCatching { ResilienceBackend.reportOrderIssue(orderId, issue, note) }.onSuccess { showIssue = false; reload(); vm.toast("Issue reported — the other side was alerted.") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false }
    }
    if (showResolveIssue && o != null) {
        var resolveNote by remember(o.id) { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { if (!resBusy) showResolveIssue = false },
            title = { Text("Mark issue resolved") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Muted("Add an optional note (for example, UPI reference or what was settled). Both sides will see it.")
                    BucksField(resolveNote, { resolveNote = it.take(260) }, "Resolution note (optional)", "e.g. UPI received · Ref 1234", singleLine = false, minLines = 2)
                }
            },
            confirmButton = {
                Button({
                    resBusy = true
                    scope.launch {
                        runCatching { ResilienceBackend.resolveOrderIssue(o.id, resolveNote.trim()) }
                            .onSuccess { showResolveIssue = false; reload(); vm.toast("Order issue marked resolved.") }
                            .onFailure { vm.toast(resilienceErr(it)) }
                        resBusy = false
                    }
                }, enabled = !resBusy) { Text(if (resBusy) "Updating…" else "Resolve") }
            },
            dismissButton = {
                TextButton({ showResolveIssue = false }, enabled = !resBusy) { Text("Cancel") }
            }
        )
    }
    if (showSmartAccept && o != null) SmartAcceptSheet(supply, busy = resBusy, onDismiss = { showSmartAccept = false }, onChoice = { mode ->
        resBusy = true; scope.launch { runCatching { ResilienceBackend.acceptOrderSmart(orderId, mode, null) }.onSuccess { showSmartAccept = false; reload(); vm.toast("Order updated.") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false }
    }, onReject = { showSmartAccept = false; confirmReject = true })
    if (showAssign && o != null) AssignAdminSheet(admins, o.assignedTo, busy = resBusy, onDismiss = { showAssign = false }) { a ->
        resBusy = true; scope.launch { runCatching { ResilienceBackend.assignOrderHandler(orderId, a.profileId) }.onSuccess { showAssign = false; reload(); vm.toast("Assigned to ${a.name}.") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false }
    }
    if (showUnavailable && o != null) UnavailableItemsSheet(o, busy = resBusy, onDismiss = { showUnavailable = false }) { ids, note ->
        resBusy = true; scope.launch { runCatching { ResilienceBackend.proposeOrderItemChange(orderId, ids, note) }.onSuccess { showUnavailable = false; reload(); vm.toast("Sent stock update to customer.") }.onFailure { vm.toast(resilienceErr(it)) }; resBusy = false }
    }
    if (showPinEntry) SelfDeliveryPinDialog(busy = resBusy, onDismiss = { showPinEntry = false }) { pin ->
        resBusy = true; scope.launch { runCatching { ResilienceBackend.completeSelfDelivery(orderId, pin) }.onSuccess { showPinEntry = false; reload(); vm.toast("Delivery completed!") }.onFailure { vm.toast(resilienceErr(it, "Wrong PIN.")) }; resBusy = false }
    }
    if (showClaimPay && o != null) AlertDialog(
        onDismissRequest = { if (!resBusy) showClaimPay = false },
        title = { Text("Confirm payment sent") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Muted("Add your UPI transaction reference so the shop can verify quickly (optional).")
                OutlinedTextField(
                    value = payRefInput,
                    onValueChange = { payRefInput = it.take(64) },
                    label = { Text("Reference / UTR") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
            }
        },
        confirmButton = {
            TextButton(enabled = !resBusy, onClick = {
                resBusy = true; scope.launch {
                    runCatching { Backend.buyerClaimPayment(o.id, payRefInput) }
                        .onSuccess { showClaimPay = false; reload(); vm.toast("Shop alerted to confirm payment.") }
                        .onFailure { vm.toast(resilienceErr(it)) }
                    resBusy = false
                }
            }) { Text(if (resBusy) "Sending…" else "Mark as paid") }
        },
        dismissButton = { TextButton(enabled = !resBusy, onClick = { showClaimPay = false }) { Text("Cancel") } }
    )
    if (showMore && o != null) {
        val isVendor = o.buyerId != social.me?.id
        val canCancel = (!isVendor && OrderUiState.canBuyerCancel(o.status)) || (isVendor && OrderUiState.canVendorCancel(o.status))
        val lblCancel = stringResource(R.string.g6_order_cancel)
        val actions = buildList {
            if (isVendor && OrderUiState.canAssignOrFlagStock(o.status) && admins.isNotEmpty()) add(BucksSheetAction("Assign admin", Icons.Rounded.PersonAddAlt) { showAssign = true })
            if (isVendor && OrderUiState.canAssignOrFlagStock(o.status)) add(BucksSheetAction("Item out of stock?", Icons.Rounded.Inventory2) { showUnavailable = true })
            add(BucksSheetAction("Report an issue", Icons.Rounded.ReportProblem) { showIssue = true })
            if (canCancel) add(BucksSheetAction(lblCancel, Icons.Rounded.Cancel, destructive = true) { confirmCancel = true })
        }
        BucksActionSheet(title = if (isVendor) "Order options" else "Need help?", actions = actions, onDismiss = { showMore = false })
    }
}

/** Contact details are shared while the order is live or delivered, and after the shop cancelled an accepted one (for a refund). */
private fun hasContact(o: CloudOrderRow) = orderLive(o.status) || o.status == "DELIVERED" || (o.status == "CANCELLED" && o.cancelledBy == "SHOP")

/**
 * PLACED -> ACCEPTED -> (READY) -> PICKED_UP -> DELIVERED, or a terminal REJECTED / CANCELLED with a plain explanation.
 * [forShop] words it for the shop; the buyer sees the pickup PIN while the rider is on the way to or at the shop, which is when
 * the rider calls for it (advance_task checks it at pick-up, not at the door).
 */
@Composable
fun OrderTimeline(status: String, mode: String, task: TaskRow?, forShop: Boolean = false, cancelledBy: String? = null, carrier: String = "", ringWindowS: Long = 180) {
    if (status == "REJECTED" || status == "CANCELLED" || status == "DELIVERY_FAILED") {
        val byShop = cancelledBy == "SHOP"
        val head = when {
            status == "DELIVERY_FAILED" -> if (forShop) "Delivery failed — parcel returning" else "Delivery attempt failed"
            status == "REJECTED" -> if (forShop) stringResource(R.string.g6_tl_rejected_shop) else stringResource(R.string.g6_tl_rejected_buyer)
            byShop -> if (forShop) stringResource(R.string.g6_tl_you_cancelled) else stringResource(R.string.g6_tl_shop_cancelled)
            else -> if (forShop) stringResource(R.string.g6_tl_customer_cancelled) else stringResource(R.string.g6_tl_you_cancelled)
        }
        val detail = when {
            status == "DELIVERY_FAILED" -> if (forShop) "The rider could not reach the customer. Call the customer to arrange redelivery or pickup." else "The rider could not reach you. Call the shop to arrange redelivery or pickup."
            status == "REJECTED" -> if (forShop) stringResource(R.string.g6_tl_rejected_shop_detail) else stringResource(R.string.g6_tl_rejected_buyer_detail)
            byShop -> if (forShop) stringResource(R.string.g6_tl_shop_cancelled_shop_detail) else stringResource(R.string.g6_tl_shop_cancelled_buyer_detail)
            else -> if (forShop) stringResource(R.string.g6_tl_customer_cancelled_detail) else stringResource(R.string.g6_tl_nothing_charged)
        }
        BucksCard {
            Row(verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.Info, null, tint = MaterialTheme.colorScheme.error); Text(head, style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(start = 10.dp)) }
            Muted(detail, Modifier.padding(top = 8.dp))
        }
        return
    }
    val pickup = mode == "PICKUP"; val ship = mode == "SHIP"
    val sPlaced = stringResource(R.string.g6_tl_step_placed); val sAccepted = stringResource(R.string.g6_tl_step_accepted)
    val sDelivered = stringResource(R.string.g6_order_st_delivered)
    val steps = if (ship) listOf("PLACED" to sPlaced, "ACCEPTED" to sAccepted, "SHIPPED" to stringResource(R.string.g6_order_st_shipped), "DELIVERED" to sDelivered)
                else if (pickup) listOf("PLACED" to sPlaced, "ACCEPTED" to sAccepted, "READY" to stringResource(R.string.g6_order_st_ready_pickup), "DELIVERED" to stringResource(R.string.g6_order_st_collected))
                else listOf("PLACED" to sPlaced, "ACCEPTED" to sAccepted, "PICKED_UP" to stringResource(R.string.g6_tl_step_picked_up), "DELIVERED" to sDelivered)
    val order = listOf("PLACED", "FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP", "SHIPPED", "DELIVERED")
    val at = order.indexOf(status).coerceAtLeast(0)
    val cur = if (status == "FINDING_RIDER") "PLACED" else if (!pickup && status == "READY") "ACCEPTED" else status
    // The rider asks for the PIN at the shop (ARRIVED -> IN_PROGRESS), so it is shown until then and not after.
    val pin = task?.takeIf { it.status in setOf("SEARCHING", "MATCHED", "ARRIVED") }?.pin?.takeIf { it.isNotBlank() }
    Column {
        steps.forEachIndexed { i, (key, label) ->
            val idx = order.indexOf(key)
            val detail = when (key) {
                "PLACED" -> if (ship) (if (forShop) stringResource(R.string.g6_tl_placed_ship_shop) else stringResource(R.string.g6_tl_placed_ship_buyer)) else if (forShop) stringResource(R.string.g6_tl_placed_shop) else stringResource(R.string.g6_tl_placed_buyer)
                "SHIPPED" -> if (forShop) (if (carrier.isBlank()) stringResource(R.string.g6_tl_shipped_shop) else stringResource(R.string.g6_tl_shipped_shop_carrier, carrier)) else (if (carrier.isBlank()) stringResource(R.string.g6_tl_shipped_buyer) else stringResource(R.string.g6_tl_shipped_buyer_carrier, carrier))
                "ACCEPTED" -> when {
                    ship -> if (forShop) stringResource(R.string.g6_tl_acc_ship_shop) else stringResource(R.string.g6_tl_acc_ship_buyer)
                    pickup -> if (forShop) stringResource(R.string.g6_tl_acc_pickup_shop) else stringResource(R.string.g6_tl_acc_pickup_buyer)
                    forShop -> if (status == "READY") stringResource(R.string.g6_tl_acc_ready_shop) else stringResource(R.string.g6_tl_acc_ringing_shop)
                    else -> {
                        // A request still SEARCHING past the ring window has run out, even before the server's expiry has marked it (same rule as the delivery tracker).
                        val stale = task?.status == "SEARCHING" && (secondsSince(task.statusAt.ifBlank { task.createdAt }) ?: 0) >= ringWindowS
                        val rider = when (if (stale) "NO_DRIVER" else task?.status) {
                            null -> stringResource(R.string.g6_tl_rider_finding)
                            "SEARCHING" -> stringResource(R.string.g6_tl_rider_ringing)
                            "NO_DRIVER" -> stringResource(R.string.g6_tl_rider_none)
                            "CANCELLED" -> stringResource(R.string.g6_tl_rider_cancelled)
                            "ARRIVED" -> stringResource(R.string.g6_tl_rider_at_shop)
                            else -> stringResource(R.string.g6_tl_rider_coming)
                        }
                        listOfNotNull(if (status == "READY") stringResource(R.string.g6_tl_packed) else null, rider, pin?.let { stringResource(R.string.g6_tl_pin_note, it) }).joinToString(" ")
                    }
                }
                "READY" -> if (forShop) stringResource(R.string.g6_tl_ready_shop) else stringResource(R.string.g6_tl_ready_buyer)
                "PICKED_UP" -> if (forShop) stringResource(R.string.g6_tl_picked_shop) else stringResource(R.string.g6_tl_picked_buyer)
                else -> if (forShop) stringResource(R.string.g6_tl_done_shop) else stringResource(R.string.g6_tl_done_buyer)
            }
            StatusLine(label, detail, done = idx < at && key != cur, now = key == cur, last = i == steps.lastIndex)
        }
    }
}

/**
 * "How was it?" on a delivered order: the arrows open the feedback box, and the vote is saved as a verified review (review with
 * p_order), the strongest kind there is. A down needs a reason. Once given, the card shows the arrow instead.
 */
@Composable
private fun OrderReviewCard(vm: BucksViewModel, orderId: String, listingId: String, shop: String) {
    val scope = rememberCoroutineScope()
    var mine by remember(orderId) { mutableStateOf<Int?>(null) }; var loaded by remember(orderId) { mutableStateOf(false) }
    var voting by remember { mutableStateOf<Int?>(null) }; var busy by remember { mutableStateOf(false) }
    LaunchedEffect(orderId) { mine = runCatching { Backend.myOrderReview(orderId) }.getOrNull(); loaded = true }
    if (!loaded) return
    BucksCard(Modifier.padding(top = 16.dp)) {
        val v = mine
        if (v != null) Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(if (v > 0) Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward, if (v > 0) stringResource(R.string.g6_cd_recommended) else stringResource(R.string.g6_cd_not_recommended), tint = if (v > 0) MaterialTheme.status.good else MaterialTheme.status.bad)
            Muted("  " + stringResource(R.string.g6_review_thanks_verified))
        } else {
            Text(stringResource(R.string.g6_review_how), style = MaterialTheme.typography.titleMedium)
            Muted(stringResource(R.string.g6_review_votes_hint), Modifier.padding(top = 2.dp))
            Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                VoteArrow(true, false, Modifier.weight(1f)) { voting = 1 }; VoteArrow(false, false, Modifier.weight(1f)) { voting = -1 }
            }
        }
    }
    val msgPosted = stringResource(R.string.g6_review_posted); val msgSendFailed = stringResource(R.string.g6_review_send_failed)
    voting?.let { start -> VoteFeedbackSheet(stringResource(R.string.g6_review_sheet_title, shop), start, busy = busy, askReason = true, onSubmit = { vote, text, reason ->
        scope.launch { busy = true
            runCatching { Backend.review(listingId, null, orderId, vote > 0, text, reason) }
                .onSuccess { mine = vote; voting = null; vm.toast(msgPosted) }
                .onFailure { vm.toast(it.message?.substringAfter("message\":\"")?.substringBefore('"')?.takeIf { m -> m.length in 3..120 } ?: msgSendFailed) }
            busy = false } }, onDismiss = { voting = null }) }
}


/** While the shop decides: a live "Shop has 3:42 to accept" so waiting doesn't feel like nothing is happening. */
@Composable
private fun AcceptCountdown(acceptBy: String) {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(acceptBy) { while (true) { now = System.currentTimeMillis(); kotlinx.coroutines.delay(1000) } }
    val left = epochMillis(acceptBy) - now
    Surface(color = MaterialTheme.colorScheme.secondaryContainer, shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp)) {
        Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.HourglassTop, null, tint = MaterialTheme.colorScheme.onSecondaryContainer)
            Text(if (left <= 0) stringResource(R.string.g6_order_accept_timeout) else stringResource(R.string.g6_order_accept_left, if (left > 3_600_000) stringResource(R.string.g6_order_dur_hm, (left / 3_600_000).toInt(), (left / 60_000 % 60).toInt()) else mmss(left)),
                style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSecondaryContainer, modifier = Modifier.padding(start = 10.dp))
        }
    }
}


/** The shop's ↑/↓ on a customer after a delivered order (rate_buyer). A ↓ needs a reason; the comment is optional. Once per order. */
@Composable
private fun BuyerVoteCard(vm: BucksViewModel, orderId: String) {
    val scope = rememberCoroutineScope()
    var vote by remember(orderId) { mutableStateOf(0) }; var reason by remember(orderId) { mutableStateOf<String?>(null) }
    var comment by remember(orderId) { mutableStateOf("") }; var busy by remember { mutableStateOf(false) }; var done by remember(orderId) { mutableStateOf(false) }
    BucksCard(Modifier.padding(top = 14.dp)) {
        Text(stringResource(R.string.gl_rate_buyer_title), style = MaterialTheme.typography.titleMedium)
        if (done) { Muted(stringResource(R.string.gl_rate_buyer_done), Modifier.padding(top = 6.dp)); return@BucksCard }
        Muted(stringResource(R.string.gl_rate_buyer_body), Modifier.padding(top = 4.dp, bottom = 10.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            VoteMini(true, vote == 1, null, Modifier.weight(1f)) { vote = if (vote == 1) 0 else 1 }
            VoteMini(false, vote == -1, null, Modifier.weight(1f)) { vote = if (vote == -1) 0 else -1 }
        }
        if (vote == -1) Box(Modifier.padding(top = 10.dp)) { ReasonChips(reason) { reason = it } }
        if (vote != 0) {
            OutlinedTextField(comment, { comment = it.take(300) }, Modifier.fillMaxWidth().padding(top = 10.dp), placeholder = { Text(stringResource(R.string.g5_comment_optional)) }, minLines = 2)
            PrimaryButton(stringResource(R.string.g5_post_feedback), Modifier.padding(top = 10.dp), enabled = !busy && (vote == 1 || reason != null)) {
                busy = true; scope.launch {
                    runCatching { com.bucks.app.data.Phase1b.rateBuyer(orderId, vote, comment.trim(), if (vote == -1) reason else null) }
                        .onSuccess { done = true }.onFailure { e -> vm.toast(Regex("\"message\"\\s*:\\s*\"([^\"]+)\"").find(e.message ?: "")?.groupValues?.get(1) ?: com.bucks.app.data.Str.get(R.string.g5_something_wrong)) }
                    busy = false }
            }
        }
    }
}
