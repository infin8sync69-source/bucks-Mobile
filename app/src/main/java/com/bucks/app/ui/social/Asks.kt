package com.bucks.app.ui.social

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.QuestionAnswer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.AskAnswer
import com.bucks.app.data.AskState
import com.bucks.app.data.AskSuggestion
import com.bucks.app.data.Asks
import com.bucks.app.data.Backend
import com.bucks.app.data.CardRef
import com.bucks.app.data.LatLng
import com.bucks.app.data.PostRow
import com.bucks.app.data.SearchHit
import com.bucks.app.data.SocialWave
import com.bucks.app.data.Str
import com.bucks.app.data.answerAsk
import com.bucks.app.data.askAnswers
import com.bucks.app.data.askState
import com.bucks.app.data.askSuggestions
import com.bucks.app.data.friendlyError
import com.bucks.app.data.markSolved
import com.bucks.app.data.postById
import com.bucks.app.data.resolveCards
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.Avatar
import com.bucks.app.ui.components.BucksField
import com.bucks.app.ui.components.Chip
import com.bucks.app.ui.components.Label
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.SheetCloseHandle
import com.bucks.app.ui.components.SmallButton
import com.bucks.app.ui.components.initials
import com.bucks.app.ui.components.opensProfile
import com.bucks.app.ui.screens.NewPostSheet
import com.bucks.app.ui.screens.ToggleRow
import com.bucks.app.ui.screens.ago
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject

/*
 * Social wave 1, Brief 2: Ask my Syncs (docs/SOCIAL_WAVE.md; contract docs/SOCIAL_WAVE_CONTRACT.md). Every entry point here is hidden
 * while social_asks_on is 0. Shared screens call in through small hooks: AskBadge (post cards), AskAnswersInstead (the comments sheet),
 * AskComposerToggle (the post composer), AskFromSearch (empty search) and AskAlertsToggle (notification settings).
 */

/**
 * Which posts on screen are asks, from ask_state (feed_v2 has fixed columns). Cards ask for their post; the ids that arrive together
 * go in one call, so a page of the Feed or a profile's posts costs one request. A state is asked again after a minute.
 */
object AskStates {
    val states = mutableStateMapOf<String, AskState>()
    private val askedAt = HashMap<String, Long>()
    private val pending = LinkedHashSet<String>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var flush: Job? = null
    private const val TTL_MS = 60_000L

    fun want(postId: String) {
        if (!SocialWave.asks) return
        pending += postId
        if (flush?.isActive == true) return
        flush = scope.launch {
            delay(60)
            val ids = Asks.due(pending.toList(), askedAt, System.currentTimeMillis(), TTL_MS); pending.clear(); flush = null
            load(ids)
        }
    }

    /** Asks now (the post screen, before its comments open). Never throws; a failure is asked again next time. */
    suspend fun load(ids: List<String>) {
        if (!SocialWave.asks || ids.isEmpty()) return
        val now = System.currentTimeMillis(); ids.forEach { askedAt[it] = now }
        runCatching { Backend.askState(ids) }
            .onSuccess { rows -> val got = rows.associateBy { it.postId }; ids.forEach { id -> got[id]?.let { states[id] = it } ?: states.remove(id) } }
            .onFailure { ids.forEach { askedAt.remove(it) } }
    }

    fun answered(postId: String, delta: Int) { states[postId]?.let { states[postId] = it.copy(answers = (it.answers + delta).coerceAtLeast(0)) } }
    fun solved(postId: String, commentId: String?) { states[postId]?.let { states[postId] = it.copy(solvedCommentId = commentId) } }
}

/** On a post card: "Ask · 3 answers · Solved" when the post is an ask. Nothing otherwise, or while the switch is off. */
@Composable
fun AskBadge(postId: String, modifier: Modifier = Modifier) {
    if (!SocialWave.asks) return
    LaunchedEffect(postId) { AskStates.want(postId) }
    val st = AskStates.states[postId] ?: return
    Row(modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(horizontal = 10.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.QuestionAnswer, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurface)
            Text(" " + stringResource(R.string.ask_label), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)
        }
        Muted("  " + if (st.answers == 0) stringResource(R.string.ask_no_answers) else pluralStringResource(R.plurals.ask_answers, st.answers, st.answers))
        if (st.solved) {
            Muted("  ·  ")
            Icon(Icons.Rounded.CheckCircle, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurface)
            Text(" " + stringResource(R.string.ask_solved), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)
        }
    }
}

/** In the composer: the "Ask my Syncs" choice (personal posts only). Hidden while the switch is off. */
@Composable
fun AskComposerToggle(isAsk: Boolean, asPage: Boolean, modifier: Modifier = Modifier, onChange: (Boolean) -> Unit) {
    if (!SocialWave.asks || asPage) return
    Column(modifier.padding(top = 10.dp)) {
        Chip(stringResource(R.string.ask_my_syncs), selected = isAsk, icon = Icons.Rounded.QuestionAnswer) { onChange(!isAsk) }
        if (isAsk) Muted(stringResource(R.string.ask_compose_detail), Modifier.padding(top = 4.dp))
    }
}

/** Notification settings: the opt-in ask alert (user_settings.notify.asks; an unset key is off). */
@Composable
fun AskAlertsToggle(notify: JsonObject, onChange: (Boolean) -> Unit) {
    if (!SocialWave.asks) return
    ToggleRow(stringResource(R.string.ask_alerts), stringResource(R.string.ask_alerts_detail), Asks.alertsOn(notify), onChange)
}

/** Empty search: pages my Syncs recommended for the words (if any), and "Ask my Syncs" with the words filled in. */
@Composable
fun AskFromSearch(vm: BucksViewModel, query: String, at: LatLng, modifier: Modifier = Modifier) {
    val q = query.trim()
    if (!SocialWave.asks || vm.social.me == null || q.length < 2) return
    var compose by remember { mutableStateOf(false) }
    var suggestions by remember(q) { mutableStateOf<List<AskSuggestion>>(emptyList()) }
    LaunchedEffect(q) { delay(250); suggestions = runCatching { Backend.askSuggestions(q, at) }.getOrDefault(emptyList()) }
    Column(modifier.fillMaxWidth().padding(top = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        if (suggestions.isNotEmpty()) Column(Modifier.fillMaxWidth()) { Label(stringResource(R.string.ask_suggested_title)); suggestions.forEach { SuggestionRow(it) } }
        Muted(stringResource(R.string.ask_search_detail), Modifier.padding(top = 8.dp))
        SmallButton(stringResource(R.string.ask_my_syncs), Modifier.padding(top = 8.dp)) { compose = true }
    }
    if (compose) NewPostSheet(vm, initialText = q, asAsk = true) { compose = false }
}

@Composable
private fun SuggestionRow(s: AskSuggestion, before: () -> Unit = {}) {
    val openListing = LocalOpenListing.current
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable { before(); openListing(s.listingId) }.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Avatar(initials(s.title.ifBlank { "?" }), size = 40, photoUrl = s.photoUrl)
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Text(s.title, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            val line = listOf(s.category, s.area).filter { it.isNotBlank() }.joinToString(" · ")
            if (line.isNotBlank()) Muted(line, maxLines = 1)
            // A count of my Syncs, never names (and never from one person).
            Asks.syncsShown(s.syncsUp)?.let { Muted(stringResource(R.string.ask_syncs_up, it)) }
        }
    }
}

/**
 * The comments sheet's hook: when the post is an ask (and the switch is on), the answers sheet opens instead and this returns true.
 * The state is asked for if it isn't known yet; until then the ordinary comments show.
 */
@Composable
fun AskAnswersInstead(vm: BucksViewModel, postId: String, onDismiss: () -> Unit): Boolean {
    if (!SocialWave.asks) return false
    LaunchedEffect(postId) { AskStates.want(postId) }
    if (AskStates.states[postId] == null) return false
    AskAnswersSheet(vm, postId, onDismiss)
    return true
}

/** An ask's answers: my Syncs' recommended pages first, then the answers in the server's order, and the answer composer. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AskAnswersSheet(vm: BucksViewModel, postId: String, onDismiss: () -> Unit) {
    val social = vm.social; val me = social.me?.id; val scope = rememberCoroutineScope(); val cards = rememberCardCache(); val report = LocalReporter.current
    var post by remember { mutableStateOf<PostRow?>(null) }
    var rows by remember { mutableStateOf<List<AskAnswer>>(emptyList()) }; var loaded by remember { mutableStateOf(false) }; var failed by remember { mutableStateOf(false) }
    var suggestions by remember { mutableStateOf<List<AskSuggestion>>(emptyList()) }
    var tick by remember { mutableIntStateOf(0) }
    var note by remember { mutableStateOf("") }; var card by remember { mutableStateOf<Pair<CardRef, String>?>(null) }
    var picking by remember { mutableStateOf(false) }; var sending by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf<AskAnswer?>(null) }
    var notifying by remember { mutableStateOf(false) }; var notified by remember { mutableStateOf(false) }
    LaunchedEffect(postId) {
        val p = runCatching { Backend.postById(postId) }.getOrNull(); post = p
        val q = p?.body?.trim().orEmpty()
        if (q.length > 1) suggestions = runCatching { Backend.askSuggestions(q, social.here) }.getOrDefault(emptyList())
    }
    LaunchedEffect(postId, tick) {
        runCatching { Backend.askAnswers(postId) }
            .onSuccess { got -> rows = got; failed = false; cards.want(got.mapNotNull { it.cardRef }); AskStates.states[postId]?.let { st -> AskStates.states[postId] = st.copy(answers = got.size, solvedCommentId = got.firstOrNull { it.solved }?.commentId) } }
            .onFailure { failed = true }
        loaded = true
    }
    val asker = post?.authorId != null && post?.authorId == me
    fun send() {
        val mine = me ?: return; if (!Asks.canSend(note, card?.first) || sending) return
        sending = true
        scope.launch {
            runCatching { Backend.answerAsk(postId, mine, Asks.answerBody(note, card?.first, card?.second.orEmpty()), card?.first) }
                .onSuccess { note = ""; card = null; AskStates.answered(postId, 1); tick++; vm.toast(Str.get(R.string.ask_answered)) }
                .onFailure { vm.toast(friendlyError(it)) }
            sending = false
        }
    }
    fun solve(a: AskAnswer) = scope.launch {
        val to = if (a.solved) null else a.commentId
        runCatching { Backend.markSolved(postId, to) }
            .onSuccess { AskStates.solved(postId, to); tick++; vm.toast(Str.get(if (to == null) R.string.ask_cleared else R.string.ask_marked)) }
            .onFailure { vm.toast(friendlyError(it)) }
    }
    removing?.let { a -> AlertDialog(onDismissRequest = { removing = null }, title = { Text(stringResource(R.string.ask_delete_answer)) }, text = { Text(a.note, maxLines = 3) },
        confirmButton = { TextButton({ removing = null; social.deleteComment(postId, a.commentId) { AskStates.answered(postId, -1); tick++ } }) { Text(stringResource(R.string.g1_action_delete), color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton({ removing = null }) { Text(stringResource(R.string.g1_action_cancel)) } }) }
    if (picking) AskCardPicker(vm, onDismiss = { picking = false }) { ref, title -> card = ref to title; picking = false }

    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) { Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 24.dp)) {
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
            Text(stringResource(R.string.ask_answers_title), style = MaterialTheme.typography.titleLarge)
            post?.body?.takeIf { it.isNotBlank() }?.let { Text(it, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(top = 6.dp), maxLines = 6, overflow = TextOverflow.Ellipsis) }
            if (suggestions.isNotEmpty()) Column(Modifier.padding(top = 14.dp)) { Label(stringResource(R.string.ask_suggested_title)); suggestions.forEach { SuggestionRow(it, before = onDismiss) }; HorizontalDivider() }
            when {
                failed && rows.isEmpty() -> Muted(stringResource(R.string.ask_load_failed), Modifier.padding(vertical = 12.dp))
                loaded && rows.isEmpty() -> Column(Modifier.padding(vertical = 12.dp)) {
                    Muted(stringResource(R.string.ask_empty))
                    val q = Asks.notifyQuery(post?.body.orEmpty())
                    if (me != null && q.length > 1) SmallButton(if (notified) stringResource(R.string.ask_notify_saved) else stringResource(R.string.ask_notify_join), Modifier.padding(top = 10.dp), tonal = true, enabled = !notifying && !notified) {
                        notifying = true
                        scope.launch {
                            runCatching { com.bucks.app.data.ResilienceBackend.wantNotify(q, social.here.lat, social.here.lng, 25_000) }
                                .onSuccess { notified = true; vm.toast(Str.get(R.string.ask_notify_saved)) }.onFailure { vm.toast(friendlyError(it)) }
                            notifying = false
                        }
                    }
                }
            }
            rows.forEach { a -> AnswerRow(vm, a, cards, asker = asker, mine = a.authorId == me, canRemove = asker || a.authorId == me,
                onSolve = { solve(a) }, onRemove = { removing = a }, onReport = report?.let { r -> { r(ReportTarget("COMMENT", a.commentId, a.authorId, a.authorName ?: social.nameOf(a.authorId))) } },
                onOpen = { route -> onDismiss(); vm.open(route) }, onProfile = onDismiss); HorizontalDivider() }
        }
        // The answer composer: a note, and optionally a card (needs cards switched on: the server refuses one otherwise).
        card?.let { (ref, title) -> Row(Modifier.padding(top = 10.dp).fillMaxWidth().clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surfaceContainer).padding(start = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Muted(cardKindName(ref.kind)); Text("  $title", style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            IconButton({ card = null }) { Icon(Icons.Rounded.Close, stringResource(R.string.ask_card_remove)) } } }
        if (SocialWave.cards && card == null) TextButton({ picking = true }, Modifier.padding(top = 6.dp)) { Text(stringResource(R.string.ask_add_card)) }
        Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(note, { note = it.take(1000) }, placeholder = { Text(stringResource(R.string.ask_answer_hint)) }, modifier = Modifier.weight(1f), shape = MaterialTheme.shapes.medium, maxLines = 4)
            Spacer(Modifier.width(8.dp))
            FilledIconButton(onClick = { send() }, enabled = me != null && !sending && Asks.canSend(note, card?.first)) { Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.g2_cd_send)) }
        }
    } }
}

@Composable private fun cardKindName(kind: String) = stringResource(when (kind) {
    "listing" -> R.string.sw_card_listing; "item" -> R.string.sw_card_item; "job" -> R.string.sw_card_job; else -> R.string.sw_card_post })

@Composable
private fun AnswerRow(vm: BucksViewModel, a: AskAnswer, cards: CardCache, asker: Boolean, mine: Boolean, canRemove: Boolean, onSolve: () -> Unit, onRemove: () -> Unit,
                      onReport: (() -> Unit)?, onOpen: (String) -> Unit, onProfile: () -> Unit) {
    val name = a.authorName ?: vm.social.nameOf(a.authorId); var menu by remember { mutableStateOf(false) }
    Row(Modifier.padding(vertical = 10.dp), verticalAlignment = Alignment.Top) {
        Box(Modifier.padding(end = 10.dp).opensProfile(a.authorId, name, before = onProfile)) { Avatar(initials(name.ifBlank { "?" }), size = 34, photoUrl = a.authorPhoto) }
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(name, style = MaterialTheme.typography.titleSmall, modifier = Modifier.opensProfile(a.authorId, name, before = onProfile)); Muted("  ${ago(a.createdAt)}")
                if (a.solved) { Spacer(Modifier.width(8.dp)); Icon(Icons.Rounded.CheckCircle, null, Modifier.size(14.dp)); Text(" " + stringResource(R.string.ask_solved), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold) }
            }
            if (a.note.isNotBlank()) Text(a.note, style = MaterialTheme.typography.bodyMedium)
            a.cardRef?.let { ref -> Box(Modifier.padding(top = 6.dp)) { ChatCard(vm, ref, cards.resolved[ref], MaterialTheme.colorScheme.onSurface, onOpen = onOpen, onVoted = { cards.refresh(ref) }) } }
            // How many of my Syncs ↑ what the card points at: a count from 2 up, never names; ↓ is never shown.
            Asks.syncsShown(a.syncsUp)?.let { Muted(stringResource(R.string.ask_syncs_up, it), Modifier.padding(top = 4.dp)) }
            if (asker) TextButton(onSolve, Modifier.padding(top = 2.dp)) { Text(stringResource(if (a.solved) R.string.ask_clear_solved else R.string.ask_mark_solved)) }
        }
        if (canRemove || (!mine && onReport != null)) Box {
            IconButton({ menu = true }) { Icon(Icons.Rounded.MoreHoriz, stringResource(R.string.g2_more), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
            DropdownMenu(menu, { menu = false }) {
                if (canRemove) DropdownMenuItem({ Text(stringResource(R.string.ask_delete_answer), color = MaterialTheme.colorScheme.error) }, { menu = false; onRemove() })
                if (!mine && onReport != null) DropdownMenuItem({ Text(stringResource(R.string.ask_report_answer)) }, { menu = false; onReport() })
            }
        }
    }
}

/** Choose what an answer points at: search pages (search_listings), or paste a bucks.app link to a page, product, job or post. */
@Composable
private fun AskCardPicker(vm: BucksViewModel, onDismiss: () -> Unit, onPick: (CardRef, String) -> Unit) {
    val scope = rememberCoroutineScope()
    var q by remember { mutableStateOf("") }; var hits by remember { mutableStateOf<List<SearchHit>>(emptyList()) }; var searched by remember { mutableStateOf(false) }
    var link by remember { mutableStateOf("") }; var checking by remember { mutableStateOf(false) }
    LaunchedEffect(q) {
        val t = q.trim(); if (t.length < 2) { hits = emptyList(); searched = false; return@LaunchedEffect }
        delay(300); hits = runCatching { Backend.search(t, vm.social.here, radiusM = 50_000) }.getOrDefault(emptyList()).distinctBy { it.id }.take(8); searched = true
    }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(stringResource(R.string.ask_pick_title)) },
        text = { Column(Modifier.verticalScroll(rememberScrollState())) {
            BucksField(q, { q = it.take(80) }, placeholder = stringResource(R.string.ask_pick_search))
            hits.forEach { h -> Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { onPick(CardRef("listing", h.id), h.title) }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Avatar(initials(h.title.ifBlank { "?" }), size = 32, photoUrl = h.photoUrl)
                Column(Modifier.padding(start = 10.dp)) { Text(h.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis); listOf(h.category, h.area).filter { it.isNotBlank() }.joinToString(" · ").takeIf { it.isNotBlank() }?.let { Muted(it, maxLines = 1) } }
            } }
            if (searched && hits.isEmpty()) Muted(stringResource(R.string.ask_pick_none), Modifier.padding(vertical = 6.dp))
            BucksField(link, { link = it.take(300) }, placeholder = stringResource(R.string.ask_pick_link), modifier = Modifier.padding(top = 12.dp))
        } },
        confirmButton = { TextButton({
            val ref = Asks.cardFromLink(link) ?: run { vm.toast(Str.get(R.string.ask_pick_link_bad)); return@TextButton }
            checking = true
            scope.launch {
                // The server checks what I can see; a card I can't see (or that was removed) isn't offered.
                runCatching { Backend.resolveCards(listOf(ref)).firstOrNull() }
                    .onSuccess { c -> if (c != null && c.available && c.title != null) onPick(ref, c.title) else vm.toast(Str.get(R.string.sw_unavailable)) }
                    .onFailure { vm.toast(friendlyError(it)) }
                checking = false
            }
        }, enabled = link.isNotBlank() && !checking) { Text(stringResource(R.string.ask_pick_use)) } },
        dismissButton = { TextButton(onDismiss) { Text(stringResource(R.string.g1_action_cancel)) } })
}
