package com.bucks.app.ui.screens

import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource
import com.bucks.app.R
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.IosShare
import com.bucks.app.data.Backend
import com.bucks.app.data.PostRow
import com.bucks.app.data.postById
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.screens.manage.CenteredLoading

/** One post with its photos and its comments; where a comment, like or reply notification opens. */
@Composable
fun PostDetailScreen(vm: BucksViewModel, postId: String, onBack: () -> Unit) {
    var post by remember { mutableStateOf<PostRow?>(null) }; var state by remember { mutableStateOf("loading") }; var comments by remember { mutableStateOf(true) }
    LaunchedEffect(postId) {
        val p = runCatching { Backend.postById(postId) }.onFailure { state = "error" }.getOrNull()
        if (p == null && state != "error") state = "gone"
        // An ask opens its answers rather than comments (Brief 2), so its state is known before the sheet opens.
        p?.let { vm.social.namesFor(listOf(it.authorId)); com.bucks.app.ui.social.AskStates.load(listOf(it.id)); post = it; state = "ok" }
    }
    ContentColumn(Modifier.fillMaxHeight()) {
        val p = post; val sharer = com.bucks.app.ui.social.LocalShare.current
        BucksTopBar(stringResource(R.string.g2_post_title), onBack = onBack, actions = {
            // Share again from here (a card, a Moment from a public post, Save), social wave 1.
            p?.let { x -> androidx.compose.material3.IconButton({ val who = vm.social.nameOf(x.authorId)
                sharer(com.bucks.app.ui.social.ShareTarget(com.bucks.app.data.CardRef("post", x.id), listOf(who, x.body.trim().replace('\n', ' ').take(60)).filter { it.isNotBlank() }.joinToString(": "),
                    com.bucks.app.data.Str.get(R.string.g2_share_post, who, x.body), publicPost = x.visibility == "PUBLIC")) }) {
                androidx.compose.material3.Icon(Icons.Rounded.IosShare, stringResource(R.string.sw_share)) } } })
        when {
            p != null -> Column(Modifier.verticalScroll(rememberScrollState()).padding(Gutter)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Avatar(initials(vm.social.nameOf(p.authorId)), size = 40, photoUrl = vm.social.photoOf(p.authorId))
                    Column(Modifier.padding(start = 10.dp).weight(1f)) { Text(vm.social.nameOf(p.authorId), style = MaterialTheme.typography.titleMedium); Muted(ago(p.createdAt)) }
                    // One tap to Sync with the author when I'm not yet (where "View original post" on a shared Moment lands).
                    val me = vm.social.me?.id
                    if (me != null && p.authorId != me && vm.social.synced.none { it.id == p.authorId }) {
                        var asked by remember(p.authorId) { mutableStateOf(false) }
                        SmallButton(stringResource(if (asked) R.string.sw_sync_requested else R.string.sw_sync), tonal = asked, enabled = !asked) { asked = true; vm.social.syncWith(p.authorId, vm.social.nameOf(p.authorId)) }
                    }
                }
                com.bucks.app.ui.social.AskBadge(p.id)
                if (p.body.isNotBlank()) com.bucks.app.ui.social.TranslatableText(p.id, p.body) { Text(it, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(top = 12.dp)) } // Translate (wave 2)
                PostMedia(vm, p.media)
                Muted(pluralStringResource(R.plurals.g2_post_counts, p.comments, p.up, p.comments), Modifier.padding(top = 12.dp))
                SmallButton(stringResource(R.string.g2_comments), Modifier.padding(top = 10.dp), tonal = true) { comments = true }
            }
            state == "loading" -> CenteredLoading()
            else -> Column(Modifier.padding(Gutter)) { Text(stringResource(if (state == "error") R.string.g2_post_load_failed else R.string.g2_post_gone), style = MaterialTheme.typography.titleMedium)
                Muted(stringResource(if (state == "error") R.string.g2_check_connection else R.string.g2_post_gone_detail), Modifier.padding(top = 4.dp)) }
        }
    }
    if (comments && post != null) CloudCommentsSheet(vm, postId) { comments = false }
}
