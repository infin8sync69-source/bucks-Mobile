package com.bucks.app.ui.screens

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.window.Dialog
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.tween
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.bucks.app.R
import androidx.compose.foundation.shape.RoundedCornerShape
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.payWord
import com.bucks.app.ui.dial
import com.bucks.app.ui.sms
import com.bucks.app.ui.shareText
import com.bucks.app.ui.upiPayLink
import com.bucks.app.ui.upiPayee
import androidx.compose.ui.platform.LocalContext
import com.bucks.app.ui.components.*
import com.bucks.app.ui.safety.*
import com.bucks.app.ui.theme.status

/**
 * Shown while a booking can't start because Bucks has no position for the rider (permission off, location switched off, or no fix yet):
 * says which, and [onEnable] asks for the permission, opens the phone's location switch, or looks again. Never booked from the map's default centre.
 */
@Composable
fun LocationNotice(onEnable: () -> Unit, modifier: Modifier = Modifier) {
    val ctx = LocalContext.current; var tick by remember { mutableIntStateOf(0) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { tick++ }
    val perm = remember(tick) { Here.hasPermission(ctx) }; val on = remember(tick) { Here.switchedOn(ctx) }
    Column(modifier.fillMaxWidth()) {
        Notice(when { !perm -> stringResource(R.string.g4_ride_loc_perm_off); !on -> stringResource(R.string.g4_ride_loc_switched_off)
                      else -> stringResource(R.string.g4_ride_loc_no_fix) })
        SmallButton(if (perm && on) stringResource(R.string.g4_try_again) else stringResource(R.string.g4_ride_turn_on_location), Modifier.padding(top = 8.dp), onClick = onEnable)
    }
}

/** "Pick-up in 4 min" / "under a minute"; null when the rider's position isn't known yet (a negative estimate). */
fun etaText(min: Int): String? = when { min < 0 -> null; min == 0 -> Str.get(R.string.g4_ride_eta_under_minute); else -> Str.get(R.string.g4_ride_eta_min, min) }

@Composable
fun DestinationScreen(vm: BucksViewModel, onBack: () -> Unit, onChosen: () -> Unit, onEnableLocation: () -> Unit = {}) {
    val s by vm.state.collectAsState(); var f by remember { mutableStateOf(com.bucks.app.ui.social.PlanRide.take() ?: "") }; var picked by remember { mutableStateOf<String?>(null) }
    var savedOpen by remember { mutableStateOf(false) }; var onMap by remember { mutableStateOf(false) }; var center by remember { mutableStateOf<LatLng?>(null) }
    var customAddrSheet by remember { mutableStateOf(false) }
    var customPinAt by remember { mutableStateOf<LatLng?>(null) }
    var customPrefillStreet by remember { mutableStateOf("") }
    var pickedAddr by remember { mutableStateOf<com.bucks.app.data.AddressRow?>(null) }
    val me = vm.mePos
    val noFix = vm.dispatch.enabled && s.me == null

    LaunchedEffect(vm.social.me?.id) {
        if (vm.social.enabled && !vm.commerce.addressesLoaded) vm.commerce.loadAddresses()
    }
    val savedAddresses = vm.commerce.addresses.filter { it.pin != null }
        .filter { f.isBlank() || it.label.contains(f, true) || it.oneLine.contains(f, true) }

    // Back leaves the map picker first, not the whole screen.
    BackHandler(enabled = onMap) { onMap = false }
    if (onMap) { Box(Modifier.fillMaxSize()) {
        BucksMap(Modifier.fillMaxSize(), listOf(pinAt(me, stringResource(R.string.g4_ride_pin_you), MeColor, true)), zoom = 14.0, onCenter = { center = it })
        Icon(Icons.Rounded.LocationOn, stringResource(R.string.g4_ride_destination), Modifier.align(Alignment.Center).padding(bottom = 36.dp).size(44.dp), tint = MaterialTheme.colorScheme.primary)
        IconButton({ onMap = false }, Modifier.padding(12.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surface)) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.g4_cd_back)) }
        Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth()) {
            MapAttribution(Modifier.align(Alignment.End).padding(8.dp))
            Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).padding(20.dp)) {
                Muted(stringResource(R.string.g4_ride_drag_pin), Modifier.padding(bottom = 10.dp))
                DarkButton(stringResource(R.string.g4_ride_set_destination), enabled = center != null && !noFix) {
                    center?.let { pt ->
                        customPinAt = pt
                        customPrefillStreet = f.trim()
                        onMap = false
                        customAddrSheet = true
                    }
                }
            }
        }
    }; return }

    val places = Geo.PLACES.filter { (n, ll) -> n.contains(f, ignoreCase = true) && Geo.distanceKm(me, ll) <= 60.0 }.keys.toList()
    var hits by remember { mutableStateOf<List<MapServices.PlaceHit>>(emptyList()) }; var searching by remember { mutableStateOf(false) }
    var pickedHit by remember { mutableStateOf<MapServices.PlaceHit?>(null) }
    LaunchedEffect(f) { if (f.trim().length < 3 || f == picked) { hits = emptyList(); return@LaunchedEffect }; kotlinx.coroutines.delay(350); searching = true; hits = MapServices.search(f, me); searching = false }
    val focusMgr = androidx.compose.ui.platform.LocalFocusManager.current
    val kbCtrl = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    val destScroll = rememberScrollState()
    LaunchedEffect(destScroll.isScrollInProgress) { if (destScroll.isScrollInProgress) { focusMgr.clearFocus(); kbCtrl?.hide() } }
    Column(Modifier.fillMaxSize().imePadding()) {
        Box(Modifier.padding(start = 16.dp, top = 8.dp)) { GlassBackButton(onBack = { focusMgr.clearFocus(); kbCtrl?.hide(); onBack() }) }
        Column(Modifier.padding(horizontal = 20.dp).fillMaxWidth().clip(MaterialTheme.shapes.small).background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 14.dp, vertical = 6.dp)) {
            Row(Modifier.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) { Box(Modifier.size(8.dp).clip(CircleShape).background(MaterialTheme.status.good)); Text(if (noFix) stringResource(R.string.g4_ride_waiting_location) else s.hereLabel?.let { stringResource(R.string.g4_ride_current_location_named, it) } ?: stringResource(R.string.g4_loc_current), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f).padding(start = 12.dp), maxLines = 1, overflow = TextOverflow.Ellipsis); Icon(Icons.Rounded.MyLocation, if (noFix) stringResource(R.string.g4_ride_location_not_found) else stringResource(R.string.g4_ride_using_current), Modifier.size(18.dp)) }
            HorizontalDivider(color = MaterialTheme.colorScheme.outline)
            Row(Modifier.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) { Box(Modifier.size(8.dp).clip(CircleShape).background(MaterialTheme.status.bad))
                BasicTextField(f, { f = it; picked = null; pickedHit = null; pickedAddr = null }, Modifier.weight(1f).padding(start = 12.dp), singleLine = true, textStyle = MaterialTheme.typography.bodyMedium.copy(color = MaterialTheme.colorScheme.onSurface), cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                    keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(imeAction = androidx.compose.ui.text.input.ImeAction.Search),
                    keyboardActions = androidx.compose.foundation.text.KeyboardActions(onSearch = { focusMgr.clearFocus(); kbCtrl?.hide() }),
                    decorationBox = { inner -> Box { if (f.isEmpty()) Muted(stringResource(R.string.g4_ride_enter_destination)); inner() } }) }
        }
        if (noFix) LocationNotice(onEnableLocation, Modifier.padding(horizontal = 20.dp, vertical = 10.dp))
        Column(Modifier.weight(1f).verticalScroll(destScroll).padding(horizontal = 20.dp)) {
            // 1. Saved full addresses (1-tap daily commute!)
            if (savedAddresses.isNotEmpty()) {
                Text(stringResource(R.string.ride_saved_addresses), style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = 18.dp, bottom = 6.dp))
                savedAddresses.forEach { a ->
                    val pin = a.pin ?: return@forEach
                    val title = a.label.ifBlank { a.line1.ifBlank { a.city } }
                    val selected = pickedAddr?.id == a.id
                    Row(
                        Modifier.fillMaxWidth().clip(MaterialTheme.shapes.small)
                            .background(if (selected) MaterialTheme.colorScheme.primaryContainer else Color.Transparent)
                            .clickable {
                                pickedAddr = a; pickedHit = null; picked = null
                                vm.chooseDestPlace(a.oneLine, pin)
                                onChosen()
                            }
                            .padding(vertical = 10.dp, horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(Icons.Rounded.Bookmark, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
                        Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                            Text(title, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Muted("${a.oneLine} · ${"%.1f".format(Geo.distanceKm(me, pin))} km", maxLines = 2)
                        }
                    }
                    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
                }
            }

            // 2. Always-available custom local address shortcut when typing >= 3 chars (never stuck when map lacks street names!)
            if (f.trim().length >= 3) {
                Surface(
                    shape = MaterialTheme.shapes.small,
                    color = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.55f),
                    modifier = Modifier.fillMaxWidth().padding(top = 16.dp).clip(MaterialTheme.shapes.small).clickable(enabled = !noFix) {
                        customPrefillStreet = f.trim()
                        customPinAt = center ?: me
                        onMap = true
                    }
                ) {
                    Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.EditLocationAlt, null, tint = MaterialTheme.colorScheme.primary)
                        Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                            Text(stringResource(R.string.ride_use_custom_addr, f.trim()), style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Muted(stringResource(R.string.ride_use_custom_addr_sub))
                        }
                        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onPrimaryContainer)
                    }
                }
            }

            if (hits.isNotEmpty() || searching) {
                Text(stringResource(R.string.g4_ride_places), style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = 18.dp, bottom = 6.dp))
                if (searching && hits.isEmpty()) Muted(stringResource(R.string.g4_ride_searching_map), Modifier.padding(vertical = 8.dp))
                hits.forEach { h -> HitRow(h, Geo.distanceKm(me, h.at), selected = pickedHit == h) { pickedHit = h; picked = null; pickedAddr = null } }
            }
            if (places.isNotEmpty()) Text(if (f.isBlank()) stringResource(R.string.gl_ride_popular) else stringResource(R.string.g4_ride_matches), style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = 18.dp, bottom = 6.dp))
            places.forEach { name -> PlaceRow(name, Geo.distanceKm(me, Geo.PLACES.getValue(name)), saved = name in s.savedPlaces, selected = picked == name, onStar = { vm.toggleSavedPlace(name) }) { picked = name; pickedHit = null; pickedAddr = null; f = name } }
            if (places.isEmpty() && hits.isEmpty() && !searching && f.trim().length >= 3) Muted(stringResource(R.string.g4_ride_no_place), Modifier.padding(vertical = 12.dp))
            Row(Modifier.fillMaxWidth().clickable { savedOpen = !savedOpen }.padding(vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.Bookmark, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary); Text(stringResource(R.string.g4_ride_saved_places), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f).padding(start = 10.dp)); Icon(if (savedOpen) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown, null) }
            if (savedOpen) { if (s.savedPlaces.isEmpty()) Muted(stringResource(R.string.g4_ride_star_to_save), Modifier.padding(bottom = 8.dp)); s.savedPlaces.forEach { name -> Geo.PLACES[name]?.let { ll -> PlaceRow(name, Geo.distanceKm(me, ll), saved = true, selected = picked == name, onStar = { vm.toggleSavedPlace(name) }) { picked = name; f = name } } } }
        }
        Row(Modifier.align(Alignment.CenterHorizontally).padding(vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.clip(CircleShape).border(1.dp, MaterialTheme.colorScheme.outline, CircleShape).clickable { onMap = true }.padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.LocationOn, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant); Muted(" " + stringResource(R.string.g4_ride_select_on_map)) }
            Row(Modifier.clip(CircleShape).border(1.dp, MaterialTheme.colorScheme.outline, CircleShape).clickable(enabled = !noFix) {
                customPrefillStreet = f.trim()
                customPinAt = center ?: me
                customAddrSheet = true
            }.padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.EditLocationAlt, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary); Muted(" " + stringResource(R.string.ride_enter_full_addr)) }
        }
        DarkButton(stringResource(R.string.g4_confirm), Modifier.padding(start = 20.dp, end = 20.dp, bottom = 20.dp), enabled = (picked != null || pickedHit != null || pickedAddr != null) && !noFix) {
            pickedAddr?.let { a -> a.pin?.let { vm.chooseDestPlace(a.oneLine, it); onChosen() } }
                ?: pickedHit?.let { vm.chooseDestPlace(it.name, it.at); onChosen() }
                ?: picked?.let { vm.chooseDest(it); onChosen() }
        }
    }
    if (customAddrSheet) {
        val pin = customPinAt ?: me
        FullLocalAddressSheet(
            vm = vm,
            prefillStreet = customPrefillStreet,
            pin = pin,
            onDismiss = { customAddrSheet = false },
            onConfirm = { fullLabel ->
                customAddrSheet = false
                vm.chooseDestPlace(fullLabel, pin)
                onChosen()
            }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FullLocalAddressSheet(
    vm: BucksViewModel,
    prefillStreet: String,
    pin: LatLng,
    onDismiss: () -> Unit,
    onConfirm: (String) -> Unit,
) {
    val me = vm.social.me
    var house by remember { mutableStateOf("") }
    var street by remember { mutableStateOf(prefillStreet) }
    var landmark by remember { mutableStateOf("") }
    var pincode by remember { mutableStateOf("") }
    var phone by remember { mutableStateOf("") }
    var saveForCommute by remember { mutableStateOf(true) }
    val valid = house.trim().isNotBlank() || street.trim().isNotBlank() || landmark.trim().isNotBlank()

    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 24.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(stringResource(R.string.ride_full_addr_title), style = MaterialTheme.typography.titleLarge)
            Muted(stringResource(R.string.ride_full_addr_hint))
            OutlinedTextField(house, { house = it }, label = { Text(stringResource(R.string.ride_addr_house)) }, singleLine = true, modifier = Modifier.fillMaxWidth())
            OutlinedTextField(street, { street = it }, label = { Text(stringResource(R.string.ride_addr_street)) }, singleLine = true, modifier = Modifier.fillMaxWidth())
            OutlinedTextField(landmark, { landmark = it }, label = { Text(stringResource(R.string.ride_addr_landmark)) }, singleLine = true, modifier = Modifier.fillMaxWidth())
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(pincode, { pincode = it.filter(Char::isDigit).take(6) }, label = { Text(stringResource(R.string.ride_addr_pincode)) }, singleLine = true, modifier = Modifier.weight(1f))
                OutlinedTextField(phone, { phone = it.filter(Char::isDigit).take(10) }, label = { Text(stringResource(R.string.ride_addr_phone)) }, singleLine = true, modifier = Modifier.weight(1f))
            }
            if (vm.social.enabled && me != null) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.ride_save_for_commute), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                    Switch(checked = saveForCommute, onCheckedChange = { saveForCommute = it })
                }
            }
            PrimaryButton(stringResource(R.string.ride_confirm_local_addr), enabled = valid) {
                val formatted = listOfNotNull(
                    house.trim().ifBlank { null },
                    street.trim().ifBlank { null },
                    landmark.trim().takeIf { it.isNotBlank() }?.let { "Near $it" },
                    pincode.trim().ifBlank { null },
                    phone.trim().takeIf { it.length >= 10 }?.let { "Ph $it" }
                ).joinToString(", ").take(250)
                if (saveForCommute && vm.social.enabled && me != null) {
                    vm.commerce.saveAddress(
                        com.bucks.app.data.AddressRow(
                            label = (landmark.trim().ifBlank { street.trim().ifBlank { house.trim() } }).take(30),
                            name = me.name.ifBlank { "Rider" },
                            phone = phone.trim().ifBlank { "0000000000" },
                            line1 = house.trim().ifBlank { street.trim() },
                            line2 = listOfNotNull(street.trim().takeIf { house.isNotBlank() && it.isNotBlank() }, landmark.trim().ifBlank { null }).joinToString(" · "),
                            city = me.area.ifBlank { "Local" },
                            state = "IN",
                            pincode = pincode.trim().ifBlank { "000000" },
                            isDefault = false,
                            lat = pin.lat,
                            lng = pin.lng
                        )
                    )
                }
                onConfirm(formatted)
            }
        }
    }
}

@Composable
private fun PlaceRow(name: String, km: Double, saved: Boolean, selected: Boolean, onStar: () -> Unit, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(MaterialTheme.shapes.small).background(if (selected) MaterialTheme.colorScheme.primaryContainer else Color.Transparent).clickable(onClick = onClick).padding(vertical = 10.dp, horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.LocationOn, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
        Column(Modifier.weight(1f).padding(horizontal = 10.dp)) { Text(name.substringBefore(","), style = MaterialTheme.typography.bodyMedium); Muted(stringResource(R.string.g4_ride_place_km_away, name, "%.1f".format(km)), maxLines = 1) }
        IconButton(onStar, Modifier.size(32.dp)) { Icon(if (saved) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder, if (saved) stringResource(R.string.g4_ride_unsave) else stringResource(R.string.g4_ride_save_place), tint = if (saved) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant) }
    }
    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
}

@Composable
private fun HitRow(h: MapServices.PlaceHit, km: Double, selected: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(MaterialTheme.shapes.small).background(if (selected) MaterialTheme.colorScheme.primaryContainer else Color.Transparent).clickable(onClick = onClick).padding(vertical = 10.dp, horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.LocationOn, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
        Column(Modifier.weight(1f).padding(horizontal = 10.dp)) { Text(h.name, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis); Muted(listOf(placeDetail(h), stringResource(R.string.g4_ride_km_away, "%.1f".format(km))).filter { it.isNotBlank() }.joinToString(" · "), maxLines = 1) }
    }
    HorizontalDivider(color = MaterialTheme.colorScheme.outline)
}

/** The real point when known (searched, pinned or cloud); the demo's grid position otherwise. */
private fun Place.latLng() = at ?: Geo.fromPercent(x, y)
private val HHMM = java.text.SimpleDateFormat("h:mma", java.util.Locale.ENGLISH)

@Composable
fun ChooseRideScreen(vm: BucksViewModel, onBack: () -> Unit, onConfirm: () -> Unit = {}, onSafety: () -> Unit = {}) {
    val s by vm.state.collectAsState(); val drivers by vm.repo.drivers.collectAsState()
    val dest = s.rideDest ?: return; val me = vm.pickupAt
    // The road route: its line on the map, and its distance for the fare (straight line until it arrives or when offline).
    val road = rememberRoadRoute(me, dest.latLng())
    LaunchedEffect(road) { road?.let { vm.setDestKm(it.km) } }
    // The exact platform fare, as request_ride prices it: settings fare_base + fare_<kind>_per_km × km (km to 0.1), rounded.
    // Until the settings arrive (or offline) the app's own copy of the same numbers is used.
    val fareCfg by produceState<Map<String, Double>>(emptyMap()) {
        value = runCatching { buildMap { listOf("fare_base", "fare_bike_per_km", "fare_auto_per_km", "fare_cab_per_km").forEach { k -> com.bucks.app.data.Backend.settingValue(k)?.let { put(k, it) } } } }.getOrDefault(emptyMap()) }
    fun exactFare(k: VehicleKind, km: Double): Int = Math.round((fareCfg["fare_base"] ?: 20.0) + (fareCfg["fare_${k.name.lowercase()}_per_km"] ?: k.farePerKm.toDouble()) * (Math.round(km * 10) / 10.0)).toInt()
    val pickupName = s.ridePickup?.name ?: stringResource(R.string.g4_loc_current)
    val routeDesc = stringResource(R.string.gl_cd_change_dest, pickupName, dest.name)
    LaunchedEffect(drivers, vm.dispatch.rideOptions, s.rideKind, me) {
        val currentAvailable = Geo.ring(me, drivers, s.rideKind).isNotEmpty() || vm.dispatch.rideOptions.any { it.vehicle == s.rideKind }
        if (!currentAvailable) {
            VehicleKind.PASSENGER.firstOrNull { k ->
                Geo.ring(me, drivers, k).isNotEmpty() || vm.dispatch.rideOptions.any { it.vehicle == k }
            }?.let { vm.setRideKind(it) }
        }
    }
    Box(Modifier.fillMaxSize()) {
        BucksMap(Modifier.fillMaxSize(), listOf(pinAt(me, if (s.ridePickup != null) stringResource(R.string.g4_ride_pickup) else stringResource(R.string.g4_ride_pin_you), MeColor, true), pinAt(dest.latLng(), dest.name, MaterialTheme.colorScheme.primary)) + drivers.filter { it.online }.map { pinAt(it.pos, "", MaterialTheme.status.good) }, route = road?.points ?: listOf(me, dest.latLng()))
        Row(Modifier.align(Alignment.TopCenter).fillMaxWidth().statusBarsPadding().padding(horizontal = Gutter, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top) {
            GlassBackButton(onBack)
            GlassSurface(Modifier.weight(1f).clip(RoundedCornerShape(22.dp)).clickable(role = Role.Button, onClick = onBack).semantics { contentDescription = routeDesc }, tier = GlassTier.REGULAR, shape = RoundedCornerShape(22.dp)) {
                Column(Modifier.fillMaxWidth().padding(start = 14.dp, end = 10.dp, top = 2.dp, bottom = 2.dp)) {
                    Row(Modifier.heightIn(min = 38.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Box(Modifier.size(10.dp).clip(CircleShape).background(MaterialTheme.status.good))
                        Text(pickupName, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    HorizontalDivider(color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f))
                    Row(Modifier.heightIn(min = 38.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Box(Modifier.size(10.dp).clip(RoundedCornerShape(2.dp)).background(MaterialTheme.colorScheme.onSurface))
                        Text(dest.name, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            GlassIconButton(Icons.Rounded.VerifiedUser, stringResource(R.string.gl_cd_trip_safety), onClick = onSafety)
        }
        Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().statusBarsPadding().padding(top = 104.dp)) {
            MapAttribution(Modifier.align(Alignment.End).padding(horizontal = 12.dp, vertical = 4.dp))
            Sheet(scrollable = true) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.gl_ride_choose), style = MaterialTheme.typography.headlineSmall, modifier = Modifier.weight(1f))
                    Muted(stringResource(R.string.gl_ride_km, "%.1f".format(dest.km)))
                }
                Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    VehicleKind.PASSENGER.forEach { k ->
                        val nearest = Geo.ring(me, drivers, k).firstOrNull()
                        val liveOpts = vm.dispatch.rideOptions.filter { it.vehicle == k }
                        val availableCount = maxOf(Geo.ring(me, drivers, k).size, liveOpts.size)
                        val cheapestOpt = liveOpts.minByOrNull { it.fare(dest.km) }
                        val on = s.rideKind == k
                        val f = cheapestOpt?.fare(dest.km) ?: exactFare(k, dest.km)
                        val away = cheapestOpt?.minutesAway ?: nearest?.let { maxOf(1, (it.distanceKm * 2.5).toInt()) }
                        val eta = away?.let { HHMM.format(java.util.Date(System.currentTimeMillis() + (it + dest.km * 3).toLong() * 60_000)).lowercase() }
                        val rateText = if (cheapestOpt != null) stringResource(R.string.ride_starting_from, cheapestOpt.base, cheapestOpt.perKm)
                            else stringResource(R.string.g4_ride_max_seats_fare, when (k) { VehicleKind.BIKE -> 1; VehicleKind.AUTO -> 3; VehicleKind.CAB -> 4 }, Money.format(Math.round(fareCfg["fare_${k.name.lowercase()}_per_km"] ?: k.farePerKm.toDouble()).toInt()))
                        Row(
                            Modifier.fillMaxWidth().clip(MaterialTheme.shapes.small)
                                .background(if (on) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainer)
                                .border(if (on) 2.dp else 0.dp, if (on) MaterialTheme.colorScheme.primary else Color.Transparent, MaterialTheme.shapes.small)
                                .clickable(enabled = availableCount > 0) { vm.setRideKind(k) }
                                .padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            VehicleArtwork(k.name, Modifier.alpha(if (availableCount > 0) 1f else 0.45f), width = 64.dp, height = 46.dp)
                            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                Text(if (availableCount > 0) "${k.label} ($availableCount)" else k.label, style = MaterialTheme.typography.titleSmall)
                                Muted(if (away != null) pluralStringResource(R.plurals.g4_ride_mins_away_eta, away, away, eta.orEmpty()) else stringResource(R.string.g4_ride_no_riders))
                                Muted(rateText)
                            }
                            Text(Money.format(f), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold))
                        }
                    }
                }
                // Fetch ALL nearby online vehicles with per-vehicle custom pricing (base + ₹/km).
                RideOptionsRefresher(vm, me, null)
                RideOptionsList(vm, s.rideKind, dest.km, Modifier.padding(top = 12.dp), onBookSingle = { onConfirm() })
                val problem = vm.bookingProblem(dest)
                if (problem != null) Notice(problem, Modifier.padding(top = 12.dp)) else Muted(stringResource(R.string.gl_ride_fare_note), Modifier.padding(top = 10.dp))
                val hasAny = vm.onlineCount(s.rideKind) > 0 || vm.dispatch.rideOptions.any { it.vehicle == s.rideKind }
                PrimaryButton(
                    rideBookTitle(vm, s.rideKind, dest.km) ?: stringResource(R.string.gl_ride_book, s.rideKind.label.lowercase()),
                    Modifier.padding(top = 14.dp),
                    enabled = problem == null && hasAny,
                    onClick = onConfirm
                )
            }
        }
    }
}

/**
 * Confirm (and move) the pick-up: drag the map so the pin sits where the rider should come, or search a place; the address under the pin updates.
 * "Use my location" snaps back to where I am. The fare is worked out again from the pin when it moved.
 */
@Composable
fun ConfirmPickupScreen(vm: BucksViewModel, onBack: () -> Unit, onEnableLocation: () -> Unit = {}) {
    val s by vm.state.collectAsState(); val cmds = remember { MapCommands() }; val scope = rememberCoroutineScope(); val ctx = LocalContext.current
    val cloud = vm.dispatch.enabled
    val start = vm.pickupAt; val dest = s.rideDest
    var center by remember { mutableStateOf(start) }
    // The name is the map's (the street under the pin), never the profile's area.
    val yourLocation = stringResource(R.string.g4_ride_your_location)
    var label by remember { mutableStateOf(s.ridePickup?.name ?: s.hereLabel ?: yourLocation) }
    var q by remember { mutableStateOf("") }; var hits by remember { mutableStateOf<List<MapServices.PlaceHit>>(emptyList()) }; var busy by remember { mutableStateOf(false) }
    // chosen: the rider picked a searched place (or came back with a pick-up already set). noFix: the last lookup of where the phone is failed.
    var chosen by remember { mutableStateOf(s.ridePickup != null) }; var noFix by remember { mutableStateOf(false) }
    var rideReadiness by remember { mutableStateOf<LocalityReadiness?>(null) }
    var reportedGapFor by remember { mutableStateOf<String?>(null) }
    val waiting = cloud && s.me == null
    LaunchedEffect(Unit) { delay(300); cmds.moveTo(start, 16.0) }
    LaunchedEffect(cloud, center.lat, center.lng, s.rideKind) {
        if (!cloud) return@LaunchedEffect
        delay(350)
        val lr = ResilienceBackend.localityReadiness(center.lat, center.lng) ?: return@LaunchedEffect
        rideReadiness = lr
        val st = lr.rideState(s.rideKind)
        val picked = vm.dispatch.pickedOptions.any { it.vehicle == s.rideKind }
        if (!picked && st != "AVAILABLE" && reportedGapFor != "${s.rideKind.name}:${center.lat.toInt()}:${center.lng.toInt()}") {
            reportedGapFor = "${s.rideKind.name}:${center.lat.toInt()}:${center.lng.toInt()}"
            ResilienceBackend.reportSupplyGap(s.rideKind.name, center.lat, center.lng)
        }
    }
    // The first fix arrived while the pin still sat on the map's default centre: put the pin where the phone is.
    LaunchedEffect(s.me != null) { if (s.me != null) { noFix = false; if (!chosen && s.ridePickup == null) cmds.moveTo(vm.mePos, 16.0) } }
    // The street name under the pin, a moment after the map stops moving.
    LaunchedEffect(center) { delay(700); MapServices.label(center)?.let { label = it } }
    LaunchedEffect(q) { if (q.trim().length < 3) { hits = emptyList(); return@LaunchedEffect }; delay(450); hits = MapServices.search(q, center).take(5) }
    val movedM = Geo.distanceKm(center, vm.mePos) * 1000
    val moved = chosen || movedM > 50
    Box(Modifier.fillMaxSize()) {
        BucksMap(Modifier.fillMaxSize(), listOf(pinAt(vm.mePos, stringResource(R.string.g4_ride_pin_you), MeColor, true)), zoom = 16.0, commands = cmds, onCenter = { center = it })
        // The pin stays in the middle; the map moves under it.
        Icon(Icons.Rounded.LocationOn, stringResource(R.string.g4_ride_pickup), Modifier.align(Alignment.Center).offset(y = (-20).dp).size(44.dp), tint = MaterialTheme.colorScheme.primary)
        Column(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 12.dp, vertical = 8.dp)) {
            GlassSurface(tier = GlassTier.REGULAR, shape = RoundedCornerShape(28.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    GlassBackButton(onBack)
                    OutlinedTextField(q, { q = it }, placeholder = { Text(stringResource(R.string.g4_ride_search_pickup)) }, singleLine = true, modifier = Modifier.weight(1f),
                        colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = Color.Transparent, focusedBorderColor = Color.Transparent))
                    if (q.isNotEmpty()) IconButton({ q = ""; hits = emptyList() }) { Icon(Icons.Rounded.Close, stringResource(R.string.g4_cd_clear)) }
                }
            }
            if (hits.isNotEmpty()) GlassSurface(Modifier.padding(top = 6.dp), tier = GlassTier.THICK, shape = RoundedCornerShape(20.dp)) {
                Column { hits.forEach { h -> HitRow(h, Geo.distanceKm(vm.mePos, h.at), false) { q = ""; hits = emptyList(); label = h.name; center = h.at; chosen = true; cmds.moveTo(h.at, 16.0) } } }
            }
        }
        Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth()) {
            Row(Modifier.padding(horizontal = 12.dp).fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
                Spacer(Modifier.weight(1f))
                Surface(shape = CircleShape, shadowElevation = 4.dp, color = MaterialTheme.colorScheme.surface, modifier = Modifier.size(48.dp).clickable { chosen = false; cmds.moveTo(vm.mePos, 16.0) }) { Box(contentAlignment = Alignment.Center) { Icon(Icons.Rounded.MyLocation, stringResource(R.string.g4_loc_use_current)) } }
            }
            Row(Modifier.padding(horizontal = 12.dp, vertical = 4.dp)) { MapAttribution() }
            Sheet {
                var pickupLandmark by remember { mutableStateOf("") }
                val savedPickups = vm.commerce.addresses.filter { it.pin != null }
                LaunchedEffect(vm.social.me?.id) {
                    if (vm.social.enabled && !vm.commerce.addressesLoaded) vm.commerce.loadAddresses()
                }
                Text(stringResource(R.string.g4_ride_pickup), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(if (waiting && !moved) stringResource(R.string.g4_ride_finding_you) else label, style = MaterialTheme.typography.titleMedium, maxLines = 2)
                if (savedPickups.isNotEmpty()) {
                    Row(Modifier.fillMaxWidth().padding(top = 6.dp).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        savedPickups.take(4).forEach { a ->
                            val pin = a.pin ?: return@forEach
                            Chip(a.label.ifBlank { a.line1.take(16) }, selected = label == a.oneLine) {
                                label = a.oneLine
                                center = pin
                                chosen = true
                                cmds.moveTo(pin, 16.0)
                            }
                        }
                    }
                }
                OutlinedTextField(
                    value = pickupLandmark,
                    onValueChange = { pickupLandmark = it.take(100) },
                    label = { Text(stringResource(R.string.ride_pickup_note)) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().padding(top = 8.dp)
                )
                Muted(if (movedM > 50) stringResource(R.string.g4_ride_pin_moved, com.bucks.app.ui.formatDistance(movedM)) else stringResource(R.string.g4_ride_pin_hint), Modifier.padding(vertical = 8.dp))
                if (noFix || (waiting && !moved)) LocationNotice(onEnableLocation, Modifier.padding(bottom = 12.dp))
                val pickedHere = vm.dispatch.pickedOptions.any { it.vehicle == s.rideKind }
                val rideGapState = if (cloud && !pickedHere) rideReadiness?.rideState(s.rideKind)?.takeIf { it != "AVAILABLE" } else null
                if (rideGapState != null) {
                    val gapText = if (rideGapState == "NO_LOCAL_SUPPLY")
                        "No ${s.rideKind.label.lowercase()} drivers are registered here yet. Invite a driver to unlock rides."
                    else
                        "${s.rideKind.label} drivers here are offline right now. Try again shortly or invite another driver."
                    Notice(gapText, Modifier.padding(bottom = 8.dp))
                    SmallButton("Invite a ${s.rideKind.label.lowercase()} driver", Modifier.padding(bottom = 10.dp), tonal = true) {
                        com.bucks.app.ui.Invite.share(ctx, scope, com.bucks.app.ui.Invite.driver(s.rideKind.label.lowercase(), label.ifBlank { "you" }))
                    }
                }
                vm.dispatch.bookError?.let { err ->
                    Surface(color = MaterialTheme.colorScheme.errorContainer, shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp)) {
                        Text(stringResource(R.string.g4_ride_book_failed, err), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onErrorContainer, modifier = Modifier.padding(12.dp))
                    }
                }
                PrimaryButton(if (busy) stringResource(R.string.g4_ride_checking_route) else if (vm.dispatch.bookError != null) stringResource(R.string.g4_try_again) else stringResource(R.string.g4_ride_confirm_pickup), enabled = !busy && !vm.dispatch.busy && rideGapState == null) {
                    scope.launch { busy = true
                        try {
                            var at = center; var name = label
                            if (cloud && !moved) {
                                if (!vm.refreshLocation(ctx)) { noFix = true; return@launch }
                                ensureActive(); noFix = false; at = vm.mePos; name = vm.state.value.hereLabel ?: label
                            }
                            val fullPickup = listOfNotNull(pickupLandmark.trim().ifBlank { null }, name.trim().ifBlank { null }).joinToString(" · ").take(250)
                            vm.setPickup(fullPickup, at)
                            if (dest != null) MapServices.route(at, dest.at ?: Geo.fromPercent(dest.x, dest.y))?.let { vm.setDestKm(it.km) }
                            ensureActive(); vm.requestRide()
                        } finally { busy = false }
                    }
                }
            }
        }
    }
}

@Composable
fun SearchingScreen(vm: BucksViewModel, onChangeType: () -> Unit, onBack: () -> Unit = {}) {
    val s by vm.state.collectAsState(); val drivers by vm.repo.drivers.collectAsState(); val r = s.ride ?: return
    val n = vm.onlineCount(r.kind); val cancelling = vm.dispatch.cancelling
    var cancel by remember { mutableStateOf(false) }
    // Back while searching asks first (leaving would leave the request ringing); once nobody took it, Back just leaves.
    BackHandler(enabled = r.status == RideStatus.SEARCHING) { cancel = true }
    BackHandler(enabled = r.status == RideStatus.NO_DRIVER) { vm.dismissEndedRide(); onBack() }
    Column(Modifier.fillMaxSize()) {
        BucksTopBar()
        // The 5 km circle the request rings within, with the riders of this kind that are in it.
        Box(Modifier.weight(1f).fillMaxWidth()) {
            BucksMap(Modifier.fillMaxSize(), listOf(pinAt(vm.pickupAt, stringResource(R.string.g4_ride_pickup), MeColor, true), pinAt(r.dest.latLng(), r.dest.name, MaterialTheme.status.bad)) + drivers.filter { it.online && it.vehicle == r.kind }.map { pinAt(it.pos, "", MaterialTheme.colorScheme.primary) },
                zoom = 13.0, circle = vm.pickupAt to 5000.0)
            MapAttribution(Modifier.align(Alignment.BottomEnd).padding(8.dp)) }
        Sheet {
            if (r.status == RideStatus.SEARCHING) {
                Row(verticalAlignment = Alignment.CenterVertically) { PulseRings(Modifier.size(56.dp)) { VehicleArtwork(r.kind.name, Modifier.breathe(amount = 0.08f), width = 44.dp, height = 32.dp, framed = false) }; Column(Modifier.padding(start = 12.dp)) { Text(stringResource(R.string.g4_ride_looking, r.kind.label.lowercase()), style = MaterialTheme.typography.titleLarge); Muted(if (r.picked > 0) stringResource(R.string.gr_looking_sub_picked, r.kind.label) else stringResource(R.string.g4_ride_looking_sub, r.kind.label)) } }
                if (vm.cloud) {
                    Muted("Want a faster pickup? Add an optional tip (fare now ${Money.format(r.fare)}).", Modifier.padding(top = 10.dp))
                    Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf(10, 20, 30).forEach { amt ->
                            FilledTonalButton({ vm.dispatch.boostRide(amt) }, Modifier.weight(1f).heightIn(min = 48.dp), enabled = !vm.dispatch.widening) { Text("+₹$amt") }
                        }
                    }
                }
                RingEveryone(vm, r)
                BadButton(if (cancelling) stringResource(R.string.g4_ride_cancelling) else stringResource(R.string.g4_ride_cancel_request), Modifier.padding(top = if (r.picked > 0) 10.dp else 14.dp), enabled = !cancelling) { cancel = true }
            } else {
                Text(stringResource(R.string.g4_ride_no_rider_accepted), style = MaterialTheme.typography.titleLarge); Muted(if (n > 0) stringResource(R.string.g4_ride_all_busy) else stringResource(R.string.g4_ride_nobody_online))
                if (vm.cloud) Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(10, 20, 30).forEach { amt ->
                        FilledTonalButton({ vm.dispatch.boostRide(amt) }, Modifier.weight(1f).heightIn(min = 48.dp), enabled = !vm.dispatch.widening) { Text("+₹$amt & retry") }
                    }
                }
                PrimaryButton(stringResource(R.string.g4_ride_ring_again), Modifier.padding(top = 14.dp)) { vm.requestRide() }; GhostButton(stringResource(R.string.g4_ride_change_type), Modifier.padding(top = 10.dp), onClick = onChangeType)
            }
        }
    }
    if (cancel) RideCancelSheet(vm, null, false) { cancel = false }
}

@Composable
fun DriverFoundScreen(vm: BucksViewModel, onChatWith: (String, String) -> Unit, onCall: (String, String) -> Unit, showToast: (String) -> Unit, onBack: (() -> Unit)? = null) {
    val s by vm.state.collectAsState(); val r = s.ride ?: return; val d = r.driver ?: return
    val arrived = r.status == RideStatus.ARRIVED; var cancel by remember { mutableStateOf(false) }; val ctx = LocalContext.current; val cancelling = vm.dispatch.cancelling; val scope = rememberCoroutineScope()
    val me = vm.mePos; val car = r.driverAt ?: Geo.fromPercent(r.driverX, r.driverY); val road = rememberRoadRoute(car, me)
    val noNumber = stringResource(R.string.g4_ride_no_number, d.name.substringBefore(' ')); val riderWord = stringResource(R.string.g4_ride_rider)
    val tripMsg = stringResource(R.string.g4_ride_share_msg, r.dest.name, d.name, d.model, d.plate); val linkCopied = stringResource(R.string.g4_ride_link_copied)
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f).fillMaxWidth()) { BucksMap(Modifier.fillMaxSize(), listOf(pinAt(me, stringResource(R.string.g4_ride_pin_you), MaterialTheme.colorScheme.primary, true), pinAt(car, d.name.substringBefore(' '), MaterialTheme.status.good)), zoom = 15.0, route = road?.points ?: listOf(car, me)); MapAttribution(Modifier.align(Alignment.BottomEnd).padding(8.dp))
            onBack?.let { Box(Modifier.align(Alignment.TopStart).statusBarsPadding().padding(16.dp)) { GlassBackButton(it) } }
            Box(Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(16.dp)) { SosAction(r.id, vm.cloud) { vm.mePos } } }
        // Trip board: an ink ETA band, then the sheet: plate card with the PIN, the driver with call and message, the route, the fare,
        // Share trip and Cancel. The driver's trust is ↑/↓ (TrustBadge), never stars. No vehicle photo: none is stored for a vehicle.
        val call: () -> Unit = { if (vm.cloud) { if (d.phone.isBlank()) showToast(noNumber) else dial(ctx, d.phone) } else onCall(d.name, "") }
        val message: () -> Unit = { if (vm.cloud) { if (d.phone.isBlank()) showToast(noNumber) else sms(ctx, d.phone) } else onChatWith(d.name, riderWord) }
        val share: () -> Unit = { if (vm.cloud) scope.launch { TripSafety.shareTrip(ctx, r.id, true, tripMsg) { url -> Str.get(R.string.sf_share_msg, d.name, d.model, d.plate, url) } } else showToast(linkCopied) }
        val ink = MaterialTheme.colorScheme.onSurface; val paper = MaterialTheme.colorScheme.surface
        Box(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)).background(ink).padding(start = 20.dp, end = 20.dp, top = 14.dp, bottom = 30.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Schedule, null, Modifier.size(20.dp), tint = paper)
            AnimatedContent(if (arrived) stringResource(R.string.g4_ride_rider_here) else stringResource(R.string.g4_ride_rider_on_way), Modifier.weight(1f).padding(horizontal = 10.dp), label = "rideHeadline") { t ->
                Text(t, style = MaterialTheme.typography.titleMedium, color = paper) }
            if (!arrived) etaText(r.etaMin)?.let { eta -> Box(Modifier.clip(CircleShape).background(paper.copy(alpha = 0.14f)).padding(horizontal = 12.dp, vertical = 4.dp)) { Text(eta, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.ExtraBold), color = paper) } }
        }
        Column(Modifier.fillMaxWidth().padding(top = 50.dp).clip(RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)).background(paper).heightIn(max = 540.dp).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).border(1.dp, MaterialTheme.colorScheme.outline, RoundedCornerShape(22.dp)).padding(start = 18.dp, end = 12.dp, top = 14.dp, bottom = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(d.plate, style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.ExtraBold, letterSpacing = 0.5.sp))
                    Muted(listOfNotNull(d.model.ifBlank { null }, d.vehicle.label).joinToString(" · "))
                    Box(Modifier.padding(top = 4.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(horizontal = 10.dp, vertical = 4.dp)) {
                        Text(stringResource(R.string.gl_share_pin, r.pin), style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.ExtraBold)) }
                }
                VehicleArtwork(d.vehicle.name, width = 72.dp, height = 52.dp)
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Avatar(initials(d.name), size = 48)
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) { Text(d.name, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold)); Box(Modifier.padding(top = 2.dp)) { TrustBadge(d.trust, compact = true) } }
                listOf(Triple(Icons.Rounded.Call, stringResource(R.string.gl_cd_call_driver, d.name.substringBefore(' ')), call), Triple(Icons.Rounded.ChatBubbleOutline, stringResource(R.string.gl_cd_message_driver, d.name.substringBefore(' ')), message)).forEach { (icon, label, go) ->
                    Box(Modifier.padding(start = 8.dp).size(48.dp).clip(CircleShape).background(ink).clickable(onClickLabel = label, role = androidx.compose.ui.semantics.Role.Button, onClick = go), contentAlignment = Alignment.Center) { Icon(icon, label, Modifier.size(20.dp), tint = paper) } }
            }
            RoutePoints(r.pickupLabel.ifBlank { stringResource(R.string.g4_ride_pickup_point) }, r.dest.name)
            Row(verticalAlignment = Alignment.CenterVertically) { Text(stringResource(R.string.g4_ride_total_fare), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f)); Text(Money.format(r.fare), style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold)) }
            // With Firebase the driver starts the trip once they've entered your PIN.
            if (arrived && !vm.cloud) DarkButton(stringResource(R.string.g4_ride_start_trip)) { vm.startTrip() }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SecondaryButton(stringResource(R.string.g4_ride_share_trip), Modifier.weight(1f), onClick = share)
                Box(Modifier.weight(1f)) { BadButton(if (cancelling) stringResource(R.string.g4_ride_cancelling) else stringResource(R.string.g4_ride_cancel_ride), enabled = !cancelling) { cancel = true } }
            }
        }
        }
    }
    if (cancel) RideCancelSheet(vm, d.name.substringBefore(' '), arrived) { cancel = false }
}

/** The reason sheet for cancelling a ride. While nobody has accepted no reason is needed; once a driver did, one is required and the driver is told why. */
@Composable
private fun RideCancelSheet(vm: BucksViewModel, driverName: String?, arrived: Boolean, onClose: () -> Unit) {
    var busy by remember { mutableStateOf(false) }
    var stats by remember { mutableStateOf<CancelStats?>(null) }
    LaunchedEffect(Unit) { if (vm.cloud && driverName != null) stats = runCatching { Backend.myCancelStats() }.getOrNull() }
    val n = stats?.riderDay ?: 0
    CancelSheet(
        title = if (driverName == null) stringResource(R.string.g4_ride_cancel_request_title) else stringResource(R.string.g4_ride_cancel_ride_title),
        message = when { driverName == null -> stringResource(R.string.g4_ride_cancel_request_msg); arrived -> stringResource(R.string.g4_ride_cancel_arrived_msg, driverName); else -> stringResource(R.string.g4_ride_cancel_on_way_msg, driverName) },
        reasons = CancelReasons.rider, requireReason = driverName != null, confirmLabel = if (driverName == null) stringResource(R.string.g4_ride_cancel_request) else stringResource(R.string.g4_ride_cancel_ride),
        keepLabel = if (driverName == null) stringResource(R.string.g4_ride_keep_searching) else stringResource(R.string.g4_ride_keep_ride),
        nudge = if (n >= 2) pluralStringResource(R.plurals.g4_ride_cancel_nudge, n, n) else null, busy = busy || vm.dispatch.cancelling,
        onConfirm = { code, note -> busy = true; vm.cancelRide(code, note) { ok -> busy = false; if (ok) onClose() } }, onDismiss = onClose)
}

@Composable
fun InRideScreen(vm: BucksViewModel, showToast: (String) -> Unit) {
    val s by vm.state.collectAsState(); val r = s.ride ?: return; val d = r.driver ?: return; val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    val tripMsg = stringResource(R.string.g4_ride_share_msg, r.dest.name, d.name, d.model, d.plate); val linkCopied = stringResource(R.string.g4_ride_link_copied)
    val car = r.driverAt ?: Geo.fromPercent(r.driverX, r.driverY)
    Column(Modifier.fillMaxSize()) {
        BucksTopBar()
        val road = rememberRoadRoute(car, r.dest.latLng())
        Box(Modifier.weight(1f).fillMaxWidth()) {
            BucksMap(Modifier.fillMaxSize(), listOf(pinAt(r.dest.latLng(), r.dest.name, MaterialTheme.status.bad), pinAt(car, stringResource(R.string.g4_ride_pin_you), MaterialTheme.status.good, true)), zoom = 15.0, route = road?.points ?: listOf(car, r.dest.latLng()))
            MapAttribution(Modifier.align(Alignment.BottomEnd).padding(8.dp)) }
        Sheet {
            Text(stringResource(R.string.g4_ride_on_way_to, r.dest.name), style = MaterialTheme.typography.titleLarge)
            Muted(stringResource(R.string.g4_ride_km_left, "%.1f".format((1 - r.progress) * r.dest.km), d.name, d.plate))
            LinearProgressIndicator(progress = { r.progress }, modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp).height(6.dp).clip(CircleShape), trackColor = MaterialTheme.colorScheme.surfaceContainerHigh, gapSize = 0.dp, drawStopIndicator = {})
            RideCheckCard(r.id, vm.cloud) { car }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                SosAction(r.id, vm.cloud) { car }
                IconAction(Icons.Rounded.Share, stringResource(R.string.g4_ride_share_trip)) { if (vm.cloud) scope.launch { TripSafety.shareTrip(ctx, r.id, true, tripMsg) { url -> Str.get(R.string.sf_share_msg, d.name, d.model, d.plate, url) } } else showToast(linkCopied) }
            }
        }
    }
}

@Composable
fun PayScreen(vm: BucksViewModel) {
    val s by vm.state.collectAsState(); val r = s.ride ?: return; val d = r.driver ?: return
    ContentColumn { BucksTopBar()
        Column(Modifier.verticalScroll(rememberScrollState()).padding(20.dp).padding(top = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.popIn()) { Avatar(icon = Icons.Rounded.Flag, size = 64) }
            Headline(stringResource(R.string.g4_ride_arrived_at, r.dest.name), Modifier.padding(top = 16.dp)); Muted(stringResource(R.string.g4_ride_km_with, r.dest.km.toString(), d.name), align = TextAlign.Center)
            BucksCard(Modifier.padding(vertical = 22.dp), tint = true) { Muted(stringResource(R.string.g4_ride_total_payable), Modifier.align(Alignment.CenterHorizontally)); Text(Money.format(animatedInt(r.fare)), style = MaterialTheme.typography.displaySmall, modifier = Modifier.align(Alignment.CenterHorizontally)) }
            if (vm.dispatch.enabled) CloudPayPanel(vm, r, d)
            else Column(verticalArrangement = Arrangement.spacedBy(10.dp)) { PrimaryButton(stringResource(R.string.g4_ride_pay_cash)) { vm.payRide("Cash") }; GhostButton("Google Pay") { vm.payRide("Google Pay") }; GhostButton("Amazon Pay") { vm.payRide("Amazon Pay") }; GhostButton(stringResource(R.string.g4_ride_scan_qr)) { vm.payRide("Rider QR") } }
        }
    }
}

/**
 * Cloud ride: pay through the driver's UPI QR (their app opens with the fare filled in) or hand over cash; both tell the driver.
 * "Done · I paid" only appears once the rider has been to their UPI app and come back to Bucks, or chose cash: Bucks can't see the
 * payment itself, so the least it can do is not offer the confirmation before the rider has even tried.
 */
@Composable
private fun CloudPayPanel(vm: BucksViewModel, r: Ride, d: Driver) {
    val ctx = LocalContext.current; val paying = vm.dispatch.paying
    var contact by remember(r.id) { mutableStateOf<ContactRow?>(null) }; var loaded by remember(r.id) { mutableStateOf(false) }; var upiOpened by remember(r.id) { mutableStateOf(false) }
    var away by remember(r.id) { mutableStateOf(false) }; var returned by remember(r.id) { mutableStateOf(false) }
    var confirmCash by remember { mutableStateOf(false) }
    LaunchedEffect(r.id) { contact = runCatching { vm.dispatch.contact(r.id) }.getOrNull(); loaded = true }
    // Leaving Bucks for the UPI app and coming back is what "returned" means. Pause/resume, not stop/start: some UPI apps open as a
    // see-through screen over Bucks, which pauses it without ever stopping it.
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { if (upiOpened) away = true }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { if (away) returned = true }
    val upi = contact?.upiUri?.takeIf { it.startsWith("upi://pay", ignoreCase = true) }
    val first = d.name.substringBefore(' ')
    val noUpiApp = stringResource(R.string.g4_ride_no_upi_app)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        when {
            !loaded -> Row(Modifier.fillMaxWidth().height(52.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp); Muted("  " + stringResource(R.string.g4_ride_checking_payments, first)) }
            upi == null -> Notice(stringResource(R.string.g4_ride_no_upi_qr, first, Money.format(r.fare)))
            else -> {
                upiPayee(upi)?.let { (pn, pa) -> Muted(stringResource(R.string.g4_ride_upi_payee, pn, pa), align = TextAlign.Center, modifier = Modifier.fillMaxWidth()) }
                DarkButton(if (upiOpened) stringResource(R.string.g4_ride_open_upi_again) else stringResource(R.string.g4_ride_pay_upi, r.fare), enabled = !paying) {
                    val link = upiPayLink(upi, r.fare, "Bucks ride")
                    val ok = runCatching { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link))) }.isSuccess
                    if (ok) { upiOpened = true; away = false; returned = false } else vm.toast(noUpiApp)
                }
                if (upiOpened && !returned) Muted(stringResource(R.string.g4_ride_finish_upi), align = TextAlign.Center, modifier = Modifier.fillMaxWidth())
                if (upiOpened && returned) PrimaryButton(if (paying) stringResource(R.string.g4_saving) else stringResource(R.string.g4_ride_paid_upi, r.fare), enabled = !paying) { vm.payRide("UPI") }
            }
        }
        if (loaded) GhostButton(if (paying) stringResource(R.string.g4_saving) else stringResource(R.string.g4_ride_paid_cash), enabled = !paying) { confirmCash = true }
        Muted(stringResource(R.string.g4_ride_pay_honesty), align = TextAlign.Center, modifier = Modifier.fillMaxWidth())
    }
    if (confirmCash) AlertDialog(onDismissRequest = { confirmCash = false }, title = { Text(stringResource(R.string.g4_ride_paid_cash_q, Money.format(r.fare))) }, text = { Text(stringResource(R.string.g4_ride_paid_cash_told, first)) },
        confirmButton = { TextButton({ confirmCash = false; vm.payRide("CASH") }) { Text(stringResource(R.string.g4_ride_yes_paid)) } }, dismissButton = { TextButton({ confirmCash = false }) { Text(stringResource(R.string.g4_ride_not_yet)) } })
}

@Composable
fun RateRideScreen(vm: BucksViewModel) {
    val s by vm.state.collectAsState(); val r = s.ride ?: return; val d = r.driver ?: return
    var vote by remember { mutableStateOf<Int?>(null) }; var comment by remember { mutableStateOf("") }; var reason by remember { mutableStateOf<String?>(null) }
    ContentColumn { BucksTopBar()
        Column(Modifier.verticalScroll(rememberScrollState()).imePadding().padding(20.dp).padding(top = 24.dp)) {
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) { Avatar(initials(d.name), size = 76); Headline(stringResource(R.string.g4_ride_how_was, d.name.substringBefore(' ')), Modifier.padding(top = 12.dp)); Muted(stringResource(R.string.g4_ride_paid_by, Money.format(r.fare), payWord(r.paidWith)), align = TextAlign.Center) }
            Row(Modifier.fillMaxWidth().padding(vertical = 22.dp), horizontalArrangement = Arrangement.Center) { VoteArrow(true, vote == 1, Modifier.width(96.dp)) { vote = 1 }; Spacer(Modifier.width(12.dp)); VoteArrow(false, vote == -1, Modifier.width(96.dp)) { vote = -1 } }
            if (vote == -1) { Text(stringResource(R.string.g4_vote_what_wrong), style = MaterialTheme.typography.labelLarge, modifier = Modifier.padding(bottom = 6.dp)); ReasonChips(reason) { reason = it }; Spacer(Modifier.height(10.dp)) }
            BucksField(comment, { comment = it.take(500) }, stringResource(R.string.g4_vote_more_hint), if (vote == -1) stringResource(R.string.g4_ride_what_happened) else stringResource(R.string.g4_ride_good_hint), singleLine = false, minLines = 2)
            PrimaryButton(stringResource(R.string.g4_fb_post)) { vm.finishRide(vote, comment, false, reason) }
            TextButton(onClick = { vm.finishRide(null, "", true) }, modifier = Modifier.align(Alignment.CenterHorizontally).padding(top = 6.dp)) { Text(stringResource(R.string.g4_ride_skip)) }
        }
    }
}
