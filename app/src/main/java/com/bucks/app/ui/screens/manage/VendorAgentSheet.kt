package com.bucks.app.ui.screens.manage

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.PageTypes
import com.bucks.app.ui.Speaker
import com.bucks.app.ui.VOICE_LANGS
import com.bucks.app.ui.components.*
import com.bucks.app.ui.rememberVoiceInput
import kotlinx.coroutines.launch

private data class VendorTurn(
    val id: String,
    val mine: Boolean,
    val text: String,
    val status: String = "ok",
    val choices: List<String> = emptyList(),
    val items: List<VendorAgentItem> = emptyList(),
    val actionTool: String? = null,
    val actionArgs: Map<String, String> = emptyMap(),
)

/**
 * Voice & Text Vendor Catalogue Agent for Bucks Studio (free OS STT/TTS + cloud model).
 * Every catalogue edit is staged on Postgres with before/after diff and server-computed risk;
 * nothing modifies prices or stock until the owner taps Apply (and checks the high-risk box if flagged).
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun VendorAgentSheet(
    vm: BucksViewModel,
    listing: ListingRow,
    onOpenOrders: () -> Unit,
    onDismiss: () -> Unit,
    sellsProducts: Boolean = PageTypes.of(listing)?.sellsProducts == true,
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val state by vm.state.collectAsState()
    var lang by remember { mutableStateOf(state.voiceLang) }
    var input by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var applying by remember { mutableStateOf(false) }
    var ackHighRisk by remember { mutableStateOf(false) }
    var statusBanner by remember { mutableStateOf<Pair<String, Boolean>?>(null) }
    var toggledTurns by remember { mutableStateOf<Set<String>>(emptySet()) }
    var summary by remember { mutableStateOf<VendorDailySummary?>(null) }
    var staged by remember { mutableStateOf<VendorStagedDiff?>(null) }
    var turns by remember { mutableStateOf<List<VendorTurn>>(emptyList()) }

    val speaker = remember { Speaker(ctx) }
    DisposableEffect(Unit) { onDispose { speaker.shutdown() } }

    fun loadSummary() {
        scope.launch {
            runCatching { BackendAgent.dailySummary(listing.id) }.onSuccess { summary = it }
        }
    }
    LaunchedEffect(listing.id) { loadSummary() }

    fun submit(raw: String, fromVoice: Boolean = false) {
        val q = raw.trim()
        if (q.isEmpty() || busy) return
        speaker.stop()
        statusBanner = null
        input = ""
        ackHighRisk = false
        turns = (turns + VendorTurn("u-${System.nanoTime()}", true, q)).takeLast(12)
        busy = true
        scope.launch {
            val r = BackendAgent.askVendor(listing.id, q, fromVoice, lang)
            busy = false
            if (r.staged != null) staged = r.staged
            if (r.dailySummary != null) summary = r.dailySummary
            turns = (turns + VendorTurn(
                id = "a-${System.nanoTime()}",
                mine = false,
                text = r.text,
                status = r.status,
                choices = r.choices,
                items = r.items,
                actionTool = r.actionTool,
                actionArgs = r.actionArgs,
            )).takeLast(12)
            if (fromVoice && r.text.isNotBlank()) speaker.say(r.text, lang)
        }
    }

    val (voice, listen) = rememberVoiceInput(
        lang = lang,
        onResult = { heard -> submit(heard, fromVoice = true) },
        onError = { statusBanner = it to true },
    )

    fun dismissSheet() {
        speaker.stop()
        voice.cancel()
        onDismiss()
    }

    val starters = listOf(
        "Today's summary",
        "Show low stock",
        "Increase prices by 5%",
        "Add a new item",
    )

    ModalBottomSheet(onDismissRequest = { dismissSheet() }) {
        Column(
            Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.88f)
                .imePadding()
                .padding(horizontal = Gutter)
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.AutoAwesome, null, tint = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.width(8.dp))
                Column(Modifier.weight(1f)) {
                    Text("Shop Assistant", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    Muted("Speak or type to update prices, stock, or check sales")
                }
                IconButton(onClick = { dismissSheet() }) { Icon(Icons.Rounded.Close, "Close") }
            }

            Row(
                Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                VOICE_LANGS.forEach { (tag, label) ->
                    FilterChip(
                        selected = lang == tag,
                        onClick = { lang = tag },
                        label = { Text(label) },
                    )
                }
            }

            // Inline feedback banner so apply/undo/voice messages are never occluded behind ModalBottomSheet.
            statusBanner?.let { (msg, isError) ->
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(bottom = 8.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(
                            if (isError) MaterialTheme.colorScheme.errorContainer
                            else MaterialTheme.colorScheme.secondaryContainer,
                        )
                        .padding(start = 12.dp, end = 4.dp, top = 6.dp, bottom = 6.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        if (isError) Icons.Rounded.ErrorOutline else Icons.Rounded.CheckCircle,
                        null,
                        modifier = Modifier.size(18.dp),
                        tint = if (isError) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSecondaryContainer,
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(
                        msg,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (isError) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSecondaryContainer,
                        modifier = Modifier.weight(1f),
                    )
                    IconButton(onClick = { statusBanner = null }, modifier = Modifier.sizeIn(minWidth = 40.dp, minHeight = 40.dp)) {
                        Icon(
                            Icons.Rounded.Close,
                            contentDescription = "Dismiss message",
                            modifier = Modifier.size(16.dp),
                            tint = if (isError) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSecondaryContainer,
                        )
                    }
                }
            }

            LazyColumn(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                contentPadding = PaddingValues(bottom = 12.dp),
            ) {
                summary?.lastUndo?.let { undo ->
                    item {
                        BucksCard {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Icon(Icons.Rounded.Refresh, null, tint = MaterialTheme.colorScheme.primary)
                                Column(Modifier.weight(1f)) {
                                    Text("Last change: ${undo.summary}", style = MaterialTheme.typography.labelLarge)
                                    Muted("${undo.itemCount} item(s) · Undo available for 24 hours")
                                }
                                SmallButton("Undo", tonal = true, enabled = !applying) {
                                    speaker.stop()
                                    applying = true
                                    scope.launch {
                                        runCatching { BackendAgent.undoChange(undo.logId) }
                                            .onSuccess { res ->
                                                val baseMsg = "Reverted ${res.restoredCount} item(s)."
                                                val note = res.stockNote?.trim().orEmpty()
                                                statusBanner = (if (note.isNotEmpty()) "$baseMsg $note" else baseMsg) to false
                                                vm.myListings.loadItems(listing.id)
                                                loadSummary()
                                            }
                                            .onFailure { statusBanner = resilienceErr(it, "Couldn't undo right now.") to true }
                                        applying = false
                                    }
                                }
                            }
                        }
                    }
                }

                summary?.let { s ->
                    item {
                        BucksCard {
                            Text("Today's Summary (IST)", style = MaterialTheme.typography.titleSmall)
                            Spacer(Modifier.height(8.dp))
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                SummaryMiniTile(Modifier.weight(1f), "${s.ordersToday}", "Orders")
                                SummaryMiniTile(Modifier.weight(1f), "₹${s.revenueToday}", "Sales")
                                SummaryMiniTile(Modifier.weight(1f), "${s.pendingOrders}", "Waiting")
                            }
                            Spacer(Modifier.height(8.dp))
                            Muted("${s.totalItems} items · ${s.lowStockCount} low stock · ${s.outOfStockCount} out of stock")
                        }
                    }
                }

                staged?.let { st ->
                    item {
                        StagedDiffCard(
                            staged = st,
                            ackHighRisk = ackHighRisk,
                            onAckChange = { ackHighRisk = it },
                            applying = applying,
                            onApply = {
                                speaker.stop()
                                applying = true
                                scope.launch {
                                    runCatching { BackendAgent.applyStaged(st.stagedId, ackHighRisk) }
                                        .onSuccess { res ->
                                            staged = null
                                            ackHighRisk = false
                                            statusBanner = "Updated ${res.appliedCount} item(s). Undo available for 24h." to false
                                            vm.myListings.loadItems(listing.id)
                                            loadSummary()
                                            turns = (turns + VendorTurn("done-${System.nanoTime()}", false, "Applied ${res.appliedCount} item(s). You can undo this from the banner above for 24 hours.")).takeLast(12)
                                        }
                                        .onFailure { statusBanner = resilienceErr(it, "Could not apply changes.") to true }
                                    applying = false
                                }
                            },
                            onDiscard = {
                                speaker.stop()
                                staged = null
                                ackHighRisk = false
                                statusBanner = "Preview discarded." to false
                            },
                        )
                    }
                }

                if (turns.isEmpty()) {
                    item {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            starters.forEach { s ->
                                AssistChip(onClick = { submit(s) }, label = { Text(s) })
                            }
                        }
                    }
                }

                items(turns, key = { it.id }) { t ->
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = if (t.mine) Alignment.End else Alignment.Start,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Box(
                            Modifier
                                .clip(RoundedCornerShape(16.dp))
                                .background(
                                    if (t.mine) MaterialTheme.colorScheme.primary
                                    else MaterialTheme.colorScheme.surfaceContainer,
                                )
                                .padding(horizontal = 12.dp, vertical = 9.dp)
                                .widthIn(max = 310.dp),
                        ) {
                            Text(
                                t.text,
                                color = if (t.mine) MaterialTheme.colorScheme.onPrimary
                                else MaterialTheme.colorScheme.onSurface,
                                style = MaterialTheme.typography.bodyMedium,
                            )
                        }
                        if (t.choices.isNotEmpty()) {
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                t.choices.forEach { ch ->
                                    AssistChip(onClick = { submit(ch) }, label = { Text(ch) })
                                }
                            }
                        }
                        if (t.items.isNotEmpty()) {
                            BucksCard {
                                t.items.take(6).forEach { itRow ->
                                    val meta = buildList {
                                        if (itRow.unit.isNotBlank()) add(itRow.unit)
                                        if (!itRow.inStock) add("Out of stock")
                                        else if (itRow.stock != null) add("Qty ${itRow.stock}")
                                    }.joinToString(" · ")
                                    Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Column(Modifier.weight(1f).padding(end = 8.dp)) {
                                            Text(itRow.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
                                            if (meta.isNotBlank()) {
                                                Text(
                                                    meta,
                                                    style = MaterialTheme.typography.labelSmall,
                                                    color = if (!itRow.inStock) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                                                )
                                            }
                                        }
                                        Text("₹${itRow.price}", fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
                                    }
                                }
                                if (t.items.size > 6) {
                                    Muted("+${t.items.size - 6} more", Modifier.padding(top = 4.dp))
                                }
                            }
                        }
                        if (t.status == "consent") {
                            SmallButton("Open Cloud AI Settings") {
                                dismissSheet()
                                vm.open(com.bucks.app.ui.nav.Routes.AI_CONSENT)
                            }
                        }
                        if (t.actionTool == "vendor_toggle_open") {
                            val targetOnline = t.actionArgs["online"]?.toBooleanStrictOrNull() ?: !listing.online
                            val isLive = listing.status == "LIVE"
                            val alreadyTapped = t.id in toggledTurns
                            if (isLive) {
                                SmallButton(
                                    text = when {
                                        alreadyTapped -> if (targetOnline) "Requested: Open" else "Requested: Closed"
                                        targetOnline -> "Switch shop open"
                                        else -> "Switch shop closed"
                                    },
                                    enabled = !alreadyTapped,
                                ) {
                                    speaker.stop()
                                    toggledTurns = toggledTurns + t.id
                                    vm.myListings.setOnline(listing.id, targetOnline)
                                    statusBanner = (if (targetOnline) "Updating shop status to open…" else "Updating shop status to closed…") to false
                                }
                            } else {
                                Muted("This page must be LIVE before switching it open or closed.")
                            }
                        }
                        if (t.actionTool == "vendor_order_action") {
                            if (sellsProducts) {
                                SmallButton("Open Orders") {
                                    dismissSheet()
                                    onOpenOrders()
                                }
                            } else {
                                Muted("Orders are only enabled for pages that sell products.")
                            }
                        }
                    }
                }

                if (busy) {
                    item {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                            Muted("Checking catalogue…")
                        }
                    }
                }
            }

            if (speaker.speaking) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(vertical = 4.dp)
                        .clip(CircleShape)
                        .background(MaterialTheme.colorScheme.surfaceContainer)
                        .padding(start = 14.dp, end = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.AutoMirrored.Rounded.VolumeUp, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary)
                    Spacer(Modifier.width(8.dp))
                    Text("Reading reply aloud", style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                    TextButton(onClick = { speaker.stop() }, modifier = Modifier.heightIn(min = 48.dp)) {
                        Text("Stop")
                    }
                }
            }

            if (voice.listening) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(vertical = 6.dp)
                        .clip(CircleShape)
                        .background(MaterialTheme.colorScheme.primaryContainer)
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Rounded.Mic, null, tint = MaterialTheme.colorScheme.primary)
                    Spacer(Modifier.width(8.dp))
                    Text(voice.partial.ifBlank { "Listening…" }, modifier = Modifier.weight(1f))
                    TextButton(onClick = { voice.stop() }) { Text("Done") }
                }
            }

            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                OutlinedTextField(
                    value = input,
                    onValueChange = { input = it },
                    modifier = Modifier.weight(1f),
                    placeholder = { Text("Type or speak a shop command") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(onSend = { submit(input) }),
                )
                IconButton(onClick = { speaker.stop(); listen() }) {
                    Icon(
                        if (voice.listening) Icons.Rounded.Stop else Icons.Rounded.Mic,
                        contentDescription = if (voice.listening) "Stop" else "Speak",
                        tint = if (voice.listening) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                    )
                }
                IconButton(onClick = { speaker.stop(); submit(input) }, enabled = input.isNotBlank() && !busy) {
                    Icon(Icons.AutoMirrored.Rounded.Send, contentDescription = "Send")
                }
            }
        }
    }
}

private fun formatExpiry(iso: String): Pair<String, Boolean>? {
    if (iso.isBlank()) return null
    val instant = runCatching { java.time.OffsetDateTime.parse(iso).toInstant() }
        .getOrElse { runCatching { java.time.Instant.parse(iso) }.getOrNull() }
        ?: return null
    val secs = java.time.Duration.between(java.time.Instant.now(), instant).seconds
    if (secs <= 0L) return "Preview expired — please ask again" to true
    val mins = (secs + 59L) / 60L
    return (if (mins == 1L) "Expires in 1 min" else "Expires in $mins min") to false
}

@Composable
private fun SummaryMiniTile(modifier: Modifier, value: String, label: String) {
    Column(
        modifier
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .padding(vertical = 8.dp, horizontal = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(value, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
        Muted(label)
    }
}

@Composable
private fun StagedDiffCard(
    staged: VendorStagedDiff,
    ackHighRisk: Boolean,
    onAckChange: (Boolean) -> Unit,
    applying: Boolean,
    onApply: () -> Unit,
    onDiscard: () -> Unit,
) {
    val isHigh = staged.riskLevel == "HIGH"
    val expiry = remember(staged.stagedId, staged.expiresAt) { formatExpiry(staged.expiresAt) }
    BucksCard {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(
                if (isHigh) Icons.Rounded.Warning else Icons.Rounded.Visibility,
                null,
                tint = if (isHigh) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
            )
            Column(Modifier.weight(1f)) {
                Text("Preview changes (${staged.itemCount})", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                Muted(staged.summary)
                expiry?.let { (label, expired) ->
                    Text(
                        label,
                        style = MaterialTheme.typography.labelSmall,
                        color = if (expired) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        Spacer(Modifier.height(8.dp))
        staged.diffRows.forEach { row ->
            val before = row.before
            val after = row.after
            val beforeP = before?.price
            val afterP = after.price
            val priceChanged = row.op != "INSERT" && beforeP != null && afterP != null && beforeP != afterP
            val pctText = row.priceChangePct?.takeIf { priceChanged }?.let { pct ->
                val rounded = if (pct % 1.0 == 0.0) "${pct.toInt()}" else "%.1f".format(pct)
                val sign = if (pct > 0) "+" else ""
                " ($sign$rounded%)"
            }.orEmpty()
            val priceText = when {
                row.op == "INSERT" -> "₹${afterP ?: 0}"
                priceChanged -> "₹$beforeP → ₹$afterP$pctText"
                else -> "₹${afterP ?: beforeP ?: 0}"
            }
            val changeBits = buildList {
                val beforeMrp = before?.mrp
                val afterMrp = after.mrp
                when {
                    row.op == "INSERT" && afterMrp != null && afterMrp > 0 -> add("MRP ₹$afterMrp")
                    row.op != "INSERT" && beforeMrp != afterMrp -> when {
                        beforeMrp != null && afterMrp == null -> add("MRP ₹$beforeMrp → removed")
                        beforeMrp == null && afterMrp != null -> add("MRP ₹$afterMrp")
                        beforeMrp != null && afterMrp != null -> add("MRP ₹$beforeMrp → ₹$afterMrp")
                    }
                }
                if (row.op == "INSERT") {
                    after.stock?.let { add("Qty $it") }
                } else if (before?.stock != after.stock) {
                    val bStock = before?.stock?.toString() ?: "untracked"
                    val aStock = after.stock?.toString() ?: "untracked"
                    add("Qty $bStock → $aStock")
                }
                val beforeInStock = before?.inStock
                val afterInStock = after.inStock
                if (row.op == "INSERT") {
                    if (afterInStock == false) add("Out of stock")
                } else if (beforeInStock != null && afterInStock != null && beforeInStock != afterInStock) {
                    if (!beforeInStock && afterInStock) add("Out of stock → In stock")
                    else add("In stock → Out of stock")
                } else if (row.op != "INSERT" && beforeInStock == null && afterInStock == false) {
                    add("Out of stock")
                }
            }
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f).padding(end = 8.dp)) {
                    Text(
                        if (row.op == "INSERT") "NEW · ${row.name}" else row.name,
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.Medium,
                    )
                    if (row.unit.isNotBlank()) Muted(row.unit)
                    if (changeBits.isNotEmpty()) {
                        Text(
                            changeBits.joinToString(" · "),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                Text(
                    priceText,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = if (row.highRisk) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface,
                )
            }
        }
        if (isHigh) {
            Spacer(Modifier.height(8.dp))
            Column(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(MaterialTheme.colorScheme.errorContainer)
                    .padding(10.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text("Large change warning", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onErrorContainer)
                if (staged.riskReasons.isEmpty()) {
                    Text("• This update was flagged as high risk. Please review each row carefully.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onErrorContainer)
                } else {
                    staged.riskReasons.forEach { reason ->
                        Text("• $reason", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onErrorContainer)
                    }
                }
            }
            Row(
                Modifier.fillMaxWidth().padding(top = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Checkbox(checked = ackHighRisk, onCheckedChange = onAckChange)
                Text("I reviewed these large changes", style = MaterialTheme.typography.bodySmall)
            }
        }
        Row(
            Modifier.fillMaxWidth().padding(top = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            SmallButton(
                text = if (applying) "Applying…" else "Apply changes",
                enabled = !applying && (!isHigh || ackHighRisk),
                onClick = onApply,
            )
            SmallButton(text = "Discard", tonal = true, enabled = !applying, onClick = onDiscard)
        }
    }
}
