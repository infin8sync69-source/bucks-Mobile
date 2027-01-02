package com.bucks.app.ui

import com.bucks.app.R
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateMap
import com.bucks.app.data.*
import io.github.jan.supabase.realtime.RealtimeChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * Cloud commerce state: a cart over cloud items with one part per store, checkout through `place_order`, the buyer's orders,
 * and the vendor's live order inbox. Same shape as [Social]: plain Compose state, actions wrapped in [go] so a
 * failure becomes a toast. Reached as `vm.commerce`.
 */
class Commerce(private val scope: CoroutineScope, private val social: Social, private val toast: (String) -> Unit) {
    /** One cart line: a cloud item and how many of it. */
    data class Line(val item: ItemRow, val qty: Int) { val amount: Int get() = item.price * qty }
    /** One store's part of the cart. Each store becomes its own order with its own delivery, fee and payment. */
    data class StoreCart(val listing: ListingRow, val lines: List<Line>) { val amount: Int get() = lines.sumOf { it.amount }; val count: Int get() = lines.sumOf { it.qty } }
    /** How one store's order is delivered and paid; chosen per store in the cart. */
    data class Choice(val mode: String, val payment: String, val dropLabel: String, val address: AddressRow? = null)

    // ---------- cart ----------
    /** The cart, by store, in the order the first item from each was added. Empty while nothing is in it. Saved on the phone, so it
     *  survives the app being closed (the server prices every line again when the order is placed). */
    var stores by mutableStateOf<List<StoreCart>>(restoreCart()); private set
    private fun putStores(v: List<StoreCart>) { stores = v; saveCart(v) }
    /** Total number of pieces in the cart across every store, for the cart badge. */
    val count: Int get() = stores.sumOf { it.count }
    val subtotal: Int get() = stores.sumOf { it.amount }
    /** True while orders are being placed. */
    var placing by mutableStateOf(false); private set
    /** The request id of the checkout in flight for each shop, with the cart content it was made for. */
    private val refs = mutableMapOf<String, Pair<String, String>>()
    /** What changed in the cart since the items were added (a new price, less stock, something sold out), for the cart screen. */
    var cartNotes by mutableStateOf<List<String>>(emptyList()); private set
    fun clearCartNotes() { cartNotes = emptyList() }

    /**
     * Reads every cart item again, so the cart shows today's price and stock before the order is placed (the server prices it anyway).
     * Quiet on failure: the cart stays as it was.
     */
    fun refreshCart() = scope.launch {
        val notes = mutableListOf<String>()
        val next = stores.mapNotNull { st ->
            val fresh = runCatching { Backend.catalogItems(st.listing.id) }.getOrNull() ?: return@mapNotNull st
            val lines = st.lines.mapNotNull { l ->
                val f = fresh.firstOrNull { it.id == l.item.id }?.takeIf { it.inStock && it.stock != 0 }
                if (f == null) { notes += Str.get(R.string.g8_cart_note_gone, l.item.name); return@mapNotNull null }
                if (f.price != l.item.price) notes += Str.get(R.string.g8_cart_note_price, f.name, Money.format(f.price), Money.format(l.item.price))
                val qty = if (f.stock != null && l.qty > f.stock) { notes += Str.get(R.string.g8_cart_note_stock, f.stock.toString(), f.name); f.stock } else l.qty
                Line(l.item.copy(name = f.name, price = f.price, mrp = f.mrp, unit = f.unit, inStock = f.inStock, stock = f.stock), qty)
            }
            if (lines.isEmpty()) null else st.copy(lines = lines)
        }
        if (next != stores) putStores(next)
        cartNotes = notes
        // An emptied cart shows its empty screen, so say why here.
        if (next.isEmpty()) notes.firstOrNull()?.let(toast)
    }

    fun qty(itemId: String): Int = stores.firstNotNullOfOrNull { st -> st.lines.firstOrNull { it.item.id == itemId }?.qty } ?: 0

    /** Adds [delta] pieces of [item] from [listing] (negative removes). Stores mix freely: each keeps its own part of the cart. */
    fun add(listing: ListingRow, item: ItemRow, delta: Int) {
        val id = item.id ?: return
        val cur = stores.firstOrNull { it.listing.id == listing.id }
        val was = cur?.lines?.firstOrNull { it.item.id == id }?.qty ?: 0
        val next = (was + delta).coerceIn(0, item.stock?.coerceAtLeast(0) ?: 99)
        if (next == was) { if (delta > 0 && item.stock != null && was >= item.stock) toast(Str.get(R.string.g8_only_in_stock, item.stock.toString(), item.name)); return }
        val old = cur?.lines ?: emptyList()
        val lines = when {
            next == 0 -> old.filterNot { it.item.id == id }
            old.any { it.item.id == id } -> old.map { if (it.item.id == id) it.copy(qty = next) else it }
            else -> old + Line(item, next)
        }
        putStores(when {
            lines.isEmpty() -> stores.filterNot { it.listing.id == listing.id }
            cur == null -> stores + StoreCart(listing, lines)
            else -> stores.map { if (it.listing.id == listing.id) it.copy(lines = lines) else it }
        })
    }
    fun remove(itemId: String) { putStores(stores.mapNotNull { st -> val ls = st.lines.filterNot { it.item.id == itemId }; if (ls.isEmpty()) null else st.copy(lines = ls) }) }
    fun clearStore(listingId: String) { putStores(stores.filterNot { it.listing.id == listingId }) }
    fun clear() { putStores(emptyList()) }

    /**
     * One-tap repeat order from any past order: re-reads the live listing and live catalogue,
     * skips deleted or out-of-stock items honestly, caps qty to live stock, and opens the cart.
     */
    fun reorder(order: CloudOrderRow, onDone: (Int) -> Unit) = go {
        val listing = runCatching { Backend.listingsByIds(listOf(order.listingId)).firstOrNull() }.getOrNull()
        if (listing == null || listing.status != "LIVE") {
            toast("This shop isn't accepting orders right now."); return@go
        }
        if (!listing.online) {
            toast("This shop is closed right now."); return@go
        }
        val liveItems = runCatching { Backend.items(order.listingId) }.getOrNull()
        if (liveItems == null) {
            toast("Couldn't check live stock. Try again."); return@go
        }
        val byId = liveItems.mapNotNull { it.id?.let { id -> id to it } }.toMap()
        var added = 0
        var skipped = 0
        for (line in order.lines) {
            val item = byId[line.itemId]
            val avail = item?.stock
            if (item == null || !item.inStock || (avail != null && avail <= 0)) {
                skipped++; continue
            }
            val qty = line.qty.coerceIn(1, avail ?: 99)
            add(listing, item, qty)
            added++
        }
        if (added == 0) {
            toast("None of those items are in stock right now.")
        } else {
            val note = if (skipped > 0) " ($skipped unavailable)" else ""
            toast("Added $added ${if (added == 1) "item" else "items"} to cart$note.")
            onDone(added)
        }
    }
    /** Kept so older call sites compile; the cart no longer asks to switch stores. */
    fun confirmSwitch() {}
    fun dismissSwitch() {}

    /** True when the shop has its own delivery riders (listing_members with role STORE_RIDER is readable by everyone). */
    suspend fun hasStoreRiders(listingId: String): Boolean = Backend.members(listingId).any { it.role == "STORE_RIDER" }

    /**
     * Places one order per store in the cart, each with its own delivery mode and payment, one after another. The drop is the phone's
     * real location (null until a fix arrives; only pick-up can be placed without it). A store whose order fails stays in the cart with
     * its reason in a toast; the ones that went through are removed. [onDone] gets the ids of the orders placed, in order.
     */
    /** The server's delivery fee settings (delivery_base_fee, delivery_fee_per_km), for the estimate in the cart; null until read. */
    var feeRule by mutableStateOf<Pair<Double, Double>?>(null); private set
    fun loadFeeRule() { if (feeRule == null) go { val base = Backend.settingValue("delivery_base_fee"); val perKm = Backend.settingValue("delivery_fee_per_km"); if (base != null && perKm != null) feeRule = base to perKm } }
    /** What place_order will charge for a local delivery over [straightKm]: the road is taken as 1.3x the straight line, to 0.1 km. */
    fun deliveryFee(straightKm: Double): Int? = feeRule?.let { (base, perKm) -> (base + perKm * (Math.round(straightKm * 1.3 * 10) / 10.0)).toInt() }

    /** How far from the shop a rider can be and still be rung for its delivery: the server's delivery_radius_m (3000 m when unset). */
    var deliveryRadiusM by mutableIntStateOf(DELIVERY_RADIUS_DEFAULT_M); private set
    private var deliveryRadiusRead = false
    suspend fun loadDeliveryRadius() { if (!deliveryRadiusRead) runCatching { Backend.settingValue("delivery_radius_m") }.getOrNull()?.takeIf { it > 0 }?.let { deliveryRadiusM = it.toInt() }; deliveryRadiusRead = true }

    /** The delivery radius in words for the screens ("3 km"). */
    val deliveryRadiusLabel: String get() = if (deliveryRadiusM % 1000 == 0) Str.get(R.string.g3_dt_km, (deliveryRadiusM / 1000).toString()) else formatDistance(deliveryRadiusM.toDouble())

    /**
     * The delivery agents online right now who could be rung for an order from a shop at [shop]: anyone on a bike (bikes are the
     * pick-up and drop vehicles; autos and cabs never get deliveries) inside the delivery radius, the shop's own store riders included
     * when they are online on a bike. Profile ids, so the cart can also tell whether one of the shop's own riders is among them. Null
     * when it can't be read, so the screens say nothing rather than guess. This is "online now", not "registered here".
     */
    suspend fun agentsOnlineNear(shop: LatLng): Set<String>? {
        loadDeliveryRadius()
        return runCatching { Backend.onlineDriversNear(shop, deliveryRadiusM).filter { it.kind == VehicleKind.BIKE.name }.map { it.profileId }.toSet() }.getOrNull()
    }

    /** The shop's store riders (profile ids); listing_members is readable by everyone. Null when it can't be read. */
    suspend fun storeRiderIds(listingId: String): Set<String>? =
        runCatching { Backend.members(listingId).filter { it.role == "STORE_RIDER" }.map { it.profileId }.toSet() }.getOrNull()

    /** Why the last checkout left something unplaced, shop by shop; stays on the cart screen (with Retry) until the next try. */
    var checkoutErrors by mutableStateOf<List<String>>(emptyList()); private set
    fun clearCheckoutErrors() { checkoutErrors = emptyList() }

    fun checkoutAll(choices: Map<String, Choice>, drop: LatLng?, onDone: (List<String>) -> Unit) = go {
        if (placing) return@go
        checkoutErrors = emptyList(); val errors = mutableListOf<String>()
        // Next time this shop's order starts on the same delivery and payment.
        choices.forEach { (id, c) -> Prefs.rememberCheckout(id, c.mode, c.payment) }
        val todo = stores.toList()
        if (todo.isEmpty()) { toast(Str.get(R.string.g8_cart_empty)); return@go }
        placing = true
        val placed = mutableListOf<String>(); var failed = 0; var shipped = 0
        try {
            for (st in todo) {
                val c = choices[st.listing.id] ?: continue
                val ls = st.lines.mapNotNull { l -> l.item.id?.let { it to l.qty } }.filter { it.second > 0 }
                if (ls.isEmpty()) continue
                // One request id per shop and per cart content: a retry after a lost answer sends the same id and gets the same order.
                val sign = c.mode + "|" + c.payment + "|" + ls.joinToString(",") { "${it.first}:${it.second}" }
                val ref = refs[st.listing.id]?.takeIf { it.second == sign }?.first ?: java.util.UUID.randomUUID().toString().also { refs[st.listing.id] = it to sign }
                try {
                    val id = if (c.mode == "SHIP") {
                        val a = c.address
                        if (a == null) { failed++; errors += Str.get(R.string.g8_checkout_need_address, st.listing.title); continue }
                        Backend.placeShipOrder(ref, st.listing.id, ls, a.json(), c.payment).also { shipped++ }
                    } else {
                        val at = drop ?: if (c.mode == "PICKUP") social.here else null
                        if (at == null) { failed++; errors += Str.get(R.string.g8_checkout_need_location, st.listing.title); continue }
                        Backend.placeOrder(ref, st.listing.id, ls, at, c.dropLabel.trim(), c.payment, c.mode)
                    }
                    placed += id; com.bucks.app.data.Analytics.log(com.bucks.app.data.Analytics.ORDER_PLACED, "mode" to c.mode, "payment" to c.payment, "lines" to ls.size); clearStore(st.listing.id); refs.remove(st.listing.id)
                } catch (e: CancellationException) { throw e } catch (e: Exception) {
                    // The server said no: the next try is a new request. No answer at all: keep the id, the order may have gone through.
                    if (isServerRefusal(e)) refs.remove(st.listing.id)
                    failed++; errors += Str.get(R.string.g8_checkout_error, st.listing.title, friendlyError(e))
                }
            }
        } finally { placing = false; checkoutErrors = errors }
        if (placed.isNotEmpty()) {
            toast(when {
                placed.size == 1 && shipped == 1 -> Str.get(R.string.g8_order_placed_ship)
                placed.size == 1 -> Str.get(R.string.g8_order_placed_local)
                else -> Str.plural(R.plurals.g8_orders_placed, placed.size)
            })
            refreshMyOrders(); onDone(placed)
        } else if (failed == 0) toast(Str.get(R.string.g8_nothing_to_place))
    }

    // ---------- address book (delivery addresses for shipped orders) ----------
    var addresses by mutableStateOf<List<AddressRow>>(emptyList()); private set
    var addressesLoaded by mutableStateOf(false); private set
    fun loadAddresses() = go { addresses = Backend.addresses(); addressesLoaded = true }
    /** Saves a new address or edits one (id set); [onSaved] gets the saved row so checkout can pick it. */
    fun saveAddress(a: AddressRow, onSaved: (AddressRow) -> Unit = {}) = go {
        val me = social.me?.id ?: return@go
        val saved = Backend.saveAddress(me, a); addresses = Backend.addresses(); addressesLoaded = true; toast(Str.get(R.string.g8_address_saved)); onSaved(saved)
    }
    fun deleteAddress(id: String) = go { Backend.deleteAddress(id); addresses = addresses.filterNot { it.id == id }; toast(Str.get(R.string.g8_address_deleted)) }

    // ---------- shipping (shop side and buyer side) ----------
    /** The shop hands an accepted shipped order to a carrier; the customer is told and sees the tracking. */
    fun shipOrder(id: String, carrier: String, tracking: String, url: String, then: () -> Unit = {}) = act(id) {
        Backend.shipOrder(id, carrier, tracking, url); toast(Str.get(R.string.g8_marked_shipped)); refreshVendorOrder(id); then()
    }
    /** The buyer received it, or the shop delivered it itself: closes the shipped order. */
    fun markDelivered(id: String) = act(id) { Backend.markDelivered(id); toast(Str.get(R.string.g8_marked_delivered)); order(id); refreshMyOrders(); runCatching { refreshVendorOrder(id) } }

    // ---------- my orders (buyer) ----------
    var myOrders by mutableStateOf<List<OrderRow>>(emptyList()); private set
    /** False until the first load finishes, so the empty state is not shown while loading. */
    var myOrdersLoaded by mutableStateOf(false); private set
    /** The last read of my orders failed: screens say "couldn't load" with Try again, not "no orders yet" (the rows I had stay). */
    var myOrdersFailed by mutableStateOf(false); private set
    /** Listing id -> title, for order lists. */
    val listingTitles: SnapshotStateMap<String, String> = mutableStateMapOf()
    /** Order id -> the latest full row seen, shared by the order page and the lists. */
    val orders: SnapshotStateMap<String, CloudOrderRow> = mutableStateMapOf()

    /** [quiet] is for background polling: a failed refresh keeps what's on screen instead of toasting every few seconds. */
    fun refreshMyOrders(quiet: Boolean = false) = scope.launch { try { val me = social.me ?: return@launch; val rows = Backend.myOrders(me.id); if (social.me?.id != me.id) return@launch
        myOrders = rows; myOrdersLoaded = true; myOrdersFailed = false; titlesFor(rows.map { it.listingId }) }
        catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { if (social.me != null) myOrdersFailed = true; if (!quiet) toast(friendlyError(e)) } }
    suspend fun titlesFor(ids: Collection<String>) { val missing = ids.distinct().filter { it !in listingTitles }; if (missing.isNotEmpty()) Backend.listingsByIds(missing).forEach { listingTitles[it.id] = it.title } }
    fun titleOf(listingId: String) = listingTitles[listingId] ?: Str.get(R.string.g8_shop)

    /** Loads one order with its lines, caches it in [orders] and returns it (null when it is not mine or does not exist). */
    suspend fun order(id: String): CloudOrderRow? {
        val o = Backend.orderDetail(id) ?: return null
        orders[id] = o; titlesFor(listOf(o.listingId)); social.namesFor(listOf(o.buyerId)); return o
    }
    fun loadOrder(id: String) = go { order(id) }
    suspend fun taskForOrder(orderId: String): TaskRow? = Backend.taskForOrder(orderId)
    suspend fun contactFor(orderId: String): OrderContactRow? = Backend.contactForOrder(orderId)
    /** [reason] is a CancelReasons.buyer code. [done] gets true once the server cancelled it, false when it refused (the reason sheet stays open). */
    fun cancelOrder(id: String, reason: String? = null, done: (Boolean) -> Unit = {}) = act(id, done) { Backend.cancelOrder(id, reason); toast(Str.get(R.string.g8_order_cancelled_free)); runCatching { order(id) }; refreshMyOrders(quiet = true) }

    // ---------- vendor inbox ----------
    var vendorOrders by mutableStateOf<List<CloudOrderRow>>(emptyList()); private set
    var vendorLoaded by mutableStateOf(false); private set
    /** Goes up each time a new PLACED order arrives live while the inbox is open; the screen plays a sound on change. */
    var newOrderTick by mutableIntStateOf(0); private set
    private var liveChannel: RealtimeChannel? = null
    private var liveJob: Job? = null
    private var liveListing: String? = null

    /** Loads a shop's orders (newest first) and follows them live until [stopOrders]. */
    fun ordersFor(listingId: String) {
        if (liveListing != listingId) { stopOrders(); vendorOrders = emptyList(); vendorLoaded = false }
        go { val rows = Backend.vendorOrders(listingId); vendorOrders = rows; vendorLoaded = true; social.namesFor(rows.map { it.buyerId }); rows.forEach { orders[it.id] = it }
            // Each local delivery in progress: who has it, or that nobody does yet (the shop can ring again or send its rider).
            rows.filter { it.status in setOf("FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP") && it.deliveryMode !in setOf("PICKUP", "SHIP") }.forEach { runCatching { refreshDelivery(it.id) } }
            runCatching { riders[listingId] = DeliveryBackend.storeRiders(listingId) } }
        if (liveListing == listingId && liveJob?.isActive == true) return
        stopOrders()   // a channel whose collector died is closed before a new one opens
        liveListing = listingId
        val (channel, flow) = Backend.liveOrders(listingId)
        liveChannel = channel
        liveJob = scope.launch { runCatching { flow.collect { merge(it) } } }
    }
    private suspend fun merge(o: CloudOrderRow) {
        val known = vendorOrders.any { it.id == o.id }
        vendorOrders = (listOf(o) + vendorOrders.filterNot { it.id == o.id }).sortedByDescending { it.createdAt }
        orders[o.id] = o
        social.namesFor(listOf(o.buyerId))
        if (!known && o.status == "PLACED") newOrderTick++
    }
    /** Sign-out and account deletion: nothing of this person's cart, orders or shop inbox stays for the next account on the phone. */
    fun signedOut() {
        stopOrders(); clear(); placing = false; refs.clear(); cartNotes = emptyList()
        myOrders = emptyList(); myOrdersLoaded = false; myOrdersFailed = false; listingTitles.clear(); orders.clear(); addresses = emptyList(); addressesLoaded = false
        vendorOrders = emptyList(); vendorLoaded = false
    }
    fun stopOrders() {
        liveJob?.cancel(); liveJob = null
        liveChannel?.let { ch -> Backend.releaseChannel(ch) }; liveChannel = null
        liveListing = null
    }
    /** Owner or admin accepts (which creates the delivery task) or rejects a PLACED order. */
    /**
     * Owner or admin accepts or rejects a PLACED order. Accepting creates the delivery: [rider] null lets Bucks pick (the shop's riders for
     * a cash order, nearby Bucks bikes otherwise); a store rider's id rings them alone first, then the usual riders.
     */
    fun respondOrder(id: String, accept: Boolean, reason: String? = null, rider: StoreRider? = null, done: (Boolean) -> Unit = {}) = act(id, done) {
        DeliveryBackend.respond(id, accept, reason, rider?.profileId)
        toast(when { !accept -> Str.get(R.string.g8_order_rejected); rider != null -> Str.get(R.string.g8_order_accepted_rider, rider.name.substringBefore(' ')); else -> Str.get(R.string.g8_order_accepted_any) })
        runCatching { refreshVendorOrder(id) }; runCatching { refreshDelivery(id) }
    }
    /** Where each accepted order's delivery stands, for the shop (order id -> delivery). */
    val deliveries = androidx.compose.runtime.mutableStateMapOf<String, OrderDelivery>()
    /** A shop's store riders (listing id -> riders, online first). */
    val riders = androidx.compose.runtime.mutableStateMapOf<String, List<StoreRider>>()
    suspend fun refreshDelivery(orderId: String) { DeliveryBackend.orderDelivery(orderId)?.let { deliveries[orderId] = it } ?: deliveries.remove(orderId) }
    fun loadRiders(listingId: String) = go { riders[listingId] = DeliveryBackend.storeRiders(listingId) }
    /** Ring again, or send one of the shop's riders, while nobody has taken the delivery. */
    fun reassignDelivery(orderId: String, rider: StoreRider?, done: (Boolean) -> Unit = {}) = act(orderId, done) {
        DeliveryBackend.reassign(orderId, rider?.profileId)
        toast(if (rider != null) Str.get(R.string.g8_rider_being_rung, rider.name.substringBefore(' ')) else Str.get(R.string.g8_ringing_again))
        refreshDelivery(orderId)
    }
    /** READY for any accepted order; DELIVERED only for pick-up orders once collected; CANCELLED when no rider has it (or the buyer never came). */
    fun updateOrderStatus(id: String, status: String, reason: String? = null, done: (Boolean) -> Unit = {}) = act(id, done) {
        Backend.updateOrderStatus(id, status, reason)
        toast(when (status) { "READY" -> Str.get(R.string.g8_marked_ready); "CANCELLED" -> Str.get(R.string.g8_order_cancelled_told); else -> Str.get(R.string.g8_marked_collected) })
        runCatching { refreshVendorOrder(id) }
    }
    private suspend fun refreshVendorOrder(id: String) {
        val o = Backend.orderDetail(id) ?: return
        orders[id] = o; vendorOrders = vendorOrders.map { if (it.id == id) o else it }
    }

    private fun go(block: suspend () -> Unit) = scope.launch { try { block() } catch (e: CancellationException) { throw e } catch (e: Exception) { toast(friendlyError(e)) } }

    /** Orders with an action in flight (accept, reject, packed, collected, cancel): their buttons are off, so a second tap can't fire it twice. */
    var actingOn by mutableStateOf<Set<String>>(emptySet()); private set
    fun isActing(orderId: String) = orderId in actingOn
    /**
     * One action per order at a time. Whatever went wrong (a lost answer, "cannot go from X to Y"), the order is read again so the screen shows its real status.
     * [done] gets true once the server did it, false when it refused (a reason sheet stays open then).
     */
    private fun act(id: String, done: (Boolean) -> Unit = {}, block: suspend () -> Unit) = scope.launch {
        if (id in actingOn) return@launch
        actingOn = actingOn + id
        try { block(); done(true) }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) { toast(friendlyError(e)); runCatching { refreshVendorOrder(id); order(id) }; done(false) }
        finally { actingOn = actingOn - id }
    }
}

/** The cart as saved on the phone between app runs. */
@kotlinx.serialization.Serializable private data class SavedLine(val item: ItemRow, val qty: Int)
@kotlinx.serialization.Serializable private data class SavedStore(val listing: ListingRow, val lines: List<SavedLine>)
private val cartJson = kotlinx.serialization.json.Json { ignoreUnknownKeys = true }

private fun restoreCart(): List<Commerce.StoreCart> = runCatching {
    Prefs.cartJson?.let { s -> cartJson.decodeFromString<List<SavedStore>>(s).map { st -> Commerce.StoreCart(st.listing, st.lines.map { Commerce.Line(it.item, it.qty) }) } }
}.getOrNull().orEmpty()

private fun saveCart(v: List<Commerce.StoreCart>) {
    Prefs.cartJson = if (v.isEmpty()) null else runCatching { cartJson.encodeToString(kotlinx.serialization.builtins.ListSerializer(SavedStore.serializer()), v.map { st -> SavedStore(st.listing, st.lines.map { SavedLine(it.item, it.qty) }) }) }.getOrNull()
}

/** delivery_radius_m when the server setting can't be read (the schema default in can_claim). */
const val DELIVERY_RADIUS_DEFAULT_M = 3000
