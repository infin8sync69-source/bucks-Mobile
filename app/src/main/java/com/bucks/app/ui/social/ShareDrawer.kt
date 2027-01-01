package com.bucks.app.ui.social

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddCircleOutline
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.BookmarkBorder
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Groups
import androidx.compose.material.icons.rounded.IosShare
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.CardRef
import com.bucks.app.data.CardText
import com.bucks.app.data.SocialWave
import com.bucks.app.data.Str
import com.bucks.app.data.friendlyError
import com.bucks.app.data.savePost
import com.bucks.app.data.savedAmong
import com.bucks.app.data.sendCard
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.Avatar
import com.bucks.app.ui.components.BucksField
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.initials
import com.bucks.app.ui.shareText
import kotlinx.coroutines.launch

/**
 * Something to share: [ref] is what the chat card points at, [title] the words of its fallback line, [external] the text the phone's
 * share sheet gets. [publicPost] is true only for a PUBLIC post (the one kind a Moment can hold).
 */
data class ShareTarget(val ref: CardRef, val title: String, val external: String, val publicPost: Boolean = false)

/** A chat to send to, or a Sync without a chat yet (one is started on Send). */
private data class Recipient(val key: String, val name: String, val photo: String?, val conversation: String?, val person: String?, val group: Boolean)

fun shareDrawerOn(target: ShareTarget) = SocialWave.cards || (target.ref.kind == "post" && (SocialWave.saves || (target.publicPost && SocialWave.moment)))

/**
 * A post to share. The card's fallback line is read by anyone in the chat, in push previews and on older builds, including people
 * the post isn't shown to: only a PUBLIC post puts its author and words there; any other post says "A post on Bucks".
 */
fun postTarget(id: String, who: String, body: String, visibility: String, external: String): ShareTarget {
    val public = visibility == "PUBLIC"
    val title = if (public) listOf(who, body.trim().replace('\n', ' ').take(60)).filter { it.isNotBlank() }.joinToString(": ") else Str.get(R.string.sw_post_neutral)
    return ShareTarget(CardRef("post", id), title, external, publicPost = public)
}

/**
 * Opens the Bucks share drawer when any part of it is switched on; otherwise the phone's share sheet, as before this wave. Use
 * this instead of shareText for posts, pages, products and jobs.
 */
fun openShare(vm: BucksViewModel, ctx: android.content.Context, target: ShareTarget, show: (ShareTarget) -> Unit) {
    val social = vm.social
    val drawer = shareDrawerOn(target)
    // Switched off: exactly today's share text. The bucks.app web pages for these links come with the switch.
    if (drawer && social.enabled && social.me != null) show(target) else shareText(ctx, target.external)
}

/**
 * The two-zone share drawer (docs/SOCIAL_WAVE.md Brief 1). Top: the chats and Syncs I talk to most, one tap each, then a note and
 * Send without leaving the sheet. Bottom: Add to Moment (public posts), Save (posts) and Share externally.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShareDrawer(vm: BucksViewModel, target: ShareTarget, onDismiss: () -> Unit, onAddToMoment: (String) -> Unit) {
    val social = vm.social; val ctx = LocalContext.current; val scope = rememberCoroutineScope(); val clipboard = LocalClipboardManager.current
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var query by remember { mutableStateOf("") }; var note by remember { mutableStateOf("") }
    var picked by remember { mutableStateOf<List<Recipient>>(emptyList()) }; var sending by remember { mutableStateOf(false) }
    val isPost = target.ref.kind == "post"
    var saved by remember { mutableStateOf<Boolean?>(null) }
    LaunchedEffect(target.ref) {
        val me = social.me?.id ?: return@LaunchedEffect
        if (isPost && SocialWave.saves) saved = runCatching { target.ref.id in Backend.savedAmong(me, listOf(target.ref.id)) }.getOrDefault(false)
    }
    // Chats first (most recent), then Syncs I have no chat with yet; a search covers both.
    val chats = social.inbox.filter { !it.archived && (it.kind == "DIRECT" || it.kind == "GROUP") }.map { c ->
        val group = c.kind == "GROUP"
        Recipient("c:" + c.conversationId, (if (group) c.title else c.otherName)?.ifBlank { null } ?: social.nameOf(c.otherId.orEmpty()),
            if (group) null else c.otherId?.let { social.photoOf(it) }, c.conversationId, c.otherId, group)
    }
    val inChat = chats.mapNotNull { it.person }.toSet()
    val syncs = social.synced.filter { it.id !in inChat }.map { Recipient("p:" + it.id, it.name, it.photoUrl, null, it.id, false) }
    val q = query.trim()
    val shown = (if (q.isEmpty()) chats.take(8) + syncs.take((8 - chats.size).coerceAtLeast(0)) else (chats + syncs).filter { it.name.contains(q, ignoreCase = true) }).take(20)

    fun send() {
        val me = social.me?.id ?: return
        if (picked.isEmpty() || sending) return
        sending = true
        scope.launch {
            val body = CardText.body(note, target.title, target.ref)
            var ok = 0
            for (r in picked) {
                val res = runCatching {
                    val conv = r.conversation ?: Backend.startDirect(r.person!!)
                    Backend.sendCard(conv, me, target.ref, body)
                }
                if (res.isSuccess) ok++ else { vm.toast(friendlyError(res.exceptionOrNull()!!)); break }
            }
            sending = false
            if (ok > 0) {
                com.bucks.app.data.Analytics.log(com.bucks.app.data.Analytics.MESSAGE_SENT, "card" to target.ref.kind)
                vm.toast(if (ok == 1) Str.get(R.string.sw_sent_one, picked.first().name) else Str.get(R.string.sw_sent_many, ok))
                social.refreshInbox(); onDismiss()
            }
        }
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheet) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().imePadding().padding(bottom = 12.dp)) {
            Text(stringResource(R.string.sw_share), style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(horizontal = 20.dp))
            Text(target.title, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 20.dp, vertical = 2.dp))
            // ---- Zone 1: send into a chat ----
            if (SocialWave.cards) {
                BucksField(query, { query = it.take(40) }, placeholder = stringResource(R.string.sw_search), modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp))
                if (shown.isEmpty()) Muted(stringResource(if (q.isEmpty()) R.string.sw_no_chats else R.string.sw_no_match), Modifier.padding(horizontal = 20.dp, vertical = 12.dp))
                else LazyRow(contentPadding = PaddingValues(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(shown, key = { it.key }) { r -> val on = picked.any { it.key == r.key }
                        Column(Modifier.width(72.dp).clip(MaterialTheme.shapes.medium).semantics { selected = on }
                            .clickable(role = Role.Checkbox) { picked = if (on) picked.filterNot { it.key == r.key } else (picked + r).takeLast(8) }
                            .padding(vertical = 6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            Box {
                                Box(if (on) Modifier.border(BorderStroke(2.dp, MaterialTheme.colorScheme.primary), CircleShape).padding(2.dp) else Modifier.padding(2.dp)) {
                                    if (r.group) Avatar(icon = Icons.Rounded.Groups, size = 52) else Avatar(initials(r.name.ifBlank { "?" }), size = 52, photoUrl = r.photo)
                                }
                                if (on) Icon(Icons.Rounded.CheckCircle, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.align(Alignment.BottomEnd).size(20.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surface))
                            }
                            Text(r.name.substringBefore(' ').ifBlank { r.name }, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 4.dp))
                        }
                    }
                }
                if (picked.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    BucksField(note, { note = it.take(500) }, placeholder = stringResource(R.string.sw_note), modifier = Modifier.weight(1f))
                    Button(::send, enabled = !sending, modifier = Modifier.padding(start = 8.dp)) { Text(stringResource(R.string.sw_send)) }
                }
            }
            // ---- Zone 2: everything else ----
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 12.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                if (isPost && target.publicPost && SocialWave.moment) StripAction(Icons.Rounded.AddCircleOutline, stringResource(R.string.sw_add_moment)) { onDismiss(); onAddToMoment(target.ref.id) }
                if (isPost && SocialWave.saves) {
                    val on = saved == true
                    StripAction(if (on) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder, stringResource(if (on) R.string.sw_saved else R.string.sw_save), selected = on) {
                        if (saved == null) return@StripAction
                        scope.launch { runCatching { Backend.savePost(target.ref.id, !on) }.onSuccess { now -> saved = now; vm.toast(Str.get(if (now) R.string.sw_saved_toast else R.string.sw_unsaved_toast)) }.onFailure { vm.toast(friendlyError(it)) } }
                    }
                }
                StripAction(Icons.Rounded.Link, stringResource(R.string.sw_copy_link)) { clipboard.setText(AnnotatedString(target.ref.link)); vm.toast(Str.get(R.string.sw_link_copied)) }
                StripAction(Icons.Rounded.IosShare, stringResource(R.string.sw_external)) { onDismiss(); shareText(ctx, target.external + "\n" + target.ref.link) }
            }
        }
    }
}

@Composable
private fun StripAction(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, selected: Boolean = false, onClick: () -> Unit) {
    Column(Modifier.width(84.dp).clip(MaterialTheme.shapes.medium).semantics { this.selected = selected }.clickable(role = Role.Button, onClick = onClick).padding(vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(48.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface)
        }
        Text(label, style = MaterialTheme.typography.labelMedium, textAlign = TextAlign.Center, maxLines = 2, modifier = Modifier.padding(top = 6.dp))
    }
}
