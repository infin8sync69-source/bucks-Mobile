package com.bucks.app.ui.social

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Str
import com.bucks.app.data.Backend
import com.bucks.app.data.BackendSafety
import com.bucks.app.data.FeedRow
import com.bucks.app.data.ProfileRow
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.screens.MyMediaTab
import com.bucks.app.ui.screens.ProfileMediaHeader
import com.bucks.app.ui.screens.ProfileKind
import com.bucks.app.ui.screens.ProfileStat
import com.bucks.app.ui.screens.ProfileTab
import com.bucks.app.ui.screens.ProfileTabRow
import com.bucks.app.ui.screens.PersonAbout
import com.bucks.app.ui.screens.SyncTile
import com.bucks.app.ui.screens.UniversalProfileHeader
import com.bucks.app.ui.screens.universalTabs
import com.bucks.app.ui.shareText
import com.bucks.app.ui.theme.Purple
import com.bucks.app.ui.theme.PurpleDeep
import kotlinx.coroutines.launch

/** A person's posts with local voting (the feed's vote only knows posts that are in the feed). */
internal class PostsOf(private val vm: BucksViewModel, private val author: String) {
    var rows by mutableStateOf<List<FeedRow>?>(null)
    /** The last load failed: the screen says so with Try again, and keeps the posts it had (never "no posts yet"). */
    var failed by mutableStateOf(false)
    suspend fun load() {
        try { rows = BackendSafety.postsBy(author); failed = false }
        catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { failed = true }
    }
    suspend fun vote(p: FeedRow, v: Int) {
        val me = vm.social.me?.id ?: return
        val prev = p.myVote ?: 0; val next = if (prev == v) 0 else v
        runCatching { Backend.vote(p.id, me, next) }.onSuccess {
            rows = rows?.map { if (it.id != p.id) it else it.copy(myVote = next.takeIf { n -> n != 0 }, up = it.up - (if (prev == 1) 1 else 0) + (if (next == 1) 1 else 0), down = it.down - (if (prev == -1) 1 else 0) + (if (next == -1) 1 else 0)) }
        }.onFailure { vm.toast(Str.get(R.string.g4_profile_save_failed)) }
    }
}

/** My profile tab: who I am, my numbers, my posts, media and files; settings behind the gear. */
@Composable
fun MeScreen(vm: BucksViewModel, onEditProfile: () -> Unit, onSettings: () -> Unit, onSynced: () -> Unit, onNewPost: () -> Unit, onBucksId: () -> Unit) {
    val social = vm.social; val s by vm.state.collectAsState(); val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    val me = social.me
    val posts = remember(me?.id) { me?.id?.let { PostsOf(vm, it) } }
    var comments by remember { mutableStateOf<String?>(null) }
    var tab by rememberSaveable { mutableIntStateOf(0) }
    LaunchedEffect(me?.id, social.feed.size) { posts?.load(); social.refreshSyncs() }
    val name = me?.name?.ifBlank { null } ?: s.user?.name.orEmpty()
    val shareMsg = me?.let { stringResource(R.string.g4_profile_share_with_id, it.shortCode) } ?: stringResource(R.string.g4_profile_share)
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
        item {
            ProfileHeader(vm, name = name, code = me?.shortCode, area = me?.area ?: s.user?.area.orEmpty(), bio = me?.bio ?: s.user?.bio.orEmpty(),
                synced = social.synced.size, postCount = posts?.rows?.size, onSynced = onSynced, photoUrl = me?.photoUrl, coverUrl = me?.coverUrl, editable = me != null,
                topEnd = { Box(Modifier.padding(8.dp)) { GlassIconButton(Icons.Rounded.Settings, stringResource(R.string.g4_cd_settings), onClick = onSettings) } })
            Row(Modifier.padding(horizontal = Gutter, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FilledTonalButton(onEditProfile, Modifier.weight(1f), shape = MaterialTheme.shapes.large) { Icon(Icons.Rounded.Edit, null, Modifier.size(18.dp)); Spacer(Modifier.width(8.dp)); Text(stringResource(R.string.g4_profile_edit)) }
                FilledTonalButton(onBucksId, Modifier.weight(1f), shape = MaterialTheme.shapes.large) { Icon(Icons.Rounded.QrCode2, null, Modifier.size(18.dp)); Spacer(Modifier.width(8.dp)); Text(stringResource(R.string.g4_profile_my_id)) }
                FilledTonalIconButton({ shareText(ctx, shareMsg) }) { Icon(Icons.Rounded.IosShare, stringResource(R.string.g4_cd_share_profile)) }
            }
            if (vm.safety.isMinor) SafetyNote(stringResource(R.string.g4_profile_teen_note))
            TabRow(selectedTabIndex = tab, containerColor = MaterialTheme.colorScheme.background) {
                listOf(R.string.g4_profile_tab_posts, R.string.g4_profile_tab_media).forEachIndexed { i, l -> Tab(selected = tab == i, onClick = { tab = i }, text = { Text(stringResource(l)) }) }
            }
        }
        when (tab) {
            0 -> {
                val rows = posts?.rows
                if (posts?.failed == true) item { LoadFailedBar(kept = !rows.isNullOrEmpty(), Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) { scope.launch { posts.load() } } }
                if (rows == null) { if (posts?.failed != true) item { Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } } }
                else if (rows.isEmpty()) item {
                    Column(Modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Muted(stringResource(R.string.g4_profile_no_posts_mine))
                        Button(onNewPost, Modifier.padding(top = 12.dp), shape = MaterialTheme.shapes.large) { Text(stringResource(R.string.g4_profile_first_post)) }
                    }
                }
                else items(rows, key = { it.id }) { p -> SocialPostCard(vm, p, onVote = { v -> scope.launch { posts.vote(p, v) } }, onComments = { comments = p.id }, onDelete = { social.deletePost(p.id); posts.rows = rows.filterNot { it.id == p.id } }) }
            }
            1 -> item { MyMediaTab(vm) }
        }
    }
    comments?.let { id -> CommentsSheet(vm, id) { comments = null } }
}

/**
 * Someone else's profile: Sync (or Accept / Requested / Synced), Message, and ⋯ for Close friend, Unsync, Report and Block.
 * Their posts show what I'm allowed to see; a private person I'm not synced with shows only their name and Bucks ID.
 */
@Composable
fun PersonScreen(vm: BucksViewModel, id: String, onBack: () -> Unit, onOpenChat: (String) -> Unit, onOpenPro: (String) -> Unit = {}) {
    val social = vm.social; val scope = rememberCoroutineScope(); val report = LocalReporter.current
    var person by remember { mutableStateOf<ProfileRow?>(null) }; var missing by remember { mutableStateOf(false) }
    val posts = remember(id) { PostsOf(vm, id) }
    var comments by remember { mutableStateOf<String?>(null) }; var menu by remember { mutableStateOf(false) }; var confirmBlock by remember { mutableStateOf(false) }
    var requested by remember { mutableStateOf(false) }
    var hasPro by remember(id) { mutableStateOf(false) }
    // A failed read is "couldn't load" with Try again, never "this profile isn't available".
    var personFailed by remember(id) { mutableStateOf(false) }; var retry by remember(id) { mutableIntStateOf(0) }
    LaunchedEffect(id, retry) {
        try { person = Backend.profiles(listOf(id)).firstOrNull(); missing = person == null; personFailed = false }
        catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { personFailed = person == null }
        posts.load(); social.refreshSyncs()
        hasPro = runCatching { com.bucks.app.data.ProBackend.visible(id) }.getOrDefault(false) }
    val synced = social.synced.any { it.id == id }; val incoming = social.incoming.any { it.id == id }; val close = id in social.closeFriends
    val p = person; val ctx = LocalContext.current
    // Universal profile (UniversalProfile.kt): header, Sync · Message · Share, tabs Feed · About · Media · Recommendations.
    var tab by rememberSaveable(id) { mutableStateOf(ProfileTab.FEED) }
    val syncState = when { synced -> "SYNCED"; incoming -> "INCOMING"; requested -> "SENT"; else -> "NONE" }
    val shareMsg = p?.let { stringResource(R.string.g5_share_profile_id, it.name, it.shortCode) } ?: ""
    Box(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
            item {
                ProfileMediaHeader(vm, p?.name.orEmpty(), p?.photoUrl, p?.coverUrl, avatarSize = 88.dp,
                    hasMoments = social.tray.any { it.authorId == id },
                    onOpenMoments = if (p != null) ({ vm.open(com.bucks.app.ui.nav.Routes.moments(id)) }) else null,
                    topStart = { Box(Modifier.padding(8.dp)) { GlassBackButton(onBack) } },
                    topEnd = {
                        Box {
                            Box(Modifier.padding(8.dp)) { GlassIconButton(Icons.Rounded.MoreVert, stringResource(R.string.g4_cd_more_options)) { menu = true } }
                            DropdownMenu(menu, { menu = false }) {
                                if (synced) DropdownMenuItem({ Text(if (close) stringResource(R.string.g4_profile_close_remove) else stringResource(R.string.g4_profile_close_add)) }, { menu = false; social.setClose(id, !close) }, leadingIcon = { Icon(Icons.Rounded.PeopleAlt, null) })
                                if (synced) DropdownMenuItem({ Text(stringResource(R.string.g4_profile_unsync)) }, { menu = false; social.unsync(id) }, leadingIcon = { Icon(Icons.Rounded.SyncDisabled, null) })
                                if (report != null) DropdownMenuItem({ Text(stringResource(R.string.g4_fb_report)) }, { menu = false; report(ReportTarget("PROFILE", id, id, p?.name.orEmpty())) }, leadingIcon = { Icon(Icons.Rounded.OutlinedFlag, null) })
                                DropdownMenuItem({ Text(stringResource(R.string.g4_profile_block), color = MaterialTheme.colorScheme.error) }, { menu = false; confirmBlock = true }, leadingIcon = { Icon(Icons.Rounded.Block, null, tint = MaterialTheme.colorScheme.error) })
                            }
                        }
                    })
                if (personFailed) LoadFailedBar(kept = false, Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) { retry++ }
                else if (missing) Muted(stringResource(R.string.g4_profile_unavailable), Modifier.padding(Gutter))
                else UniversalProfileHeader(p?.name.orEmpty(), listOfNotNull(p?.area?.ifBlank { null }, p?.shortCode?.let { stringResource(R.string.g4_profile_bucks_id, it) }).joinToString(" · "), p?.bio,
                    stats = listOfNotNull(com.bucks.app.ui.screens.rememberPersonTrustStat(id), posts.rows?.let { ProfileStat("${it.size}", stringResource(R.string.gl_stat_posts)) { tab = ProfileTab.FEED } }),
                    actions = {
                        SyncTile(syncState, Modifier.weight(1f)) { if (incoming) social.acceptSync(id) else if (!synced) { requested = true; social.syncWith(id, p?.name.orEmpty()) } }
                        ActionTile(Icons.Rounded.ChatBubbleOutline, stringResource(R.string.gl_message), Modifier.weight(1f), enabled = p != null) { social.openDirect(id, onOpenChat) }
                        ActionTile(Icons.Rounded.IosShare, stringResource(R.string.gl_share), Modifier.weight(1f), enabled = p != null) { shareText(ctx, shareMsg) }
                        // The one type action for a person: their Pro profile, when they have one.
                        if (hasPro) ActionTile(Icons.Rounded.Work, stringResource(R.string.gl_pro_profile), Modifier.weight(1f)) { onOpenPro(id) }
                    },
                    extra = { if (!synced && !missing) Muted(p?.name?.substringBefore(' ')?.let { stringResource(R.string.g4_profile_sync_hint_named, it) } ?: stringResource(R.string.g4_profile_sync_hint)) })
                ProfileTabRow(universalTabs(ProfileKind.PERSON), tab, { tab = it }, Modifier.padding(top = 14.dp))
            }
            val rows = posts.rows
            when (tab) {
                // About is their professional profile, as far as they share it (QA BUG-058).
                ProfileTab.ABOUT -> item { com.bucks.app.ui.screens.pro.ProAboutTab(vm, id, p?.area.orEmpty(), p?.shortCode, p?.bio.orEmpty(), onOpenListing = { vm.open(com.bucks.app.ui.nav.Routes.listing(it)) }, onAddService = {}, onOpenChat = onOpenChat) }
                ProfileTab.MEDIA -> item { MyMediaTab(vm, personId = id) }
                ProfileTab.FILES -> item { com.bucks.app.ui.screens.MyFilesTab(vm, personId = id) }
                ProfileTab.RECS -> item { Muted(stringResource(R.string.gl_recs_person_note), Modifier.padding(horizontal = Gutter).padding(top = 12.dp)); com.bucks.app.ui.screens.MyRecommendationsTab(vm, { vm.open(it) }, personId = id) }
                else -> {
                    val shown = rows
                    if (posts.failed) item { LoadFailedBar(kept = !shown.isNullOrEmpty(), Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) { scope.launch { posts.load() } } }
                    if (shown == null) { if (!posts.failed) item { Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } } }
                    else if (shown.isEmpty()) item { Muted(stringResource(R.string.g4_profile_nothing), Modifier.padding(Gutter)) }
                    else items(shown, key = { it.id }) { r -> SocialPostCard(vm, r, onVote = { v -> scope.launch { posts.vote(r, v) } }, onComments = { comments = r.id }, onDelete = { social.deletePost(r.id); posts.rows = shown.filterNot { it.id == r.id } }) }
                }
            }
        }
    }
    comments?.let { c -> CommentsSheet(vm, c) { comments = null } }
    if (confirmBlock) AlertDialog(onDismissRequest = { confirmBlock = false }, title = { Text(p?.name?.let { stringResource(R.string.g4_profile_block_title_named, it) } ?: stringResource(R.string.g4_profile_block_title)) },
        text = { Text(stringResource(R.string.g4_profile_block_body)) },
        confirmButton = { TextButton({ confirmBlock = false; social.block(id); onBack() }) { Text(stringResource(R.string.g4_profile_block), color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton({ confirmBlock = false }) { Text(stringResource(R.string.g4_cancel)) } })
}

/** Gradient cover, avatar overlapping it, name, Bucks ID, area, bio and the counts. */
@Composable
private fun ProfileHeader(vm: BucksViewModel, name: String, code: String?, area: String, bio: String, synced: Int?, postCount: Int?, onSynced: () -> Unit,
                          photoUrl: String? = null, coverUrl: String? = null, editable: Boolean = false,
                          topStart: @Composable () -> Unit = {}, topEnd: @Composable () -> Unit = {}) {
    // My own header lets me change both pictures; anyone's opens them full screen.
    ProfileMediaHeader(vm, name, photoUrl, coverUrl, editable = editable, busy = if (editable) vm.social.mediaBusy else null,
        onPick = { slot, picked -> vm.social.setMyPicture(slot, picked) }, onRemove = { vm.social.clearMyPicture(it) },
        avatarSize = 92.dp, topStart = topStart, topEnd = topEnd)
    Column(Modifier.padding(horizontal = Gutter).padding(top = 8.dp)) {
        Text(name.ifBlank { " " }, style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold), modifier = Modifier.semantics { heading() })
        val meta = listOfNotNull(code?.let { stringResource(R.string.g4_profile_bucks_id, it) }, area.ifBlank { null }).joinToString(" · ")
        if (meta.isNotBlank()) Text(meta, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (bio.isNotBlank()) Text(bio, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(top = 10.dp))
        Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(24.dp)) {
            if (synced != null) Row(Modifier.clip(MaterialTheme.shapes.small).clickable(role = Role.Button, onClickLabel = stringResource(R.string.g4_profile_see_synced), onClick = onSynced).padding(vertical = 4.dp), verticalAlignment = Alignment.Bottom) {
                Text("$synced", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold)); Text(" " + pluralStringResource(R.plurals.g4_profile_synced_word, synced), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            if (postCount != null) Row(Modifier.padding(vertical = 4.dp), verticalAlignment = Alignment.Bottom) {
                Text("$postCount", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold)); Text(" " + pluralStringResource(R.plurals.g4_profile_posts_word, postCount), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
    }
}
