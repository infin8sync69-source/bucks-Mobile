package com.bucks.app.ui.social

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.BookmarkBorder
import androidx.compose.material.icons.rounded.ChatBubbleOutline
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.FeedRow
import com.bucks.app.data.SocialWave
import com.bucks.app.data.friendlyError
import com.bucks.app.data.savePost
import com.bucks.app.data.savedAmong
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.data.Str
import com.bucks.app.ui.components.Avatar
import com.bucks.app.ui.components.initials
import com.bucks.app.ui.components.postCountsShown
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/*
 * Social wave 1, Brief 5 (docs/SOCIAL_WAVE.md): the Feed post's action bar and the slim comment row under it, kept out of
 * CloudPostCard so the card stays readable. iOS: Screens/Feed/PostActionBar.swift.
 */

/**
 * Which Feed posts I've saved, for the Save button on each card. Cards ask for their post with [want]; the ids asked for within a
 * moment go to the server in one savedAmong call, so a page of 30 posts is one request, not 30. A new signed-in person starts empty.
 */
object PostSaves {
    /** Post id -> saved. Missing: not known yet. */
    val saved = mutableStateMapOf<String, Boolean>()
    private val pending = LinkedHashSet<String>()
    private var owner: String? = null
    private var loading = false
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    fun want(me: String, id: String) {
        if (owner != me) { owner = me; saved.clear(); pending.clear() }
        if (id in saved || !pending.add(id) || loading) return
        loading = true
        scope.launch {
            try {
                while (pending.isNotEmpty()) {
                    delay(80)
                    val ids = pending.toList(); pending.clear()
                    // A failure leaves the ids unknown; the next card that asks tries again.
                    runCatching { Backend.savedAmong(me, ids) }.onSuccess { on -> if (owner == me) ids.forEach { saved[it] = it in on } }
                }
            } finally { loading = false }
        }
    }
    /** The share drawer and the card both change a save; each tells the other through this. */
    fun set(id: String, on: Boolean) { saved[id] = on }
}

/**
 * ↑ and ↓ on the left (counts exactly as before: postCountsShown), the comment count, then Save (only while post_saves_on is on) and
 * Send, which opens the Bucks share drawer.
 */
@Composable
fun PostActionBar(vm: BucksViewModel, p: FeedRow, onVote: (Int) -> Unit, onComments: () -> Unit, onSend: () -> Unit, modifier: Modifier = Modifier) {
    val my = p.myVote ?: 0
    // Board: ↑ / ↓ in ink; my vote is the bold one on a filled pill, never colour alone.
    val upColor = if (my == 1) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant
    val downColor = if (my == -1) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    // Only the larger side carries a number until I vote; then both do (postCountsShown).
    val (upShown, downShown) = postCountsShown(p.up, p.down, my)
    Row(modifier.fillMaxWidth().padding(top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        // One tap votes; a tap on the arrow I already chose takes my vote back (my own posts too).
        Row(Modifier.minimumInteractiveComponentSize().clip(CircleShape).background(if (my == 1) MaterialTheme.colorScheme.surfaceContainerHigh else Color.Transparent).semantics { selected = my == 1 }
            .clickable(onClickLabel = stringResource(R.string.g2_recommend)) { onVote(1) }.padding(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.ArrowUpward, stringResource(R.string.g2_recommend), Modifier.size(20.dp), tint = upColor)
            upShown?.let { Text(" $it", color = upColor, style = MaterialTheme.typography.labelLarge) } }
        Row(Modifier.minimumInteractiveComponentSize().clip(CircleShape).background(if (my == -1) MaterialTheme.colorScheme.surfaceContainerHigh else Color.Transparent).semantics { selected = my == -1 }
            .clickable(onClickLabel = stringResource(R.string.g2_not_recommend)) { onVote(-1) }.padding(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.ArrowDownward, stringResource(R.string.g2_cd_not_recommended), Modifier.size(20.dp), tint = downColor)
            downShown?.let { Text(" $it", color = downColor, style = MaterialTheme.typography.labelLarge) } }
        Row(Modifier.minimumInteractiveComponentSize().clip(MaterialTheme.shapes.small).clickable(onClick = onComments).padding(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.ChatBubbleOutline, stringResource(R.string.g2_comments), Modifier.size(18.dp), tint = muted)
            if (p.comments > 0) Text(" ${p.comments}", color = muted, style = MaterialTheme.typography.labelLarge) }
        Spacer(Modifier.weight(1f))
        if (SocialWave.saves) SaveButton(vm, p.id)
        IconButton(onClick = onSend) { Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.sp_send), Modifier.size(20.dp), tint = muted) }
    }
}

/** Save / Saved on a Feed card (save_post, the same call as the share drawer's Save). */
@Composable
private fun SaveButton(vm: BucksViewModel, postId: String) {
    val me = vm.social.me?.id ?: return
    val scope = rememberCoroutineScope()
    LaunchedEffect(me, postId) { PostSaves.want(me, postId) }
    val known = PostSaves.saved[postId]; val on = known == true
    IconButton(onClick = {
        if (known == null) { PostSaves.want(me, postId); return@IconButton }
        PostSaves.set(postId, !on)
        scope.launch {
            runCatching { Backend.savePost(postId, !on) }
                .onSuccess { now -> PostSaves.set(postId, now); vm.toast(Str.get(if (now) R.string.sw_saved_toast else R.string.sw_unsaved_toast)) }
                .onFailure { PostSaves.set(postId, on); vm.toast(friendlyError(it)) }
        }
    }, modifier = Modifier.semantics { selected = on }) {
        Icon(if (on) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder, stringResource(if (on) R.string.sp_saved else R.string.sp_save), Modifier.size(20.dp),
            tint = if (on) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * The slim one-line row under a post (it replaced the full comment box): my picture and "Add a comment…", or "View all 3 comments"
 * when there are some. Tapping it opens the comments, where the reply box is. Feed rows carry no comment text, so there is no quoted
 * top comment without a new backend call.
 */
@Composable
fun CommentPreviewRow(vm: BucksViewModel, comments: Int, onComments: () -> Unit, modifier: Modifier = Modifier) {
    val me = vm.social.me
    val text = if (comments > 0) pluralStringResource(R.plurals.sp_view_comments, comments, comments) else stringResource(R.string.sp_add_comment)
    Row(modifier.fillMaxWidth().heightIn(min = 44.dp).clip(MaterialTheme.shapes.small).clickable(role = Role.Button, onClick = onComments).padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Avatar(initials((me?.name ?: "").ifBlank { "?" }), size = 24, photoUrl = me?.photoUrl)
        Spacer(Modifier.width(10.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
