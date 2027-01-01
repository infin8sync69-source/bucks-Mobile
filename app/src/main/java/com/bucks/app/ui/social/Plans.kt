package com.bucks.app.ui.social

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Event
import androidx.compose.material.icons.rounded.LocalTaxi
import androidx.compose.material.icons.rounded.Storefront
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.CardRef
import com.bucks.app.data.Geo
import com.bucks.app.data.LatLng
import com.bucks.app.data.MessageRow
import com.bucks.app.data.PlanDraftOption
import com.bucks.app.data.PlanFocus
import com.bucks.app.data.PlanOption
import com.bucks.app.data.PlanProblem
import com.bucks.app.data.PlanReminders
import com.bucks.app.data.PlanRules
import com.bucks.app.data.PlanView
import com.bucks.app.data.SearchHit
import com.bucks.app.data.SocialWave
import com.bucks.app.data.Str
import com.bucks.app.data.VehicleKind
import com.bucks.app.data.cancelPlan
import com.bucks.app.data.createPlan
import com.bucks.app.data.friendlyError
import com.bucks.app.data.listingPoint
import com.bucks.app.data.livePlans
import com.bucks.app.data.planView
import com.bucks.app.data.replyPlan
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.BucksField
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.PrimaryButton
import com.bucks.app.ui.components.SecondaryButton
import com.bucks.app.ui.nav.Routes
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.util.Calendar

/*
 * Social wave 1, Brief 3: Plans in a chat (docs/SOCIAL_WAVE.md). The data and rules are in data/Plans.kt; this file is the chat's
 * plan store, the plan card, the sheet that makes one, the screen a plan link opens, and "Book auto there". The chat screen
 * (CloudChatScreen) only hooks these in. Same screens and words as iOS's Screens/Social/Plans.swift.
 */

/** The plans of one chat, loaded with plan_view as their card messages arrive and kept fresh by realtime. */
class PlanStore(private val scope: CoroutineScope, private val ctx: Context) {
    val plans = mutableStateMapOf<String, PlanView>()
    /** Plans I can't see (any more): left the chat, its message removed, a block. The card says "No longer available". */
    val gone = mutableStateMapOf<String, Boolean>()
    val busy = mutableStateMapOf<String, Boolean>()
    private val known = HashSet<String>()

    fun has(id: String) = id.lowercase() in known
    fun want(ids: Collection<String>) { ids.map { it.lowercase() }.filter { known.add(it) }.forEach(::load) }

    /** Loads a plan again, and puts its reminder where the plan now says (or takes it away). A failed call changes nothing. */
    fun load(id: String) {
        scope.launch {
            runCatching { Backend.planView(id) }.onSuccess { p ->
                if (p == null) { plans.remove(id); gone[id] = true; PlanReminders.cancel(ctx, id) }
                else { plans[id] = p; gone.remove(id); PlanReminders.sync(ctx, p) }
            }
        }
    }

    fun reply(vm: BucksViewModel, id: String, choice: Int) {
        if (busy[id] == true) return
        busy[id] = true
        scope.launch {
            runCatching { Backend.replyPlan(id, choice) }.onFailure { vm.toast(friendlyError(it)) }
            busy.remove(id); load(id)
        }
    }

    fun cancel(vm: BucksViewModel, id: String) {
        if (busy[id] == true) return
        busy[id] = true
        scope.launch {
            runCatching { Backend.cancelPlan(id) }.onSuccess { vm.toast(Str.get(R.string.plan_cancelled_toast)) }.onFailure { vm.toast(friendlyError(it)) }
            busy.remove(id); load(id)
        }
    }
}

/** The plan ids the chat's messages point at. */
fun planIdsIn(msgs: List<MessageRow>): List<String> = msgs.filter { it.deletedAt == null }.mapNotNull { CardRef.of(it.card)?.takeIf { r -> r.kind == "plan" }?.id }

/**
 * The plans of the chat [conversationId]: loads each plan card's plan, and listens to chat_plans and chat_plan_replies while the chat
 * is open. A change to a plan this chat doesn't show (or a DELETE, which carries only ids) is ignored or only reloads that plan.
 */
@Composable
fun rememberChatPlans(conversationId: String, msgs: List<MessageRow>): PlanStore {
    val scope = rememberCoroutineScope(); val ctx = LocalContext.current.applicationContext
    val store = remember(conversationId) { PlanStore(scope, ctx) }
    val on = SocialWave.plans
    LaunchedEffect(store, msgs, on) { if (on) store.want(planIdsIn(msgs)) }
    DisposableEffect(conversationId, on) {
        if (!on) return@DisposableEffect onDispose { }
        val (channels, flow) = Backend.livePlans(conversationId)
        val job = scope.launch { runCatching { flow.collect { id -> if (id.isNotBlank() && store.has(id)) store.load(id.lowercase()) } } }
        onDispose { job.cancel(); channels.forEach { Backend.releaseChannel(it) } }
    }
    return store
}

/** The message to bring into view when a plan link or reminder opened this chat: taken once, when that plan's message is loaded. */
fun planFocusTarget(conversationId: String, msgs: List<MessageRow>): String? {
    val p = PlanFocus.pending ?: return null
    if (p.first != conversationId) return null
    val m = msgs.firstOrNull { it.deletedAt == null && CardRef.of(it.card)?.let { r -> r.kind == "plan" && r.id == p.second } == true } ?: return null
    PlanFocus.take(conversationId)
    return m.id
}

/** "Plan" in the composer's attach menu: direct and group chats, while chat_plans_on is 1. */
@Composable
fun PlanMenuItem(kind: String, onClick: () -> Unit) {
    if (!SocialWave.plans || !PlanRules.canPlan(kind)) return
    DropdownMenuItem({ Text(stringResource(R.string.plan_attach)) }, onClick, leadingIcon = { Icon(Icons.Rounded.Event, null) })
}

// ---------- the card ----------

/**
 * A plan in its chat, from plan_view: the title, each option with its time and how many picked it (a count, never who), my pick,
 * "Can't", and Cancel for the person who made it. Tapping the title lights the card up ([onFocus]); it never opens the chat again.
 * Shown while chat_plans_on is 1; at 0 the chat shows the read-only card from resolve_cards instead.
 */
@Composable
fun PlanCard(vm: BucksViewModel, store: PlanStore, planId: String, fg: Color, onFocus: () -> Unit) {
    val plan = store.plans[planId]; val gone = store.gone[planId] == true
    val zone = remember { ZoneId.systemDefault() }
    val scope = rememberCoroutineScope()
    var confirmCancel by remember { mutableStateOf(false) }
    val busy = store.busy[planId] == true
    Column(Modifier.widthIn(min = 220.dp, max = 280.dp).clip(RoundedCornerShape(14.dp)).background(fg.copy(alpha = .10f)).padding(horizontal = 12.dp, vertical = 10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Event, null, tint = fg.copy(alpha = .75f), modifier = Modifier.size(14.dp))
            Text("  " + stringResource(R.string.plan_label), style = MaterialTheme.typography.labelSmall, color = fg.copy(alpha = .75f))
            if (plan?.cancelled == true && !gone) Box(Modifier.padding(start = 8.dp).clip(CircleShape).background(fg.copy(alpha = .16f)).padding(horizontal = 8.dp, vertical = 2.dp)) {
                Text(stringResource(R.string.plan_cancelled), style = MaterialTheme.typography.labelSmall, color = fg)
            }
        }
        when {
            gone -> Text(stringResource(R.string.plan_unavailable), style = MaterialTheme.typography.titleSmall, color = fg.copy(alpha = .8f), modifier = Modifier.padding(top = 4.dp))
            plan == null -> Text("…", style = MaterialTheme.typography.titleSmall, color = fg, modifier = Modifier.padding(top = 4.dp))
            else -> {
                val open = !plan.cancelled
                Text(plan.title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = fg, maxLines = 3, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 4.dp, bottom = 6.dp).clickable(onClick = onFocus))
                val counts = plan.counts
                plan.options.forEachIndexed { i, o ->
                    val mine = plan.myChoice == i
                    Column(Modifier.fillMaxWidth().padding(vertical = 3.dp).clip(RoundedCornerShape(10.dp)).background(fg.copy(alpha = if (mine) .22f else .06f))
                        .semantics { selected = mine }
                        .clickable(enabled = open && !busy, role = Role.RadioButton) { store.reply(vm, planId, i) }
                        .padding(horizontal = 10.dp, vertical = 8.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            if (o.listingId != null) Icon(Icons.Rounded.Storefront, null, tint = fg.copy(alpha = .8f), modifier = Modifier.size(14.dp).padding(end = 2.dp))
                            Text(o.place, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = fg.copy(alpha = if (open) 1f else .7f), maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            if (mine) Icon(Icons.Rounded.CheckCircle, stringResource(R.string.plan_your_pick), tint = fg, modifier = Modifier.size(18.dp))
                        }
                        o.instant?.let { Text(PlanRules.whenText(it, zone), style = MaterialTheme.typography.bodySmall, color = fg.copy(alpha = .8f)) }
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(listOfNotNull(stringResource(R.string.plan_picked_n, counts.getOrElse(i) { 0 }), if (mine) stringResource(R.string.plan_your_pick) else null).joinToString(" · "),
                                style = MaterialTheme.typography.labelSmall, color = fg.copy(alpha = .75f))
                            if (open) Row(Modifier.clip(CircleShape).clickable(role = Role.Button) { bookAutoThere(vm, scope, o) }.padding(horizontal = 6.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.LocalTaxi, null, tint = fg, modifier = Modifier.size(14.dp))
                                Text(" " + stringResource(R.string.plan_book_auto), style = MaterialTheme.typography.labelMedium, color = fg, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }
                if (open) Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                    val cant = plan.myChoice == -1
                    Text(stringResource(if (cant) R.string.plan_cant_mine else R.string.plan_cant), style = MaterialTheme.typography.labelLarge, color = fg,
                        fontWeight = if (cant) FontWeight.Bold else FontWeight.Normal,
                        modifier = Modifier.clip(CircleShape).background(if (cant) fg.copy(alpha = .18f) else Color.Transparent).semantics { selected = cant }
                            .clickable(enabled = !busy, role = Role.Button) { store.reply(vm, planId, -1) }.padding(horizontal = 10.dp, vertical = 6.dp))
                    if (plan.createdBy == vm.social.me?.id) Text(stringResource(R.string.plan_cancel), style = MaterialTheme.typography.labelLarge, color = fg,
                        modifier = Modifier.clip(CircleShape).clickable(enabled = !busy, role = Role.Button) { confirmCancel = true }.padding(horizontal = 10.dp, vertical = 6.dp))
                }
            }
        }
    }
    if (confirmCancel) AlertDialog(onDismissRequest = { confirmCancel = false },
        title = { Text(stringResource(R.string.plan_cancel_q)) }, text = { Text(stringResource(R.string.plan_cancel_body)) },
        confirmButton = { TextButton({ confirmCancel = false; store.cancel(vm, planId) }) { Text(stringResource(R.string.plan_cancel), color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton({ confirmCancel = false }) { Text(stringResource(R.string.plan_keep)) } })
}

// ---------- Book auto there ----------

/** A destination for the ride screen to start from, taken once (DestinationScreen reads it as its search text). */
object PlanRide {
    private var query: String? = null
    fun take(): String? { val q = query; query = null; return q }
    internal fun offer(q: String) { query = q }
}

/**
 * "Book auto there": only fills in the ride screen's destination for me. With the place's position (the option's, or the Bucks page's
 * own stored one) it opens Choose ride on it; otherwise the destination search with the place's name typed in. The person still
 * chooses, confirms the pick-up and taps to book: nothing is requested here.
 */
fun bookAutoThere(vm: BucksViewModel, scope: CoroutineScope, o: PlanOption) {
    scope.launch {
        val at = if (o.lat != null && o.lng != null) LatLng(o.lat, o.lng) else o.listingId?.let { runCatching { Backend.listingPoint(it) }.getOrNull() }
        vm.setRideKind(VehicleKind.AUTO); vm.startRide()
        if (at != null) { vm.chooseDestPlace(o.place, at); vm.open(Routes.CHOOSE_RIDE) }
        else { PlanRide.offer(o.place); vm.open(Routes.DESTINATION) }
    }
}

// ---------- making a plan ----------

@Composable private fun problemText(p: PlanProblem) = stringResource(when (p) {
    PlanProblem.TITLE -> R.string.plan_err_title; PlanProblem.OPTION_COUNT -> R.string.plan_err_count
    PlanProblem.PLACE -> R.string.plan_err_place; PlanProblem.TIME -> R.string.plan_err_time })

/**
 * The sheet behind "Plan": a title and one to three options, each a place (typed, or a Bucks page from search_listings) and a date
 * and time still to come. It never reads where the phone is: a page brings its own stored position, a typed place none. create_plan
 * posts the card; [onCreated] lets the chat pick the message up at once.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlanSheet(vm: BucksViewModel, conversationId: String, onDismiss: () -> Unit, onCreated: () -> Unit) {
    val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val zone = remember { ZoneId.systemDefault() }
    var title by remember { mutableStateOf("") }
    val options = remember { mutableStateListOf(PlanDraftOption()) }
    var problem by remember { mutableStateOf<PlanProblem?>(null) }
    var sending by remember { mutableStateOf(false) }
    var searchFor by remember { mutableStateOf<Int?>(null) }

    fun pickTime(i: Int) {
        val now = System.currentTimeMillis()
        val start = options[i].at?.toEpochMilli() ?: (now + 3_600_000L)
        val cal = Calendar.getInstance().apply { timeInMillis = start }
        DatePickerDialog(ctx, { _, y, m, d ->
            val picked = Calendar.getInstance().apply { timeInMillis = start; set(y, m, d) }
            TimePickerDialog(ctx, { _, h, min ->
                picked.set(Calendar.HOUR_OF_DAY, h); picked.set(Calendar.MINUTE, min); picked.set(Calendar.SECOND, 0); picked.set(Calendar.MILLISECOND, 0)
                if (i < options.size) { options[i] = options[i].copy(at = Instant.ofEpochMilli(picked.timeInMillis)); problem = null }
            }, cal.get(Calendar.HOUR_OF_DAY), cal.get(Calendar.MINUTE), false).show()
        }, cal.get(Calendar.YEAR), cal.get(Calendar.MONTH), cal.get(Calendar.DAY_OF_MONTH)).apply {
            datePicker.minDate = now - 1000
            datePicker.maxDate = now + 364L * 86_400_000L
        }.show()
    }

    fun submit() {
        if (sending) return
        PlanRules.problem(title, options, Instant.now())?.let { problem = it; return }
        val opts = options.map { it.toOption() }
        sending = true
        scope.launch {
            runCatching { Backend.createPlan(conversationId, title, opts, PlanRules.fallback(opts, zone)) }
                .onSuccess { com.bucks.app.data.Analytics.log(com.bucks.app.data.Analytics.MESSAGE_SENT, "card" to "plan"); onCreated(); onDismiss() }
                .onFailure { vm.toast(friendlyError(it)) }
            sending = false
        }
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheet) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 16.dp)) {
            Text(stringResource(R.string.plan_new), style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(bottom = 12.dp))
            BucksField(title, { title = it.take(PlanRules.TITLE_MAX); problem = null }, placeholder = stringResource(R.string.plan_title_hint))
            options.forEachIndexed { i, o ->
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.plan_option_n, i + 1), style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                    if (options.size > 1) IconButton({ options.removeAt(i); if (searchFor == i) searchFor = null; problem = null }) { Icon(Icons.Rounded.Close, stringResource(R.string.plan_remove_option)) }
                }
                if (o.listingId != null) {
                    Row(Modifier.fillMaxWidth().padding(bottom = 10.dp).clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(start = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Storefront, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
                        Text(stringResource(R.string.plan_page_chip, o.listingTitle ?: o.place), style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f).padding(start = 8.dp))
                        IconButton({ options[i] = PlanDraftOption(at = o.at) }) { Icon(Icons.Rounded.Close, stringResource(R.string.plan_clear_page)) }
                    }
                } else {
                    BucksField(o.place, { options[i] = o.copy(place = it.take(PlanRules.PLACE_MAX)); problem = null }, placeholder = stringResource(R.string.plan_place_hint))
                    if (searchFor == i) PageSearch(vm, onPick = { hit ->
                        searchFor = null
                        options[i] = options[i].copy(place = hit.title.take(PlanRules.PLACE_MAX), listingId = hit.id, listingTitle = hit.title, lat = null, lng = null)
                        // The page's own stored position, when there is one; never the phone's.
                        scope.launch { runCatching { Backend.listingPoint(hit.id) }.getOrNull()?.let { p ->
                            val k = options.indexOfFirst { it.listingId == hit.id }; if (k >= 0) options[k] = options[k].copy(lat = p.lat, lng = p.lng) } }
                    }) else TextButton({ searchFor = i }) { Icon(Icons.Rounded.Storefront, null, Modifier.size(18.dp)); Text("  " + stringResource(R.string.plan_pick_page)) }
                }
                SecondaryButton(o.at?.let { PlanRules.whenText(it, zone) } ?: stringResource(R.string.plan_pick_time), Modifier.fillMaxWidth().padding(bottom = 14.dp)) { pickTime(i) }
            }
            if (options.size < PlanRules.MAX_OPTIONS) TextButton({ options.add(PlanDraftOption()); problem = null }) { Text(stringResource(R.string.plan_add_option)) }
            Muted(stringResource(R.string.plan_no_location_note), Modifier.padding(vertical = 8.dp))
            problem?.let { Text(problemText(it), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(bottom = 8.dp)) }
            PrimaryButton(stringResource(R.string.plan_post), Modifier.fillMaxWidth(), enabled = !sending) { submit() }
        }
    }
}

/** Bucks pages to meet at, from search_listings around the area the app already searches in (the Home search's point). */
@Composable
private fun PageSearch(vm: BucksViewModel, onPick: (SearchHit) -> Unit) {
    var q by remember { mutableStateOf("") }
    var hits by remember { mutableStateOf<List<SearchHit>>(emptyList()) }
    var searched by remember { mutableStateOf(false) }
    LaunchedEffect(q) {
        val t = q.trim(); if (t.length < 2) { hits = emptyList(); searched = false; return@LaunchedEffect }
        delay(300)
        val social = vm.social
        val center = if (social.hereKnown) social.here else Geo.CENTER
        hits = runCatching { Backend.search(t, center, radiusM = 50_000, kinds = listOf("BUSINESS")) }.getOrDefault(emptyList()).take(6); searched = true
    }
    Column(Modifier.fillMaxWidth().padding(bottom = 8.dp)) {
        BucksField(q, { q = it.take(60) }, placeholder = stringResource(R.string.plan_search_pages))
        if (searched && hits.isEmpty()) Muted(stringResource(R.string.plan_no_pages), Modifier.padding(bottom = 8.dp))
        hits.forEach { h ->
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable(role = Role.Button) { onPick(h) }.padding(horizontal = 8.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Storefront, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
                Column(Modifier.weight(1f).padding(start = 10.dp)) {
                    Text(h.title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (h.area.isNotBlank()) Muted(h.area, maxLines = 1)
                }
            }
        }
    }
}

// ---------- bucks.app/plan/<id> ----------

/**
 * A plan link (or a reminder) lands here: plan_view names the plan's chat, the chat opens scrolled to the plan, and this screen goes
 * away. Someone who can't see the plan is told so and sent back.
 */
@Composable
fun PlanLinkScreen(vm: BucksViewModel, planId: String, onOpenChat: (String) -> Unit, onBack: () -> Unit) {
    LaunchedEffect(planId) {
        runCatching { Backend.planView(planId.lowercase()) }
            .onSuccess { p -> if (p == null) { vm.toast(Str.get(R.string.plan_gone_toast)); onBack() } else { PlanFocus.pending = p.conversationId to p.id.lowercase(); onOpenChat(p.conversationId) } }
            .onFailure { vm.toast(friendlyError(it)); onBack() }
    }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            CircularProgressIndicator()
            Spacer(Modifier.size(12.dp))
            Muted(stringResource(R.string.plan_opening))
        }
    }
}
