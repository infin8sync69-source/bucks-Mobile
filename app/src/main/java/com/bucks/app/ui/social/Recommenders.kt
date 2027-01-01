package com.bucks.app.ui.social

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.Recommender
import com.bucks.app.data.postRecommenders
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.Avatar
import com.bucks.app.ui.components.ListRow
import com.bucks.app.ui.components.LocalViewerIsMinor
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.SheetCloseHandle
import com.bucks.app.ui.components.initials

/** How many others to mention after the named people and me: never below zero (counts can lag a vote). */
internal fun othersCount(up: Int, named: Int, iRecommended: Boolean) = (up - named - if (iRecommended) 1 else 0).coerceAtLeast(0)

/**
 * "Recommended by 5 people · See who" under a post. Hidden with no ↑ yet, and for an under-18 viewer (count only, as Explore
 * shows it). A tap opens [RecommendersSheet].
 */
@Composable
fun RecommendersLink(up: Int, modifier: Modifier = Modifier, onOpen: () -> Unit) {
    if (up <= 0 || LocalViewerIsMinor.current) return
    Text(pluralStringResource(R.plurals.rec_see_who, up, up), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary,
        modifier = modifier.clickable(role = Role.Button, onClick = onOpen).padding(vertical = 6.dp))
}

/** Who recommended a post: the people I sync with by name (post_recommenders), me, and a count of everyone else. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RecommendersSheet(vm: BucksViewModel, postId: String, up: Int, myVote: Int, onDismiss: () -> Unit) {
    val social = vm.social; val openPerson = LocalOpenPerson.current
    var rows by remember(postId) { mutableStateOf<List<Recommender>?>(null) }
    var failed by remember(postId) { mutableStateOf(false) }
    LaunchedEffect(postId) { runCatching { Backend.postRecommenders(postId) }.onSuccess { rows = it }.onFailure { failed = true; rows = emptyList() } }
    val me = social.me
    val iRecommended = myVote == 1
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) { Column(Modifier.padding(bottom = 24.dp)) {
        Text(stringResource(R.string.rec_sheet_title), style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(horizontal = 24.dp))
        val list = rows
        if (list == null) LinearProgressIndicator(Modifier.padding(24.dp))
        else {
            LazyColumn(Modifier.heightIn(max = 420.dp).padding(top = 8.dp)) {
                if (iRecommended && me != null) item(key = "me") {
                    ListRow(stringResource(R.string.rec_you), null, leading = { Avatar(initials(me.name), size = 40, photoUrl = me.photoUrl) })
                }
                items(list.filter { it.id != me?.id }, key = { it.id }) { r ->
                    ListRow(r.name, null, leading = { Avatar(initials(r.name).ifBlank { "?" }, size = 40, photoUrl = r.photoUrl) }, onClick = { onDismiss(); openPerson(r.id) })
                }
            }
            val named = list.count { it.id != me?.id }
            val others = othersCount(up, named, iRecommended)
            if (others > 0) Muted(pluralStringResource(R.plurals.rec_others, others, others), Modifier.padding(horizontal = 24.dp, vertical = 8.dp))
            Muted(stringResource(if (failed) R.string.rec_load_failed else R.string.rec_only_synced_named), Modifier.padding(horizontal = 24.dp))
        }
    } }
}
