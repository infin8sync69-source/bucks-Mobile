package com.bucks.app.ui.screens.commerce

import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.bucks.app.R
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.bucks.app.data.AddressRow
import com.bucks.app.data.Backend
import com.bucks.app.data.Geo
import com.bucks.app.data.LatLng
import com.bucks.app.data.Prefs
import com.bucks.app.data.ResilienceBackend
import com.bucks.app.data.ShopDeliveryReadiness
import com.bucks.app.data.Trust
import com.bucks.app.data.listingPoint
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.Commerce
import com.bucks.app.ui.components.*
import com.bucks.app.ui.theme.accent

/**
 * The cart, one card per store. Each store becomes its own order with its own delivery (its own rider, fee and payment), so the
 * delivery mode and payment are chosen per store; the "Deliver to" label is shared. One tap places every order, one after another.
 * The delivery fee is worked out by the server from each shop to the drop point and shown on each order page.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CloudCartScreen(vm: BucksViewModel, onBack: () -> Unit, onPlaced: (List<String>) -> Unit, onPlacedOne: (String) -> Unit = { onPlaced(listOf(it)) }) {
    val commerce = vm.commerce; val social = vm.social; val s by vm.state.collectAsState()
    val stores = commerce.stores
    val modes = remember { mutableStateMapOf<String, String>() }; val payments = remember { mutableStateMapOf<String, String>() }
    val hasRiders = remember { mutableStateMapOf<String, Boolean>() }
    // Per shop: its store riders, and the delivery agents (bikes) online near it now. Missing = not known, and then nothing is said.
    val riderIds = remember { mutableStateMapOf<String, Set<String>>() }; val agents = remember { mutableStateMapOf<String, Set<String>>() }
    val readiness = remember { mutableStateMapOf<String, ShopDeliveryReadiness>() }
    val reportedGapIds = remember { mutableStateListOf<String>() }
    val ctx = androidx.compose.ui.platform.LocalContext.current; val scope = rememberCoroutineScope()
    var dropLabel by rememberSaveable { mutableStateOf(social.me?.area ?: "") }
    var confirmClear by remember { mutableStateOf(false) }
    var removedUndo by remember { mutableStateOf<Triple<com.bucks.app.data.ListingRow, com.bucks.app.data.ItemRow, Int>?>(null) }
    LaunchedEffect(removedUndo) {
        if (removedUndo != null) {
            kotlinx.coroutines.delay(5_000L)
            removedUndo = null
        }
    }
    val ids = stores.map { it.listing.id }
    val points = remember { mutableStateMapOf<String, LatLng>() }
    LaunchedEffect(ids) {
        ids.filter { it !in hasRiders }.forEach { id -> val r = commerce.storeRiderIds(id); r?.let { riderIds[id] = it }; hasRiders[id] = r?.isNotEmpty() ?: false }
        ids.filter { it !in points }.forEach { id -> runCatching { Backend.listingPoint(id) }.getOrNull()?.let { points[id] = it } }
        ids.filter { it !in agents }.forEach { id -> points[id]?.let { at -> commerce.agentsOnlineNear(at)?.let { agents[id] = it } } }
        ids.filter { it !in readiness }.forEach { id ->
            ResilienceBackend.shopDeliveryReadiness(id)?.let { sr ->
                readiness[id] = sr
                if (sr.marketplaceState != "AVAILABLE" && id !in reportedGapIds) {
                    points[id]?.let { at ->
                        reportedGapIds += id
                        ResilienceBackend.reportSupplyGap("DELIVERY", at.lat, at.lng)
                    }
                }
            }
        }
        commerce.loadAddresses(); commerce.loadFeeRule()
    }
    // Today's prices and stock, once each time the cart opens.
    LaunchedEffect(Unit) { commerce.refreshCart() }
    DisposableEffect(Unit) { onDispose { commerce.clearCartNotes() } }
    // Require a saved full delivery address (preferred/selected address, using its GPS pin when set, else phone GPS).
    var dropAddrId by rememberSaveable { mutableStateOf<String?>(null) }
    val savedAddresses = commerce.addresses
    val dropAddr = savedAddresses.firstOrNull { it.id == dropAddrId }
        ?: savedAddresses.firstOrNull { it.isDefault }
        ?: savedAddresses.firstOrNull()
    val here = dropAddr?.pin ?: s.me
    fun fullDropText(a: AddressRow): String = listOfNotNull(
        a.name.takeIf { it.isNotBlank() }?.let { n -> if (a.phone.isNotBlank()) "$n (${a.phone})" else n },
        a.oneLine.takeIf { it.isNotBlank() }
    ).joinToString(" · ").take(120)
    LaunchedEffect(dropAddr?.id, dropAddr?.oneLine) {
        val a = dropAddr ?: return@LaunchedEffect
        dropLabel = fullDropText(a)
    }
    // A shop is "near" when it is inside its own delivery radius (5 km when it hasn't set one); farther away only shipping works.
    // Until the position or the shop's location is known, treat it as near so the usual options show.
    fun near(st: Commerce.StoreCart): Boolean { val at = points[st.listing.id]; if (here == null || at == null) return true
        val radiusKm = (st.listing.details["delivery_radius_km"] as? kotlinx.serialization.json.JsonPrimitive)?.content?.toDoubleOrNull() ?: 5.0
        return Geo.distanceKm(here, at) <= maxOf(radiusKm, 1.0) }
    fun ships(st: Commerce.StoreCart) = st.listing.details.flag("ships_india")
    fun num(st: Commerce.StoreCart, key: String) = (st.listing.details[key] as? kotlinx.serialization.json.JsonPrimitive)?.content?.toDoubleOrNull()?.toInt() ?: 0
    /** What the shop charges to ship this part of the cart: its flat fee, free once the items reach its free-shipping line. */
    fun shipFee(st: Commerce.StoreCart): Int { val above = num(st, "free_ship_above"); return if (above > 0 && st.amount >= above) 0 else num(st, "ship_fee") }
    fun modeUnavailableReason(st: Commerce.StoreCart, mode: String): String? {
        if (!near(st)) return null
        val r = readiness[st.listing.id] ?: return null
        val km = maxOf(1, r.deliveryRadiusM / 1000)
        return when (mode) {
            "MARKETPLACE" -> when (r.marketplaceState) {
                "NO_LOCAL_SUPPLY" -> "No delivery riders registered within $km km yet"
                "OFFLINE_NOW" -> "Delivery riders here are offline right now"
                "AUTO_ONLY" -> null
                else -> null
            }
            "STORE_RIDER" -> when (r.storeRiderState) {
                "NO_LOCAL_SUPPLY" -> "No store riders assigned yet"
                "OFFLINE_NOW" -> "Store riders are offline right now"
                else -> null
            }
            else -> null
        }
    }
    fun modeOf(st: Commerce.StoreCart): String {
        val r = readiness[st.listing.id]
        val mpAllowed = r == null || r.marketplaceState == "AVAILABLE" || r.marketplaceState == "AUTO_ONLY"
        // What I chose last time at this shop comes first (fewer taps); otherwise ship when it's far, else a Bucks rider (Bike first).
        val m = modes[st.listing.id] ?: Prefs.checkoutMode(st.listing.id) ?: if (!near(st) && ships(st)) "SHIP" else "MARKETPLACE"
        val candidate = when {
            m == "SHIP" && !ships(st) -> "MARKETPLACE"
            m == "STORE_RIDER" && hasRiders[st.listing.id] != true && (r?.storeRidersTotal ?: 0) == 0 -> "MARKETPLACE"
            m != "SHIP" && !near(st) && ships(st) -> "SHIP"
            else -> m
        }
        if (candidate == "MARKETPLACE" && near(st) && r != null && !mpAllowed) {
            return when {
                r.storeRiderState == "AVAILABLE" -> "STORE_RIDER"
                ships(st) -> "SHIP"
                else -> "PICKUP"
            }
        }
        if (candidate == "STORE_RIDER" && near(st) && r != null && r.storeRiderState != "AVAILABLE") {
            return when {
                mpAllowed -> "MARKETPLACE"
                ships(st) -> "SHIP"
                else -> "PICKUP"
            }
        }
        return candidate
    }
    fun paymentOf(st: Commerce.StoreCart): String = (payments[st.listing.id] ?: Prefs.checkoutPayment(st.listing.id) ?: "UPI").let { if (it == "COD" && !(modeOf(st) in setOf("STORE_RIDER", "SHIP") && st.listing.details.flag("cod"))) "UPI" else it }
    var addressId by rememberSaveable { mutableStateOf<String?>(null) }; var addressSheet by remember { mutableStateOf(false) }
    val addressList = commerce.addresses
    val address: AddressRow? = addressList.firstOrNull { it.id == addressId } ?: addressList.firstOrNull { it.isDefault } ?: addressList.firstOrNull()
    // A store that is too far and does not ship cannot be ordered from at all.
    fun blocked(st: Commerce.StoreCart) = !near(st) && !ships(st)
    val needsDrop = stores.any { modeOf(it) in setOf("MARKETPLACE", "STORE_RIDER") }
    val needsAddress = stores.any { modeOf(it) == "SHIP" }
    /** The local delivery fee the customer pays for [st] (the server works out the same from the drop point); 0 when the shop pays it. */
    fun localFee(st: Commerce.StoreCart): Int? {
        if (modeOf(st) !in setOf("MARKETPLACE", "STORE_RIDER") || st.listing.details.flag("free_delivery")) return 0
        val at = points[st.listing.id] ?: return null; val drop = here ?: return null
        return commerce.deliveryFee(Geo.distanceKm(drop, at))
    }
    val fees = stores.map { localFee(it) }
    val grand = commerce.subtotal + stores.filter { modeOf(it) == "SHIP" }.sumOf { shipFee(it) } + fees.sumOf { it ?: 0 }
    val feeUnknown = fees.any { it == null }

    ContentColumn(Modifier.fillMaxHeight().imePadding()) {
        BucksTopBar(stringResource(R.string.g7_cart_title), onBack = onBack, actions = { if (stores.isNotEmpty()) IconButton({ confirmClear = true }) { Icon(Icons.Rounded.DeleteOutline, stringResource(R.string.g7_cd_cart_empty)) } })
        if (stores.isEmpty()) {
            Column(Modifier.fillMaxWidth().padding(Gutter).padding(top = 60.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Avatar(icon = Icons.Rounded.ShoppingBag, size = 72)
                Text(stringResource(R.string.g7_cart_empty), style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(top = 16.dp))
                Muted(stringResource(R.string.g7_cart_empty_sub), Modifier.padding(top = 6.dp), TextAlign.Center)
                SmallButton(stringResource(R.string.g7_cart_find_shops), Modifier.padding(top = 18.dp), onClick = onBack)
            }
            return@ContentColumn
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(Gutter)) {
            commerce.cartNotes.forEach { Notice(it, Modifier.padding(bottom = 8.dp)) }
            if (stores.size > 1) Notice(pluralStringResource(R.plurals.g7_cart_multi_notice, stores.size, stores.size), Modifier.padding(bottom = 12.dp))
            stores.forEachIndexed { index, st ->
                val shop = st.listing; val mode = modeOf(st); val payment = paymentOf(st)
                val codAllowed = mode in setOf("STORE_RIDER", "SHIP") && shop.details.flag("cod"); val freeDelivery = shop.details.flag("free_delivery")
                Column(Modifier.padding(bottom = 20.dp)) {
                    Text(if (stores.size > 1) stringResource(R.string.g7_cart_order_n_of, index + 1, stores.size) else stringResource(R.string.g7_cart_your_order), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.semantics { heading() })
                    ListRow(shop.title, listOfNotNull(shop.category.ifBlank { null }, shop.area.ifBlank { null }).joinToString(" · "), leading = { Avatar(icon = Icons.Rounded.Storefront, tinted = false) }, trailing = { TrustBadge(Trust(shop.trustUp, shop.trustDown), compact = true) })
                    BucksCard(Modifier.padding(top = 6.dp)) {
                        st.lines.forEach { l ->
                            Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(l.item.name, style = MaterialTheme.typography.bodyLarge)
                                    Muted(listOfNotNull(rupees(l.item.price), l.item.unit.ifBlank { null }).joinToString(" · "))
                                }
                                AddStepper(l.qty) { d -> commerce.add(shop, l.item, d) }
                                IconButton({ l.item.id?.let { removedUndo = Triple(shop, l.item, l.qty); commerce.remove(it) } }, Modifier.size(48.dp)) { Icon(Icons.Rounded.Close, stringResource(R.string.g7_cd_cart_remove, l.item.name), Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
                                Text(rupees(l.amount), style = MaterialTheme.typography.titleSmall, modifier = Modifier.widthIn(min = 56.dp), textAlign = TextAlign.End)
                            }
                        }
                        Divider()
                        Row(Modifier.padding(top = 8.dp)) { Text(stringResource(R.string.g7_cart_items_from, shop.title), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f)); Text(rupees(st.amount), style = MaterialTheme.typography.titleLarge) }
                    }
                    if (blocked(st)) Notice(stringResource(R.string.g7_cart_too_far, shop.title), Modifier.padding(top = 10.dp))
                    val modeTitle = when (mode) {
                        "SHIP" -> stringResource(R.string.g7_cart_mode_ship)
                        "STORE_RIDER" -> stringResource(R.string.g7_cart_mode_store_rider)
                        "PICKUP" -> stringResource(R.string.g7_cart_mode_pickup)
                        else -> stringResource(R.string.g7_cart_mode_marketplace)
                    }
                    val r = readiness[shop.id]
                    val autoOnly = near(st) && r?.marketplaceState == "AUTO_ONLY"
                    val noBike = r != null && r.bikesOnline == 0
                    val isLargeOrder = st.count >= 8 || st.amount >= 1500
                    val suggestAuto = near(st) && mode == "MARKETPLACE" && !autoOnly && (r?.autoSuggested == true || (noBike && (r?.autosOnline ?: 0) > 0) || isLargeOrder)
                    val modeSub = when {
                        mode == "SHIP" -> if (shipFee(st) == 0) stringResource(R.string.g7_cart_ship_free) else stringResource(R.string.g7_cart_ship_fee, rupees(shipFee(st)))
                        mode == "PICKUP" -> shop.area.ifBlank { "No delivery fee" }
                        mode == "MARKETPLACE" && autoOnly -> "Bike first · Auto approval available on order screen"
                        freeDelivery -> "Free delivery"
                        else -> localFee(st)?.let { "${rupees(it)} delivery" } ?: "Fee calculated at checkout"
                    }
                    val modeIcon = when (mode) { "SHIP" -> Icons.Rounded.LocalShipping; "PICKUP" -> Icons.Rounded.DirectionsWalk; "STORE_RIDER" -> Icons.Rounded.Storefront; else -> Icons.Rounded.TwoWheeler }
                    var showModeSheet by remember { mutableStateOf(false) }
                    var showPaySheet by remember { mutableStateOf(false) }
                    Surface(
                        Modifier.fillMaxWidth().padding(top = 12.dp),
                        shape = androidx.compose.foundation.shape.RoundedCornerShape(16.dp),
                        color = MaterialTheme.colorScheme.surface,
                        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
                    ) {
                        Column {
                            ListItem(
                                headlineContent = { Text(modeTitle, style = MaterialTheme.typography.titleSmall) },
                                supportingContent = { Text(modeSub, style = MaterialTheme.typography.bodySmall) },
                                leadingContent = { Icon(modeIcon, null, tint = MaterialTheme.colorScheme.primary) },
                                trailingContent = { Text("Change", color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelLarge) },
                                modifier = Modifier.clickable { showModeSheet = true }
                            )
                            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                            ListItem(
                                headlineContent = { Text(if (payment == "COD") "Cash on delivery" else "Pay online (UPI)", style = MaterialTheme.typography.titleSmall) },
                                supportingContent = { Text(if (payment == "COD") "Pay cash on arrival" else "GPay, PhonePe, Paytm · 0% fee", style = MaterialTheme.typography.bodySmall) },
                                leadingContent = { Icon(if (payment == "COD") Icons.Rounded.Payments else Icons.Rounded.QrCode2, null, tint = MaterialTheme.colorScheme.primary) },
                                trailingContent = { if (codAllowed) Text("Change", color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelLarge) else null },
                                modifier = Modifier.then(if (codAllowed) Modifier.clickable { showPaySheet = true } else Modifier)
                            )
                        }
                    }
                    if (showModeSheet) CartOptionSheet("How do you want it?", { showModeSheet = false }) {
                        if (ships(st)) CartChoiceRow(Icons.Rounded.LocalShipping, stringResource(R.string.g7_cart_mode_ship), if (shipFee(st) == 0) stringResource(R.string.g7_cart_ship_free) else stringResource(R.string.g7_cart_ship_fee, rupees(shipFee(st))), mode == "SHIP") { modes[shop.id] = "SHIP"; showModeSheet = false }
                        if (near(st)) {
                            val mpReason = modeUnavailableReason(st, "MARKETPLACE")
                            val mpAutoSub = if (autoOnly) {
                                val nAutos = r?.autosOnline ?: 0
                                "No bikes online · $nAutos auto${if (nAutos == 1) "" else "s"} nearby. Bike first; Auto requires your approval at the upfront price."
                            } else null
                            CartChoiceRow(Icons.Rounded.TwoWheeler, stringResource(R.string.g7_cart_mode_marketplace), mpReason ?: mpAutoSub ?: if (freeDelivery) "Free delivery" else localFee(st)?.let { "${rupees(it)} · paid to rider at door" } ?: "Fee calculated from drop pin", mode == "MARKETPLACE", enabled = mpReason == null) { modes[shop.id] = "MARKETPLACE"; showModeSheet = false }
                            if (hasRiders[shop.id] == true || (readiness[shop.id]?.storeRidersTotal ?: 0) > 0) {
                                val srReason = modeUnavailableReason(st, "STORE_RIDER")
                                CartChoiceRow(Icons.Rounded.Storefront, stringResource(R.string.g7_cart_mode_store_rider), srReason ?: if (freeDelivery) "Free delivery" else localFee(st)?.let { "${rupees(it)} · with order" } ?: "Shop's own rider", mode == "STORE_RIDER", enabled = srReason == null) { modes[shop.id] = "STORE_RIDER"; showModeSheet = false }
                            }
                            CartChoiceRow(Icons.Rounded.DirectionsWalk, stringResource(R.string.g7_cart_mode_pickup), "No delivery fee · collect when ready", mode == "PICKUP") { modes[shop.id] = "PICKUP"; showModeSheet = false }
                        }
                    }
                    if (showPaySheet && codAllowed) CartOptionSheet("Pay ${shop.title} with", { showPaySheet = false }) {
                        CartChoiceRow(Icons.Rounded.QrCode2, "Pay online (UPI)", "GPay, PhonePe, Paytm or BHIM · 0% fee", payment == "UPI") { payments[shop.id] = "UPI"; showPaySheet = false }
                        CartChoiceRow(Icons.Rounded.Payments, "Cash on delivery (COD)", "Pay cash when your order arrives", payment == "COD") { payments[shop.id] = "COD"; showPaySheet = false }
                    }
                    // Bike-first policy: surface voluntary Auto approval upfront when only autos are online or order is large; otherwise surface true supply gaps.
                    if (autoOnly) {
                        val nAutos = r?.autosOnline ?: 0
                        Notice(
                            "No delivery bikes online right now ($nAutos auto${if (nAutos == 1) "" else "s"} nearby). We try bike riders first — Auto delivery only happens if you voluntarily approve the upfront price on your order screen.",
                            Modifier.padding(top = 10.dp)
                        )
                        SmallButton("Invite a bike rider", Modifier.padding(top = 6.dp), tonal = true) {
                            com.bucks.app.ui.Invite.share(ctx, scope, com.bucks.app.ui.Invite.deliveryAgent(shop.area.ifBlank { shop.title }))
                        }
                    } else {
                        if (suggestAuto) {
                            val suggestText = when {
                                r?.autoSuggestReason == "NO_BIKE" || (noBike && (r?.autosOnline ?: 0) > 0) ->
                                    "No bike riders nearby. Bike riders are tried first, and you can approve Auto delivery at an upfront price on your order screen."
                                isLargeOrder || r?.autoSuggestReason == "LARGE_ORDER" ->
                                    "Large order (${st.count} items · ${rupees(st.amount)}). Bike riders are tried first — Auto delivery is also suggested if you approve the upfront price on your order screen."
                                else ->
                                    "Bike riders are tried first. Optional Auto delivery is available by your approval at an upfront price on your order screen."
                            }
                            Notice(suggestText, Modifier.padding(top = 10.dp))
                        }
                        val gapWarning = modeUnavailableReason(st, "MARKETPLACE")
                            ?: if (r?.marketplaceState == "AVAILABLE") null
                            else noRiderWarning(shop.title, mode, near(st), riderIds[shop.id], agents[shop.id], commerce.deliveryRadiusLabel)
                        gapWarning?.let { w ->
                            Notice("$w. Order for pick-up or invite a rider to unlock delivery here.", Modifier.padding(top = 10.dp))
                            SmallButton("Invite a delivery rider", Modifier.padding(top = 6.dp), tonal = true) {
                                com.bucks.app.ui.Invite.share(ctx, scope, com.bucks.app.ui.Invite.deliveryAgent(shop.area.ifBlank { shop.title }))
                            }
                        }
                    }
                    // Each shop is its own cart (QA BUG-062/063): with more than one, any shop can be checked out on its own; the rest stay here.
                    if (stores.size > 1) {
                        val oneTotal = st.amount + if (mode == "SHIP") shipFee(st) else (localFee(st) ?: 0)
                        val canOne = !commerce.placing && !blocked(st) && modeUnavailableReason(st, mode) == null && (mode !in setOf("MARKETPLACE", "STORE_RIDER") || (dropAddr != null && dropLabel.isNotBlank() && here != null)) && (mode != "SHIP" || address != null)
                        GhostButton(if (commerce.placing) stringResource(R.string.g7_cart_placing) else stringResource(R.string.gl_cart_checkout_one, shop.title, rupees(oneTotal)), Modifier.padding(top = 14.dp), enabled = canOne) {
                            val choice = Commerce.Choice(mode, payment, if (mode == "PICKUP") shop.area else dropLabel, if (mode == "SHIP") address else null)
                            commerce.checkoutAll(mapOf(shop.id to choice), here) { ids -> ids.firstOrNull()?.let(onPlacedOne) }
                        }
                    }
                    if (index < stores.lastIndex) HorizontalDivider(Modifier.padding(top = 20.dp), color = MaterialTheme.colorScheme.outlineVariant)
                }
            }
            if (needsAddress) {
                Text(stringResource(R.string.g7_cart_ship_to), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(bottom = 6.dp).semantics { heading() })
                AddressCard(address) { addressSheet = true }
                Spacer(Modifier.height(14.dp))
            }
            // Require the customer's full saved delivery address (name, phone, house/flat no., street, pincode, city, state + pin).
            if (needsDrop) {
                Text(stringResource(R.string.g7_cart_deliver_to), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(bottom = 6.dp).semantics { heading() })
                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(bottom = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    savedAddresses.forEach { a ->
                        val chipLabel = listOfNotNull(a.label.ifBlank { a.line1.take(18) }, if (a.isDefault) "★" else null).joinToString(" ")
                        Chip(chipLabel, selected = dropAddr?.id == a.id, icon = Icons.Rounded.Home) {
                            dropAddrId = a.id; addressId = a.id
                            dropLabel = fullDropText(a)
                        }
                    }
                    Chip("Add new address", selected = false, icon = Icons.Rounded.AddLocationAlt) {
                        addressSheet = true
                    }
                }
                AddressCard(dropAddr) { addressSheet = true }
                if (dropAddr != null) {
                    Spacer(Modifier.height(10.dp))
                    BucksField(dropLabel, { dropLabel = it.take(120) }, "Delivery note / landmark", "Add flat, floor, or landmark note")
                } else {
                    Muted("Please add your full delivery address (name, mobile, house/flat no., street & pincode) to place an order.", Modifier.padding(top = 8.dp, bottom = 10.dp))
                }
                if (here == null) Notice(stringResource(R.string.g7_cart_need_location), Modifier.padding(top = 8.dp, bottom = 14.dp))
                else if (dropAddr != null) Muted(
                    if (dropAddr.pin != null) stringResource(R.string.g7_cart_drop_pinned, dropAddr.label.ifBlank { stringResource(R.string.g7_cart_this_address) })
                    else stringResource(R.string.cart_no_pin_using_gps),
                    Modifier.padding(top = 6.dp, bottom = 14.dp)
                )
            }
            Spacer(Modifier.height(12.dp))
        }
        Surface(shadowElevation = 8.dp, color = MaterialTheme.colorScheme.surface) {
            Column(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 12.dp)) {
                removedUndo?.let { (uShop, uItem, uQty) ->
                    Surface(color = MaterialTheme.colorScheme.inverseSurface, shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp)) {
                        Row(Modifier.padding(start = 14.dp, end = 6.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("Removed ${uItem.name}", color = MaterialTheme.colorScheme.inverseOnSurface, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f), maxLines = 1)
                            TextButton({ commerce.add(uShop, uItem, uQty); removedUndo = null }) { Text("Undo", color = MaterialTheme.colorScheme.inversePrimary) }
                        }
                    }
                }
                // What went wrong last time stays here, next to the button, until the next try (a toast is easy to miss).
                if (commerce.checkoutErrors.isNotEmpty()) Surface(color = MaterialTheme.colorScheme.errorContainer, shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp)) {
                    Column(Modifier.padding(12.dp)) {
                        Text(if (stores.isEmpty()) stringResource(R.string.g7_cart_some_failed) else stringResource(R.string.g7_cart_not_placed), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onErrorContainer)
                        commerce.checkoutErrors.forEach { Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onErrorContainer, modifier = Modifier.padding(top = 4.dp)) }
                        Muted(stringResource(R.string.g7_cart_fix_retry), Modifier.padding(top = 6.dp))
                    }
                }
                // Several shops are several orders, each with its own delivery: say so before the button.
                if (stores.size > 1) Muted(stores.count { modeOf(it) != "PICKUP" }.let { n -> if (n > 0) pluralStringResource(R.plurals.g7_cart_orders_deliveries, n, stores.size, n) else pluralStringResource(R.plurals.g7_cart_orders, stores.size, stores.size) }, Modifier.padding(bottom = 6.dp))
                // The total includes delivery; "about" while the drop point or the fee rule isn't known yet.
                val total = if (feeUnknown && needsDrop) stringResource(R.string.g7_cart_about, rupees(grand)) else rupees(grand)
                // Why Place order can't be tapped yet, right above it (QA BUG-027: it was greyed out with no reason on screen).
                val farShop = stores.firstOrNull { blocked(it) }
                when {
                    commerce.placing -> {}
                    farShop != null -> Muted(stringResource(R.string.g7_cart_too_far, farShop.listing.title), Modifier.padding(bottom = 8.dp))
                    needsDrop && dropAddr == null -> SmallButton("Add full delivery address", Modifier.padding(bottom = 10.dp), tonal = true) { addressSheet = true }
                    needsDrop && here == null -> LocationNeeded(vm, stringResource(R.string.g7_cart_need_location), Modifier.padding(bottom = 10.dp))
                    needsDrop && dropLabel.isBlank() -> Muted(stringResource(R.string.g7_cart_why_drop), Modifier.padding(bottom = 8.dp))
                    needsAddress && address == null -> Muted(stringResource(R.string.g7_cart_why_address), Modifier.padding(bottom = 8.dp))
                }
                PrimaryButton(if (commerce.placing) stringResource(R.string.g7_cart_placing) else if (stores.size == 1) stringResource(R.string.g7_cart_place_one, total) else pluralStringResource(R.plurals.g7_cart_place_n, stores.size, stores.size, total),
                    enabled = !commerce.placing && stores.none { blocked(it) } && stores.none { modeUnavailableReason(it, modeOf(it)) != null } && (!needsDrop || (dropAddr != null && dropLabel.isNotBlank() && here != null)) && (!needsAddress || address != null)) {
                    val choices = stores.associate { st -> st.listing.id to Commerce.Choice(modeOf(st), paymentOf(st), if (modeOf(st) == "PICKUP") st.listing.area else dropLabel, if (modeOf(st) == "SHIP") address else dropAddr) }
                    commerce.checkoutAll(choices, here, onPlaced)
                }
                Muted(if (stores.size > 1) stringResource(R.string.g7_cart_accept_multi) else if (modeOf(stores.first()) == "SHIP") stringResource(R.string.g7_cart_accept_24h, stores.first().listing.title) else stringResource(R.string.g7_cart_accept_5m, stores.first().listing.title),
                    Modifier.padding(top = 8.dp).fillMaxWidth(), TextAlign.Center)
            }
        }
    }
    if (addressSheet) AddressSheet(vm, (dropAddr ?: address)?.id, startNew = addressList.isEmpty(), onPick = { a ->
        addressId = a.id; dropAddrId = a.id
        dropLabel = fullDropText(a)
    }, onDismiss = { addressSheet = false })
    if (confirmClear) AlertDialog(onDismissRequest = { confirmClear = false }, title = { Text(stringResource(R.string.g7_cart_empty_title)) }, text = { Text(if (stores.size > 1) pluralStringResource(R.plurals.g7_cart_empty_all, stores.size, stores.size) else stringResource(R.string.g7_cart_empty_from, stores.firstOrNull()?.listing?.title ?: stringResource(R.string.g7_cart_this_shop))) },
        confirmButton = { TextButton({ confirmClear = false; commerce.clear() }) { Text(stringResource(R.string.g7_cart_empty_it), color = MaterialTheme.colorScheme.error) } }, dismissButton = { TextButton({ confirmClear = false }) { Text(stringResource(R.string.g7_cart_keep)) } })
}

/**
 * What to warn about when a shop's delivery may find nobody, or null. [agents] is everyone online on a bike near the shop now (null:
 * not known, say nothing). A Bucks rider delivery can go to any of them; a store-rider delivery only to the shop's own riders among them.
 * With no agent online the shop's own riders aren't online either (they are counted in [agents]), so only pick-up is offered.
 */
@Composable
private fun noRiderWarning(shop: String, mode: String, near: Boolean, riderIds: Set<String>?, agents: Set<String>?, radius: String): String? {
    if (!near || agents == null) return null
    return when (mode) {
        "MARKETPLACE" -> if (agents.isNotEmpty()) null
            else stringResource(R.string.g7_rd_cart_none, radius, shop) + " " + stringResource(R.string.g7_rd_cart_use_pickup)
        "STORE_RIDER" -> if (riderIds == null || riderIds.any { it in agents }) null else stringResource(R.string.g7_rd_cart_store_offline, shop)
        else -> null
    }
}

@Composable
private fun V1PayMethodCard(
    title: String,
    subtitle: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    selected: Boolean,
    onClick: () -> Unit,
) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = androidx.compose.foundation.shape.RoundedCornerShape(16.dp),
        color = if (selected) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.surface,
        border = androidx.compose.foundation.BorderStroke(
            if (selected) 1.5.dp else 1.dp,
            if (selected) MaterialTheme.accent.colour else MaterialTheme.colorScheme.outlineVariant
        ),
        onClick = onClick
    ) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, tint = if (selected) MaterialTheme.accent.colour else MaterialTheme.colorScheme.onSurfaceVariant)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(title, style = MaterialTheme.typography.titleSmall)
                Muted(subtitle)
            }
            RadioButton(selected = selected, onClick = null)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CartOptionSheet(title: String, onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(bottom = 4.dp))
            content()
        }
    }
}

@Composable
private fun CartChoiceRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, subtitle: String, selected: Boolean, enabled: Boolean = true, onClick: () -> Unit) {
    Surface(
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier.fillMaxWidth().then(if (enabled) Modifier else Modifier.alpha(0.55f)),
        shape = androidx.compose.foundation.shape.RoundedCornerShape(14.dp),
        color = if (selected) MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.35f) else MaterialTheme.colorScheme.surface,
        border = androidx.compose.foundation.BorderStroke(if (selected) 1.5.dp else 1.dp, if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant)
    ) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 12.dp).heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, tint = if (enabled) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(title, style = MaterialTheme.typography.titleSmall, color = if (enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
                Muted(subtitle)
            }
            RadioButton(selected = selected, onClick = null)
        }
    }
}

/** The cart used to ask before mixing shops; it no longer does (each shop is its own order), so this shows nothing. Kept so older screens compile. */
@Composable
fun CartSwitchDialog(@Suppress("UNUSED_PARAMETER") vm: BucksViewModel) {}
