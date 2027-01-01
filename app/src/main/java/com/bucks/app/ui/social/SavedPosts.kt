package com.bucks.app.ui.social

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.PostRow
import com.bucks.app.data.Str
import com.bucks.app.data.friendlyError
import com.bucks.app.data.postsByIds
import com.bucks.app.data.savePost
import com.bucks.app.data.savedPosts
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.Avatar
import com.bucks.app.ui.components.BucksLoader
import com.bucks.app.ui.components.BucksTopBar
import com.bucks.app.ui.components.ContentColumn
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.initials
import com.bucks.app.ui.screens.SignedImage
import com.bucks.app.ui.screens.ago
import kotlinx.coroutines.launch

/** Posts I saved from the share drawer, newest first. Only posts I can still see are listed (my_saved_posts). */
@Composable
fun SavedPostsScreen(vm: BucksViewModel, onBack: () -> Unit, onOpen: (String) -> Unit) {
    val social = vm.social; val scope = rememberCoroutineScope()
    var posts by remember { mutableStateOf<List<PostRow>?>(null) }
    LaunchedEffect(Unit) {
        posts = runCatching { val ids = Backend.savedPosts(100).map { it.postId }; Backend.postsByIds(ids).also { r -> social.namesFor(r.map { it.authorId }) } }
            .onFailure { vm.toast(friendlyError(it)) }.getOrDefault(emptyList())
    }
    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar(stringResource(R.string.sw_saved_title), onBack = onBack)
        val list = posts
        when {
            list == null -> Box(Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) { BucksLoader() }
            list.isEmpty() -> Muted(stringResource(R.string.sw_saved_empty), Modifier.padding(24.dp))
            else -> LazyColumn { items(list, key = { it.id }) { p ->
                Row(Modifier.fillMaxWidth().clickable { onOpen(p.id) }.padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    val thumb = firstPhotoPath(p)
                    if (thumb != null) SignedImage(vm, "posts", thumb, Modifier.size(56.dp).clip(RoundedCornerShape(10.dp)), maxPx = 240)
                    else Avatar(initials(social.nameOf(p.authorId).ifBlank { "?" }), size = 56, photoUrl = social.photoOf(p.authorId))
                    Column(Modifier.weight(1f).padding(start = 12.dp)) {
                        Text(social.nameOf(p.authorId), style = MaterialTheme.typography.titleSmall)
                        if (p.body.isNotBlank()) Text(p.body, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Muted(ago(p.createdAt))
                    }
                    IconButton({ scope.launch { runCatching { Backend.savePost(p.id, false) }.onSuccess { posts = posts?.filterNot { it.id == p.id }; vm.toast(Str.get(R.string.sw_unsaved_toast)) }.onFailure { vm.toast(friendlyError(it)) } } }) {
                        Icon(Icons.Rounded.Bookmark, stringResource(R.string.sw_remove), tint = MaterialTheme.colorScheme.primary)
                    }
                }
            } }
        }
    }
}
