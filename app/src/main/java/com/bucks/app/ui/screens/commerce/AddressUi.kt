package com.bucks.app.ui.screens.commerce

import androidx.compose.ui.res.stringResource
import com.bucks.app.R
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.bucks.app.data.AddressRow
import com.bucks.app.data.MapServices
import com.bucks.app.data.Pincode
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import kotlinx.coroutines.launch

/** The address a shipped order goes to: who, the number the courier calls, the lines, with a Change button. */
@Composable
fun AddressCard(a: AddressRow?, onChange: () -> Unit) = BucksCard(onClick = onChange) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.LocationOn, null, tint = MaterialTheme.colorScheme.primary)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            if (a == null) { Text(stringResource(R.string.g7_addr_add_delivery), style = MaterialTheme.typography.titleMedium); Muted(stringResource(R.string.g7_addr_add_delivery_sub)) }
            else { Text(listOfNotNull(a.name, a.label.ifBlank { null }).joinToString(" · "), style = MaterialTheme.typography.titleMedium); Muted(a.oneLine); Muted(stringResource(R.string.g7_addr_mobile, a.phone)) }
        }
        Text(if (a == null) stringResource(R.string.g7_addr_add) else stringResource(R.string.g7_addr_change), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
    }
}

/**
 * The address book in a sheet: pick one for this order, edit or delete saved ones, or add a new one (pincode fills city and state).
 * Also the place to manage addresses on their own, so it works without a cart ([onPick] null hides the radio buttons).
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun AddressSheet(vm: BucksViewModel, selectedId: String?, startNew: Boolean = false, onPick: ((AddressRow) -> Unit)?, onDismiss: () -> Unit) {
    val commerce = vm.commerce
    LaunchedEffect(Unit) { commerce.loadAddresses() }
    var editing by remember { mutableStateOf<AddressRow?>(null) }; var adding by remember { mutableStateOf(startNew) }
    var confirmDelete by remember { mutableStateOf<AddressRow?>(null) }
    val st by vm.state.collectAsState()
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.imePadding().verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 28.dp)) {
            if (adding || editing != null) {
                AddressForm(vm, editing, first = commerce.addresses.isEmpty(), here = st.me, onCancel = { adding = false; editing = null }) { saved ->
                    commerce.saveAddress(saved) { r -> adding = false; editing = null; onPick?.invoke(r); if (onPick != null) onDismiss() }
                }
            } else {
                Text(if (onPick != null) stringResource(R.string.g7_addr_deliver_to) else stringResource(R.string.g7_addr_mine), style = MaterialTheme.typography.titleLarge)
                if (!commerce.addressesLoaded) SkeletonLines(3, Modifier.padding(top = 16.dp))
                else if (commerce.addresses.isEmpty()) Muted(stringResource(R.string.g7_addr_none), Modifier.padding(top = 10.dp))
                commerce.addresses.forEach { a ->
                    Row(Modifier.fillMaxWidth().padding(top = 10.dp).then(if (onPick != null) Modifier.selectable(a.id == selectedId, role = Role.RadioButton, onClick = { onPick(a); onDismiss() }) else Modifier), verticalAlignment = Alignment.Top) {
                        if (onPick != null) RadioButton(a.id == selectedId, null, Modifier.padding(top = 2.dp, end = 8.dp))
                        Column(Modifier.weight(1f)) {
                            Text(listOfNotNull(a.name, a.label.ifBlank { null }, if (a.isDefault) stringResource(R.string.g7_addr_default) else null).joinToString(" · "), style = MaterialTheme.typography.titleSmall)
                            Muted(a.oneLine); Muted(stringResource(R.string.g7_addr_mobile, a.phone))
                        }
                        IconButton({ editing = a }) { Icon(Icons.Rounded.Edit, stringResource(R.string.g7_cd_addr_edit, a.name)) }
                        IconButton({ confirmDelete = a }) { Icon(Icons.Rounded.DeleteOutline, stringResource(R.string.g7_cd_addr_delete, a.name), tint = MaterialTheme.colorScheme.error) }
                    }
                    HorizontalDivider(Modifier.padding(top = 8.dp), color = MaterialTheme.colorScheme.outlineVariant)
                }
                OutlinedButton({ adding = true }, Modifier.padding(top = 14.dp).fillMaxWidth().heightIn(min = 48.dp)) { Icon(Icons.Rounded.Add, null); Spacer(Modifier.width(8.dp)); Text(stringResource(R.string.g7_addr_add_new)) }
            }
        }
    }
    confirmDelete?.let { a -> AlertDialog(onDismissRequest = { confirmDelete = null }, title = { Text(stringResource(R.string.g7_addr_delete_title)) }, text = { Text("${a.name}, ${a.oneLine}") },
        confirmButton = { TextButton({ a.id?.let { commerce.deleteAddress(it) }; confirmDelete = null }) { Text(stringResource(R.string.g7_addr_delete), color = MaterialTheme.colorScheme.error) } }, dismissButton = { TextButton({ confirmDelete = null }) { Text(stringResource(R.string.g7_addr_keep)) } }) }
}

/** Add or edit one address. Checks what the server checks (10-digit mobile, 6-digit pincode) and says what is wrong next to the field. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AddressForm(vm: BucksViewModel, existing: AddressRow?, first: Boolean, here: com.bucks.app.data.LatLng?, onCancel: () -> Unit, onSave: (AddressRow) -> Unit) {
    val me = vm.social.me
    var label by remember { mutableStateOf(existing?.label ?: if (first) "Home" else "") }
    var name by remember { mutableStateOf(existing?.name ?: me?.name.orEmpty()) }
    var phone by remember { mutableStateOf(existing?.phone ?: "") }
    var pin by remember { mutableStateOf(existing?.pincode ?: "") }; var line1 by remember { mutableStateOf(existing?.line1 ?: "") }; var line2 by remember { mutableStateOf(existing?.line2 ?: "") }
    var city by remember { mutableStateOf(existing?.city ?: "") }; var state by remember { mutableStateOf(existing?.state ?: "") }; var default by remember { mutableStateOf(existing?.isDefault ?: true) }
    var tried by remember { mutableStateOf(false) }; var looking by remember { mutableStateOf(false) }
    var pinArea by remember { mutableStateOf<String?>(null) }
    var locating by remember { mutableStateOf(false) }; var pendingLocFill by remember { mutableStateOf(false) }
    var locNote by remember { mutableStateOf<String?>(null) }
    val accM = vm.state.collectAsState().value.hereAccuracyM
    val scope = rememberCoroutineScope()
    val locFixer = rememberLocationFixer(vm)
    // Pin this spot as the drop point, so riders can deliver here from wherever I order. Default on for new addresses when GPS is ready.
    var pinHere by remember { mutableStateOf(existing == null && here != null) }
    fun fillFrom(at: com.bucks.app.data.LatLng) {
        pinHere = true
        locating = true
        locNote = null
        scope.launch {
            val g = MapServices.reverseAddress(at)
            val accNote = accM?.let { " (GPS ±${Math.round(it)} m)" }.orEmpty()
            if (g != null) {
                if (g.line1.isNotBlank()) line1 = g.line1.take(150)
                if (g.line2.isNotBlank()) line2 = g.line2.take(150)
                if (g.city.isNotBlank()) city = g.city.take(60)
                if (g.state.isNotBlank()) state = g.state.take(60)
                if (g.pincode.length == 6) pin = g.pincode
                locNote = when {
                    g.line1.isBlank() && g.pincode.isBlank() -> "Pin saved$accNote. Please enter your house/flat number and pincode."
                    g.pincode.isBlank() -> "Address filled$accNote. Please enter your 6-digit pincode."
                    else -> "Address & pincode ${g.pincode} filled$accNote."
                }
            } else {
                locNote = "GPS pin saved$accNote, but street details couldn't load. Please enter your address below."
            }
            locating = false
        }
    }
    LaunchedEffect(here) {
        if (pendingLocFill && here != null) {
            pendingLocFill = false
            fillFrom(here)
        }
    }
    // A full pincode fills the city, state and post-office locality hint (the person can still change them).
    LaunchedEffect(pin) {
        pinArea = null
        if (pin.length == 6 && existing?.pincode != pin) {
            looking = true
            Pincode.lookupDetails(pin)?.let { info ->
                city = info.city
                state = info.state
                pinArea = info.area.takeIf { it.isNotBlank() }
                if (line2.isBlank() && info.area.isNotBlank()) line2 = info.area.take(150)
            }
            looking = false
        }
    }
    val phoneOk = Regex("[6-9][0-9]{9}").matches(phone); val pinOk = Regex("[1-9][0-9]{5}").matches(pin)
    val valid = name.isNotBlank() && phoneOk && pinOk && line1.trim().length >= 3 && line2.trim().length >= 3 && city.isNotBlank() && state.isNotBlank()
    Text(if (existing == null) stringResource(R.string.g7_addr_new) else stringResource(R.string.g7_addr_edit), style = MaterialTheme.typography.titleLarge)
    Spacer(Modifier.height(10.dp))
    OutlinedButton(
        onClick = { if (here != null) fillFrom(here) else { pendingLocFill = true; locFixer.turnOn() } },
        enabled = !locating && !locFixer.busy,
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
    ) {
        Icon(Icons.Rounded.MyLocation, null, Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(stringResource(if (locating || locFixer.busy) R.string.cart_getting_loc else R.string.cart_use_current_loc))
    }
    locNote?.let { Muted(it, Modifier.padding(top = 6.dp)) }
    Label(stringResource(R.string.g7_addr_save_as))
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf("Home", "Work", "Other").forEach { l -> Chip(when (l) { "Home" -> stringResource(R.string.g7_addr_home); "Work" -> stringResource(R.string.g7_addr_work); else -> stringResource(R.string.g7_addr_other) }, selected = label == l) { label = if (label == l) "" else l } } }
    Spacer(Modifier.height(12.dp))
    BucksField(name, { name = it.take(80) }, stringResource(R.string.g7_addr_full_name), stringResource(R.string.g7_addr_full_name_hint))
    if (tried && name.isBlank()) Muted(stringResource(R.string.g7_addr_err_name), Modifier.padding(bottom = 8.dp))
    BucksField(phone, { phone = it.filter { c -> c.isDigit() }.take(10) }, stringResource(R.string.g7_addr_phone), stringResource(R.string.g7_addr_phone_hint), keyboard = KeyboardOptions(keyboardType = KeyboardType.Phone))
    if (tried && !phoneOk) Muted(stringResource(R.string.g7_addr_err_phone), Modifier.padding(bottom = 8.dp))
    BucksField(pin, { pin = it.filter { c -> c.isDigit() }.take(6) }, stringResource(R.string.g7_addr_pincode), stringResource(R.string.g7_addr_pincode_hint), keyboard = KeyboardOptions(keyboardType = KeyboardType.Number))
    if (looking) Muted(stringResource(R.string.g7_addr_looking), Modifier.padding(bottom = 8.dp))
    else if (pinArea != null) Muted("Post office: $pinArea", Modifier.padding(bottom = 8.dp))
    else if (tried && !pinOk) Muted(stringResource(R.string.g7_addr_err_pincode), Modifier.padding(bottom = 8.dp))
    BucksField(line1, { line1 = it.take(150) }, stringResource(R.string.g7_addr_line1), stringResource(R.string.g7_addr_line1_hint))
    if (tried && line1.trim().length < 3) Muted(stringResource(R.string.g7_addr_err_line1), Modifier.padding(bottom = 8.dp))
    BucksField(line2, { line2 = it.take(150) }, stringResource(R.string.g7_addr_line2), stringResource(R.string.g7_addr_line2_hint))
    if (tried && line2.trim().length < 3) Muted("Enter your street, area, or nearby landmark.", Modifier.padding(bottom = 8.dp))
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(Modifier.weight(1f)) {
            BucksField(city, { city = it.take(60) }, stringResource(R.string.g7_addr_city), "")
            if (tried && city.isBlank()) Muted("Enter your city.", Modifier.padding(bottom = 6.dp))
        }
        Column(Modifier.weight(1f)) {
            BucksField(state, { state = it.take(60) }, stringResource(R.string.g7_addr_state), "")
            if (tried && state.isBlank()) Muted("Enter your state.", Modifier.padding(bottom = 6.dp))
        }
    }
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).selectable(default, role = Role.Switch, onClick = { default = !default }), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.cart_save_preferred), Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge); Switch(default, null)
    }
    if (here != null) Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).selectable(pinHere, role = Role.Switch, onClick = { pinHere = !pinHere }), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(if (existing?.pin != null) stringResource(R.string.g7_addr_move_drop) else stringResource(R.string.g7_addr_pin_here), style = MaterialTheme.typography.bodyLarge)
            Muted(if (existing?.pin != null) stringResource(R.string.g7_addr_has_drop) else stringResource(R.string.g7_addr_pin_here_sub))
        }
        Switch(pinHere, null)
    }
    Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        OutlinedButton(onCancel, Modifier.weight(1f).heightIn(min = 48.dp)) { Text(stringResource(R.string.g7_addr_cancel)) }
        Button({ tried = true; if (valid) onSave(AddressRow(existing?.id, label, name.trim(), phone, line1.trim(), line2.trim(), city.trim(), state.trim(), pin, default,
            lat = if (pinHere && here != null) here.lat else existing?.lat, lng = if (pinHere && here != null) here.lng else existing?.lng)) }, Modifier.weight(1f).heightIn(min = 48.dp)) { Text(stringResource(R.string.g7_addr_save)) }
    }
}
