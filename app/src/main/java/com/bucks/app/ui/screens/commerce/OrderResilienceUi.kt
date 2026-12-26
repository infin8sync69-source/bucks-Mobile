package com.bucks.app.ui.screens.commerce

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.bucks.app.data.CloudOrderRow
import com.bucks.app.data.DeliverySupply
import com.bucks.app.data.ItemChangeOffer
import com.bucks.app.data.TeamAdmin
import com.bucks.app.ui.components.*
import com.bucks.app.ui.theme.status

/** Plain-language 4-step visual progress strip (Icon + Color + Text for low-tech accessibility). */
@Composable
fun OrderStepStrip(status: String, mode: String, modifier: Modifier = Modifier) {
    val st = MaterialTheme.status
    val failed = status in setOf("REJECTED", "CANCELLED", "DELIVERY_FAILED")
    val steps = listOf(
        Triple(Icons.Rounded.ReceiptLong, "1 Ordered", status in setOf("PLACED", "FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP", "SHIPPED", "DELIVERED")),
        Triple(Icons.Rounded.CheckCircle, "2 Confirmed", status in setOf("ACCEPTED", "READY", "PICKED_UP", "SHIPPED", "DELIVERED")),
        Triple(if (mode == "PICKUP") Icons.Rounded.Storefront else Icons.Rounded.TwoWheeler, if (mode == "PICKUP") "3 Ready" else if (mode == "SHIP") "3 Shipped" else "3 On way", status in setOf("READY", "PICKED_UP", "SHIPPED", "DELIVERED")),
        Triple(Icons.Rounded.DoneAll, "4 Done", status == "DELIVERED")
    )
    val activeIdx = when (status) {
        "PLACED", "FINDING_RIDER" -> 0
        "ACCEPTED" -> 1
        "READY", "PICKED_UP", "SHIPPED" -> 2
        "DELIVERED" -> 3
        else -> -1
    }
    Row(
        modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(MaterialTheme.colorScheme.surfaceContainerLow).padding(vertical = 12.dp, horizontal = 8.dp),
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        steps.forEachIndexed { idx, (icon, label, reached) ->
            val current = idx == activeIdx
            val tint = when {
                failed -> st.bad.copy(alpha = 0.7f)
                current -> MaterialTheme.colorScheme.primary
                reached -> st.good
                else -> MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.45f)
            }
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.size(34.dp).clip(CircleShape).background(tint.copy(alpha = if (current || reached) 0.16f else 0.08f)), contentAlignment = Alignment.Center) {
                    Icon(icon, null, Modifier.size(18.dp), tint = tint)
                }
                Text(label, style = MaterialTheme.typography.labelSmall.copy(fontWeight = if (current) FontWeight.ExtraBold else FontWeight.Medium), color = tint, textAlign = TextAlign.Center, maxLines = 1, modifier = Modifier.padding(top = 4.dp))
            }
        }
    }
}

/** Live supply banner for shops so they see nearby bikes/autos before accepting. */
@Composable
fun DeliverySupplyBanner(supply: DeliverySupply?, modifier: Modifier = Modifier) {
    if (supply == null) return
    val st = MaterialTheme.status
    val hasAny = supply.total > 0
    val bg = if (hasAny) st.goodTint else st.warnTint
    val fg = if (hasAny) st.good else st.warn
    val icon = if (hasAny) Icons.Rounded.TwoWheeler else Icons.Rounded.WarningAmber
    val text = if (hasAny) {
        val parts = listOfNotNull(
            supply.onlineBikes.takeIf { it > 0 }?.let { "$it bike${if (it == 1) "" else "s"}" },
            supply.onlineAutos.takeIf { it > 0 }?.let { "$it auto${if (it == 1) "" else "s"}" }
        ).joinToString(" · ")
        "$parts online nearby" + (supply.nearestKm?.let { " ($it km)" } ?: "")
    } else {
        "No riders online nearby — deliver yourself or ask customer to pick up."
    }
    Row(
        modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(bg).padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(icon, null, Modifier.size(20.dp), tint = fg)
        Text(text, style = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.SemiBold), color = fg, modifier = Modifier.padding(start = 8.dp))
    }
}

/** Prominent landmark/gate note card shared between customer, shop, and delivery driver/provider. */
@Composable
fun LocationNoteCard(note: String, canEdit: Boolean = true, onEdit: () -> Unit, modifier: Modifier = Modifier) {
    BucksCard(modifier) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(Icons.Rounded.Signpost, null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.primary)
            Column(Modifier.weight(1f).padding(start = 10.dp)) {
                Text("Landmark / Gate directions", style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold))
                Text(if (note.isNotBlank()) note else "Add gate colour, floor, or nearby landmark so the driver finds you easily.",
                    style = MaterialTheme.typography.bodyMedium, color = if (note.isNotBlank()) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 2.dp))
            }
            if (canEdit) TextButton(onEdit, modifier = Modifier.heightIn(min = 48.dp)) { Text(if (note.isNotBlank()) "Edit" else "Add") }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LocationNoteSheet(initial: String, busy: Boolean, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    var text by remember(initial) { mutableStateOf(initial) }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 28.dp)) {
            Text("Confirm exact location", style = MaterialTheme.typography.titleLarge)
            Muted("Write a landmark, gate colour, floor, or call hint. Shared live with the shop and rider.", Modifier.padding(top = 4.dp, bottom = 12.dp))
            BucksField(text, { text = it.take(260) }, "Landmark / gate note", "e.g. Blue gate opposite temple, 2nd floor", singleLine = false, minLines = 3)
            Button({ onSave(text.trim()) }, Modifier.fillMaxWidth().padding(top = 14.dp).heightIn(min = 52.dp), enabled = !busy) {
                Text(if (busy) "Saving…" else "Save directions")
            }
        }
    }
}

/** Private 4-digit delivery PIN shown ONLY to the buyer for shop self-delivery handover. */
@Composable
fun SelfDeliveryPinCard(pin: String, modifier: Modifier = Modifier) {
    BucksCard(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Pin, null, Modifier.size(28.dp), tint = MaterialTheme.colorScheme.primary)
            Column(Modifier.weight(1f).padding(start = 12.dp)) {
                Text("Your delivery PIN", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold))
                Muted("Read this code only when the shop hands over your order.")
            }
            Box(Modifier.clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.primaryContainer).padding(horizontal = 14.dp, vertical = 8.dp)) {
                Text(pin, style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.ExtraBold, letterSpacing = 4.sp), color = MaterialTheme.colorScheme.onPrimaryContainer)
            }
        }
    }
}

/** Context-smart Accept sheet: shows the 2 most relevant options first, tucking rare choices behind "More options". */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SmartAcceptSheet(supply: DeliverySupply?, busy: Boolean, onDismiss: () -> Unit, onChoice: (String) -> Unit, onReject: () -> Unit) {
    val noRiders = supply != null && supply.total == 0
    var showMore by remember(noRiders) { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("How do you want to deliver?", style = MaterialTheme.typography.titleLarge)
            DeliverySupplyBanner(supply)
            if (noRiders) {
                BigChoiceRow(Icons.Rounded.DeliveryDining, "I'll deliver myself", "No riders nearby right now. Ask customer for their 4-digit PIN at handover.", recommended = true, enabled = !busy) { onChoice("SELF_DELIVERY") }
                BigChoiceRow(Icons.Rounded.Storefront, "Ask customer to pick up (₹0 fee)", "Customer can switch to Self-pickup free or cancel with no penalty.", enabled = !busy) { onChoice("OFFER_PICKUP") }
            } else {
                BigChoiceRow(Icons.Rounded.HourglassTop, "Find a rider first (Best for food)", "We ring riders before you start cooking. Once one accepts, your phone rings.", recommended = true, enabled = !busy) { onChoice("FIND_RIDER_FIRST") }
                BigChoiceRow(Icons.Rounded.DeliveryDining, "I'll deliver myself", "No fleet bike needed. Ask the customer for their 4-digit PIN at the door.", enabled = !busy) { onChoice("SELF_DELIVERY") }
            }
            TextButton({ showMore = !showMore }, Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(if (showMore) "Hide extra options" else "More delivery options")
                Icon(if (showMore) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null)
            }
            if (showMore) {
                if (noRiders) {
                    BigChoiceRow(Icons.Rounded.HourglassTop, "Wait & find a rider first", "Hold cooking until a rider comes online and accepts.", enabled = !busy) { onChoice("FIND_RIDER_FIRST") }
                    BigChoiceRow(Icons.Rounded.TwoWheeler, "Accept & keep ringing riders", "Start preparing now while we keep ringing nearby riders.", enabled = !busy) { onChoice("AUTO_DELIVERY") }
                } else {
                    BigChoiceRow(Icons.Rounded.TwoWheeler, "Accept & find rider now", "Start preparing immediately while riders are rung.", enabled = !busy) { onChoice("AUTO_DELIVERY") }
                    BigChoiceRow(Icons.Rounded.Storefront, "Ask customer to pick up (₹0 fee)", "Customer can switch to Self-pickup free or cancel with no penalty.", enabled = !busy) { onChoice("OFFER_PICKUP") }
                }
            }
            TextButton(onReject, Modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = !busy) {
                Icon(Icons.Rounded.Close, null, tint = MaterialTheme.colorScheme.error)
                Text("  Reject order", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.titleSmall)
            }
        }
    }
}

@Composable
private fun BigChoiceRow(icon: ImageVector, title: String, subtitle: String, recommended: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
            .border(if (recommended) 2.dp else 1.dp, if (recommended) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline, RoundedCornerShape(16.dp))
            .background(if (recommended) MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.25f) else MaterialTheme.colorScheme.surface)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(14.dp).heightIn(min = 56.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(icon, null, Modifier.size(26.dp), tint = MaterialTheme.colorScheme.primary)
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold))
            Muted(subtitle)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** Assign an order to any owner or admin on the shop's team. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AssignAdminSheet(admins: List<TeamAdmin>, currentId: String?, busy: Boolean, onDismiss: () -> Unit, onAssign: (TeamAdmin) -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Assign admin to handle", style = MaterialTheme.typography.titleLarge)
            Muted("We send them a loud alert so this order doesn't get missed.", Modifier.padding(bottom = 6.dp))
            if (admins.isEmpty()) Muted("No other owners or admins on this shop yet. Add one under Team.")
            admins.forEach { a ->
                val selected = a.profileId == currentId
                Row(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
                        .border(1.dp, if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline, RoundedCornerShape(14.dp))
                        .clickable(enabled = !busy) { onAssign(a) }
                        .padding(horizontal = 14.dp, vertical = 12.dp).heightIn(min = 52.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Avatar(initials(a.name), size = 38)
                    Column(Modifier.weight(1f).padding(start = 12.dp)) {
                        Text(a.name, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold))
                        Muted(if (a.role == "OWNER") "Owner" else "Admin")
                    }
                    if (selected) PillGood("Assigned") else Icon(Icons.Rounded.NotificationsActive, null, tint = MaterialTheme.colorScheme.primary)
                }
            }
        }
    }
}

/** Shop flags unavailable items so the buyer can confirm the reduced total or cancel free. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun UnavailableItemsSheet(o: CloudOrderRow, busy: Boolean, onDismiss: () -> Unit, onSend: (List<String>, String) -> Unit) {
    val picked = remember { mutableStateMapOf<String, Boolean>() }
    var note by remember { mutableStateOf("") }
    val ids = o.lines.filter { picked[it.itemId] == true && it.itemId.isNotBlank() }.map { it.itemId }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 28.dp)) {
            Text("Item not available?", style = MaterialTheme.typography.titleLarge)
            Muted("Tick what's out of stock. The customer gets a choice to continue with the lower bill or cancel free.", Modifier.padding(top = 4.dp, bottom = 10.dp))
            o.lines.forEach { ln ->
                val checked = picked[ln.itemId] == true
                Row(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable { picked[ln.itemId] = !checked }.padding(vertical = 8.dp).heightIn(min = 48.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Checkbox(checked, { picked[ln.itemId] = it })
                    Text("${ln.qty} × ${ln.name}", Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                    Text(rupees(ln.price * ln.qty), style = MaterialTheme.typography.titleSmall)
                }
            }
            BucksField(note, { note = it.take(200) }, "Short note (optional)", "e.g. Back in stock tomorrow morning")
            Button({ onSend(ids, note.trim()) }, Modifier.fillMaxWidth().padding(top = 12.dp).heightIn(min = 52.dp), enabled = ids.isNotEmpty() && !busy) {
                Text(if (busy) "Sending…" else "Send update to customer")
            }
        }
    }
}

/** Shop enters the customer's private 4-digit PIN to complete self-delivery. */
@Composable
fun SelfDeliveryPinDialog(busy: Boolean, onDismiss: () -> Unit, onSubmit: (String) -> Unit) {
    var pin by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Enter customer PIN") },
        text = {
            Column {
                Muted("Ask the customer for the 4-digit code on their order screen.")
                OutlinedTextField(
                    pin, { v -> pin = v.filter { it.isDigit() }.take(4) },
                    modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
                    placeholder = { Text("1234") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword)
                )
            }
        },
        confirmButton = { Button({ onSubmit(pin) }, Modifier.heightIn(min = 48.dp), enabled = pin.length == 4 && !busy) { Text(if (busy) "Checking…" else "Complete delivery") } },
        dismissButton = { TextButton(onDismiss, Modifier.heightIn(min = 48.dp)) { Text("Cancel") } }
    )
}

/** Buyer action card when the shop asked them to pick up (₹0 delivery fee). */
@Composable
fun PickupOfferBanner(busy: Boolean, onAccept: () -> Unit, onDecline: () -> Unit, modifier: Modifier = Modifier) {
    BucksCard(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Storefront, null, Modifier.size(26.dp), tint = MaterialTheme.status.warn)
            Column(Modifier.padding(start = 10.dp)) {
                Text("No rider nearby — can you pick up?", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold))
                Muted("Switch to Self-pickup with ₹0 delivery fee, or cancel free.")
            }
        }
        Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onAccept, Modifier.weight(1.3f).heightIn(min = 52.dp), enabled = !busy) { Text("Pick up (₹0)") }
            OutlinedButton(onDecline, Modifier.weight(1f).heightIn(min = 52.dp), enabled = !busy) { Text("Cancel free") }
        }
    }
}

/** Buyer action card when the shop flagged unavailable items. */
@Composable
fun ItemChangeBanner(offer: ItemChangeOffer, busy: Boolean, onAccept: () -> Unit, onCancel: () -> Unit, modifier: Modifier = Modifier) {
    BucksCard(modifier) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(Icons.Rounded.Inventory2, null, Modifier.size(24.dp), tint = MaterialTheme.status.warn)
            Column(Modifier.padding(start = 10.dp)) {
                Text("Item out of stock", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold))
                Text("Unavailable: ${offer.removedNames.joinToString(", ")}", style = MaterialTheme.typography.bodyMedium)
                if (offer.note.isNotBlank()) Muted(offer.note, Modifier.padding(top = 2.dp))
                if (offer.keptCount > 0) Muted("New total for remaining items: ${rupees(offer.newSubtotal)}", Modifier.padding(top = 4.dp))
            }
        }
        Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (offer.keptCount > 0) Button(onAccept, Modifier.weight(1.3f).heightIn(min = 52.dp), enabled = !busy) { Text("Accept ${rupees(offer.newSubtotal)}") }
            OutlinedButton(onCancel, Modifier.weight(1f).heightIn(min = 52.dp), enabled = !busy) { Text("Cancel free") }
        }
    }
}

/** Buyer escape hatch when waiting too long, no rider found, or shipping overdue. */
@Composable
fun BuyerEscapePanel(canBoost: Boolean, canPickup: Boolean, boostTotal: Int, busy: Boolean, onBoost: (Int) -> Unit, onPickup: () -> Unit, onCancel: () -> Unit, modifier: Modifier = Modifier) {
    BucksCard(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.SupportAgent, null, Modifier.size(24.dp), tint = MaterialTheme.status.warn)
            Column(Modifier.padding(start = 10.dp)) {
                Text("Waiting longer than expected?", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold))
                Muted(if (canBoost) "Add a quick tip to attract riders, switch to Pickup, or cancel free." else "You can switch to Pickup or cancel free right now.")
            }
        }
        if (canBoost) Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(10, 20, 30).forEach { amt ->
                FilledTonalButton({ onBoost(amt) }, Modifier.weight(1f).heightIn(min = 48.dp), enabled = !busy && boostTotal + amt <= 150) { Text("+₹$amt") }
            }
        }
        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (canPickup) Button(onPickup, Modifier.weight(1.2f).heightIn(min = 52.dp), enabled = !busy) { Text("Pickup (₹0)") }
            OutlinedButton(onCancel, Modifier.weight(1f).heightIn(min = 52.dp), enabled = !busy) { Text("Cancel free", color = MaterialTheme.colorScheme.error) }
        }
    }
}

private val ISSUE_OPTIONS = listOf(
    "PAYMENT_ISSUE" to "Payment issue",
    "DELIVERY_FAILED" to "Delivery problem",
    "LATE_SHIPMENT" to "Shipping late",
    "ITEM_UNAVAILABLE" to "Item missing / wrong"
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReportIssueSheet(busy: Boolean, onDismiss: () -> Unit, onSubmit: (String, String) -> Unit) {
    var issue by remember { mutableStateOf("PAYMENT_ISSUE") }
    var note by remember { mutableStateOf("") }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Report an issue", style = MaterialTheme.typography.titleLarge)
            Muted("We notify the other side straight away and flag this order.")
            ISSUE_OPTIONS.forEach { (code, label) ->
                Row(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                        .border(1.dp, if (issue == code) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline, RoundedCornerShape(12.dp))
                        .clickable { issue = code }.padding(horizontal = 12.dp, vertical = 10.dp).heightIn(min = 48.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    RadioButton(issue == code, { issue = code })
                    Text(label, style = MaterialTheme.typography.bodyLarge)
                }
            }
            BucksField(note, { note = it.take(300) }, "Tell us briefly (optional)", "What happened?")
            Button({ onSubmit(issue, note.trim()) }, Modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = !busy) {
                Text(if (busy) "Sending…" else "Send report")
            }
        }
    }
}

/** Displays active order issue banner so both sides see it clearly. */
@Composable
fun IssueFlagBanner(issueFlag: String?, issueNote: String, modifier: Modifier = Modifier) {
    if (issueFlag.isNullOrBlank()) return
    val st = MaterialTheme.status
    val title = when (issueFlag) {
        "PAYMENT_ISSUE" -> "Payment issue reported"
        "DELIVERY_FAILED" -> "Delivery attempt failed"
        "LATE_SHIPMENT" -> "Shipping overdue (> 48h)"
        "ITEM_UNAVAILABLE" -> "Item unavailable"
        "SHOP_NO_RESPONSE" -> "Shop did not respond in time"
        else -> "Order needs attention"
    }
    Row(
        modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(st.badTint).padding(12.dp),
        verticalAlignment = Alignment.Top
    ) {
        Icon(Icons.Rounded.ErrorOutline, null, Modifier.size(20.dp), tint = st.bad)
        Column(Modifier.padding(start = 8.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold), color = st.bad)
            if (issueNote.isNotBlank()) Text(issueNote, style = MaterialTheme.typography.bodySmall, color = st.bad)
        }
    }
}
