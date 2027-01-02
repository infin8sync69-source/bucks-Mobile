package com.bucks.app.ui.screens

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.heading
import androidx.compose.material.icons.outlined.*
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.ExploreBackend
import com.bucks.app.data.FeedRow
import com.bucks.app.data.ForYouItem
import com.bucks.app.data.ListingSuggestion
import com.bucks.app.data.Str
import com.bucks.app.data.listingPhoto
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.FileOpener
import com.bucks.app.ui.MediaViewer
import com.bucks.app.ui.ViewerMedia
import com.bucks.app.ui.ViewerVote
import com.bucks.app.ui.shareText
import com.bucks.app.ui.components.*
import com.bucks.app.ui.social.CommentsSheet
import com.bucks.app.ui.social.LocalOpenPerson
import com.bucks.app.ui.social.SocialPostCard
import com.bucks.app.ui.social.VotePill
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive

/*
 * Explore (the tab that was "For you"): a search bar, a row of pills, and a page per pill.
 *   All       the rich default: what the people I'm synced with recommend comes first, each with "Asha and 22 others recommended",
 *             then public posts; shops and products they recommend ride in a row at the top.
 *   Videos    only videos, laid out like a video site's home page: a wide thumbnail, then title, author and votes.
 *   Images    only photos, as a grid.
 *   Files     only documents, as a list.
 *   Places, Products   what my synced people recommend.
 * Anything opened goes full screen in one viewer that swipes (or steps, with the side arrows) to the next and previous piece of
 * content of that page. Arrows vote with one tap everywhere; the small box under a post takes a comment.
 */

/** One photo, video or document of a post. [poster]: the still frame saved beside a video when it was posted (null on older posts). */
private class PostMediaItem(val path: String, val mime: String, val poster: String?) {
    val isVideo get() = mime.startsWith("video/") || path.endsWith(".mp4", true)
    val isImage get() = !isVideo && (mime.startsWith("image/") || mime.isBlank())
    val isFile get() = !isVideo && !isImage
    val viewer get() = ViewerMedia.Stored("posts", path, if (isVideo) "video/mp4" else mime.ifBlank { "image/jpeg" })
}
private fun FeedRow.mediaItems(): List<PostMediaItem> = media.mapNotNull { e ->
    val o = e as? JsonObject ?: return@mapNotNull null
    val path = o["path"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
    PostMediaItem(path, o["mime"]?.jsonPrimitive?.contentOrNull.orEmpty(), o["poster"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() })
}
/** A piece of content in the viewer's order: the post it belongs to, which of the post's media it is, and the media. */
private class Flat(val post: FeedRow, val index: Int, val item: PostMediaItem)
private fun FeedRow.matches(kind: String) = when (kind) { "VIDEO" -> mediaItems().any { it.isVideo }; "IMAGE" -> mediaItems().any { it.isImage }; "FILE" -> mediaItems().any { it.isFile }; else -> true }
private fun FeedRow.headline(fallback: String) = body.lineSequence().firstOrNull { it.isNotBlank() }?.trim()?.take(120) ?: fallback

/**
 * What the assistant asked Explore or Discover to show (find_content): a filter (ALL, VIDEO, IMAGE, FILE, or PEOPLE for Discover) and the
 * words. Read once by the screen it opens, like [MapsPick].
 */
object ExploreHandoff {
    private var kind: String? = null; private var query: String? = null
    fun set(kind: String, query: String) { this.kind = kind; this.query = query }
    /** The pending (kind, words) if it is for [people] (Discover) or not (Explore), cleared on read. */
    fun take(people: Boolean): Pair<String, String>? { val k = kind ?: return null; if ((k == "PEOPLE") != people) return null; val q = query.orEmpty(); kind = null; query = null; return k to q }
}

@Composable
fun ExploreScreen(vm: BucksViewModel, onMenu: () -> Unit, onMessages: () -> Unit, onListing: (String) -> Unit, onFindPeople: () -> Unit) {
    val social = vm.social; val scope = rememberCoroutineScope(); val ctx = LocalContext.current; val focus = LocalFocusManager.current; val openPerson = LocalOpenPerson.current
    var kind by rememberSaveable { mutableStateOf("ALL") }; var q by rememberSaveable { mutableStateOf("") }
    var rows by remember { mutableStateOf<List<FeedRow>?>(null) }; var loading by remember { mutableStateOf(false) }
    var places by remember { mutableStateOf<List<ForYouItem>>(emptyList()) }
    var comments by remember { mutableStateOf<String?>(null) }; var viewing by remember { mutableStateOf<Int?>(null) }
    var activeVideo by remember { mutableStateOf<Flat?>(null) }
    var videoMinimized by remember { mutableStateOf(false) }
    val postKind = if (kind == "VIDEO" || kind == "IMAGE" || kind == "FILE") kind else "ALL"
    LaunchedEffect(Unit) { ExploreHandoff.take(people = false)?.let { (k, w) -> kind = k; q = w.take(60) } }
    // Phase 1b (B3, switch app_explore_v2): explore_v2 with a Nearby tab (public and local posts near me, not from syncs) and
    // "Popular near you" from the server (POPULAR posts, popular_pages_near). Off, or if explore_v2 fails, Explore is today's.
    val v2On = com.bucks.app.data.Features.has(com.bucks.app.data.Features.EXPLORE_V2)
    var v2Failed by remember { mutableStateOf(false) }
    val v2 = v2On && !v2Failed
    val scopeKey = if (kind == "NEARBY") "NEARBY" else "RECOMMENDED"
    var popularPosts by remember { mutableStateOf<List<FeedRow>>(emptyList()) }
    // Posts for the chosen pill and the typed words, after a short pause while typing. The old list stays up until the new one arrives.
    // The last load failed (offline): Explore says so with Try again and keeps what it showed (QA BUG-029).
    var failed by remember { mutableStateOf(false) }; var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(social.me?.id, postKind, q, scopeKey, v2, retry) {
        if (social.me == null) return@LaunchedEffect
        if (q.isNotBlank()) delay(350)
        loading = true
        val viaV2 = if (v2) runCatching { com.bucks.app.data.Phase1b.exploreV2(scopeKey, postKind, q, social.here).map { it.toFeedRow() } }.onFailure { v2Failed = true }.getOrNull() else null
        val loaded = viaV2 ?: runCatching { ExploreBackend.posts(postKind, q, social.here, social.me?.id) }.getOrElse { failed = true; loading = false; return@LaunchedEffect }
        failed = false
        val got = loaded.filter { it.matches(postKind) }
        // Nothing from my syncs: the server's most-recommended posts nearby, labelled "Popular near you".
        popularPosts = if (viaV2 != null && scopeKey == "RECOMMENDED" && got.none { it.recommenders > 0 })
            runCatching { com.bucks.app.data.Phase1b.exploreV2("POPULAR", postKind, q, social.here).map { it.toFeedRow() } }.getOrDefault(emptyList()).filter { p -> got.none { it.id == p.id } } else emptyList()
        rows = got; loading = false; viewing = null
        runCatching { social.namesFor(got.map { it.authorId }) }
    }
    LaunchedEffect(social.me?.id) { if (social.me != null) places = runCatching { ExploreBackend.places() }.getOrDefault(emptyList()) }
    // People you may know (QA BUG-086): a row inside All for adults with fewer than 5 syncs (ExplorePeople); a failed read leaves it out.
    LaunchedEffect(social.me?.id) { if (social.me != null) social.refreshSuggestionsQuietly() }
    val (pymk, notNow) = rememberExplorePeople(vm)
    LaunchedEffect(pymk.map { it.id }) { if (pymk.isNotEmpty()) runCatching { social.namesFor(pymk.map { it.id }) } }
    val showPeople = kind == "ALL" && q.isBlank() && pymk.isNotEmpty()
    // Cold start (spec v1.1 §6b): with no recommendation from my syncs, "Popular near you" shows pages near me ranked by the server
    // (suggest_listings: ↑ − ↓, then distance), labelled as not coming from syncs. explore()'s other posts are public posts, newest first.
    var popular by remember { mutableStateOf<List<ListingSuggestion>>(emptyList()) }
    LaunchedEffect(social.me?.id, v2) { if (social.me != null) popular = ((if (v2) runCatching { com.bucks.app.data.Phase1b.popularPagesNear(social.here).map { ListingSuggestion(it.id, it.kind, it.title, it.category, it.area, 0, it.distanceM) } }.getOrNull() else null)
        ?: runCatching { Backend.suggestListings(social.here) }.getOrDefault(emptyList())).filter { it.kind == "BUSINESS" || it.kind == "SKILL" || it.kind == "ASSET" } }
    fun vote(p: FeedRow, v: Int) { val me = social.me?.id ?: return
        val cur = rows?.firstOrNull { it.id == p.id } ?: popularPosts.firstOrNull { it.id == p.id } ?: return; val prev = cur.myVote ?: 0; val next = if (prev == v) 0 else v
        // The arrow answers at once; the server call follows, and a failure puts the numbers back.
        fun shift(from: Int, to: Int) { rows = rows?.map { if (it.id != p.id) it else it.copy(myVote = to.takeIf { n -> n != 0 }, up = it.up - (if (from == 1) 1 else 0) + (if (to == 1) 1 else 0), down = it.down - (if (from == -1) 1 else 0) + (if (to == -1) 1 else 0)) }; popularPosts = popularPosts.map { if (it.id != p.id) it else it.copy(myVote = to.takeIf { n -> n != 0 }, up = it.up - (if (from == 1) 1 else 0) + (if (to == 1) 1 else 0), down = it.down - (if (from == -1) 1 else 0) + (if (to == -1) 1 else 0)) } }
        shift(prev, next)
        scope.launch { runCatching { Backend.vote(p.id, me, next) }.onFailure { shift(next, prev); vm.toast(Str.get(R.string.g5_something_wrong)) } } }

    // Order is the server's: explore() puts what my synced people recommended first (most recommended), then other public posts.
    // No client-side re-sort (spec v1.1 §6a: sorting one loaded page is not "most recommended").
    val list = rows.orEmpty()
    // Everything the viewer can step through on this page: the page's kind of media, in the order the page shows it.
    val flat = list.flatMap { p -> p.mediaItems().mapIndexed { i, m -> Flat(p, i, m) } }.filter { when (kind) { "VIDEO" -> it.item.isVideo; "IMAGE" -> it.item.isImage; else -> it.item.isVideo || it.item.isImage } }
    fun openMedia(p: FeedRow, index: Int) { flat.indexOfFirst { it.post.id == p.id && it.index == index }.takeIf { it >= 0 }?.let { viewing = it } }
    val placeKind = when (kind) { "PLACES" -> "LISTING"; "PRODUCTS" -> "PRODUCT"; else -> null }
    val shownPlaces = places.filter { (placeKind == null || it.kind == placeKind) && (q.isBlank() || it.title.contains(q.trim(), true) || it.subtitle.contains(q.trim(), true)) }

    val showExpandedPlayer = activeVideo != null && !videoMinimized && kind == "VIDEO"
    val showMiniBar = activeVideo != null && (videoMinimized || kind != "VIDEO")
    val tabInset = LocalTabBarInset.current
    val listBottom = tabInset + (if (showMiniBar) 92.dp else 24.dp)

    Box(Modifier.fillMaxSize()) {
    ContentColumn(Modifier.fillMaxHeight()) {
        // Explore board: large title, a soft search pill, then the kind pills (exclusive, filled ink when on).
        GlassLargeTitle(stringResource(R.string.g3_foryou_title)) {
            InboxButton(social.unread, onMessages)
        }
        Muted(stringResource(R.string.gl_explore_sub), Modifier.padding(horizontal = Gutter).padding(bottom = 8.dp))
        val hint = stringResource(R.string.r1_explore_search_hint)
        GlassSurface(
            modifier = Modifier.padding(horizontal = Gutter).padding(bottom = 10.dp).fillMaxWidth().heightIn(min = 52.dp),
            tier = GlassTier.REGULAR,
            shape = CircleShape,
            elevated = false
        ) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Search, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurface)
                Spacer(Modifier.width(10.dp))
                androidx.compose.foundation.text.BasicTextField(
                    q, { q = it.take(60) },
                    Modifier.weight(1f).padding(vertical = 12.dp).semantics { contentDescription = hint },
                    singleLine = true,
                    textStyle = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurface),
                    cursorBrush = androidx.compose.ui.graphics.SolidColor(MaterialTheme.colorScheme.primary),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
                    decorationBox = { inner ->
                        Box {
                            if (q.isEmpty()) Text(hint, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium), color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            inner()
                        }
                    }
                )
                if (q.isNotEmpty()) IconButton({ q = "" }) { Icon(Icons.Rounded.Close, stringResource(R.string.g3_cd_clear), Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
            }
        }
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = Gutter), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            (listOf(Triple("ALL", stringResource(R.string.g3_foryou_all), Icons.Rounded.AutoAwesome)) + (if (v2) listOf(Triple("NEARBY", stringResource(R.string.gl_nearby), Icons.Rounded.NearMe)) else emptyList()) + listOf(Triple("VIDEO", stringResource(R.string.r1_explore_videos), Icons.Rounded.PlayCircleOutline),
                Triple("IMAGE", stringResource(R.string.r1_explore_images), Icons.Rounded.Image), Triple("FILE", stringResource(R.string.r1_explore_files), Icons.Rounded.Description),
                Triple("PLACES", stringResource(R.string.g3_foryou_places), Icons.Rounded.Storefront), Triple("PRODUCTS", stringResource(R.string.g3_foryou_products), Icons.Rounded.ShoppingBag)))
                .forEach { (k, label, icon) -> Chip(label, selected = kind == k, icon = icon) { kind = k; com.bucks.app.data.Analytics.log(com.bucks.app.data.Analytics.EXPLORE_FILTER, "kind" to k) } }
        }
        if (loading && placeKind == null) LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal = Gutter).height(2.dp)) else Spacer(Modifier.height(2.dp))
        val s by vm.state.collectAsState()
        var inviteGap by remember { mutableStateOf<com.bucks.app.ui.SearchGap?>(null) }
        inviteGap?.let { gap ->
            ContextualInviteSheet(
                gap = gap,
                shortCode = vm.social.me?.shortCode.orEmpty(),
                uuid = vm.social.me?.id.orEmpty(),
                onDismiss = { inviteGap = null },
                onToast = { vm.toast(it) },
            )
        }
        val empty: @Composable (String) -> Unit = { what ->
            val gap = com.bucks.app.ui.SearchGapClassifier.classify(
                surface = "EXPLORE",
                area = s.hereLabel ?: vm.social.me?.area ?: s.user?.area,
            )
            ExploreEmpty(
                text = if (q.isNotBlank()) stringResource(R.string.r1_explore_no_results, q.trim()) else what,
                searching = q.isNotBlank(),
                onFindPeople = onFindPeople,
                inviteGap = gap,
                onInvite = { inviteGap = gap },
            )
        }
        if (failed && placeKind == null) LoadFailedBar(kept = !rows.isNullOrEmpty(), Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) { retry++ }
        if (showExpandedPlayer) {
            val av = activeVideo!!
            val livePost = rows?.firstOrNull { it.id == av.post.id } ?: av.post
            ExplorePinnedPlayer(
                vm = vm,
                post = livePost,
                item = av.item,
                onMinimize = { videoMinimized = true },
                onClose = { activeVideo = null; videoMinimized = false },
                onFullscreen = {
                    val idx = flat.indexOfFirst { it.item.path == av.item.path }
                    if (idx >= 0) viewing = idx
                },
                onVote = { vote(livePost, it) },
                onComments = { comments = livePost.id },
                onPerson = { openPerson(livePost.authorId) },
                onListing = onListing,
            )
        }
        when {
            failed && placeKind == null && rows.isNullOrEmpty() -> Spacer(Modifier.height(1.dp))
            placeKind != null -> if (shownPlaces.isEmpty()) empty(stringResource(if (kind == "PLACES") R.string.r1_explore_no_places else R.string.r1_explore_no_products))
                else LazyColumn(contentPadding = PaddingValues(top = 8.dp, bottom = listBottom)) { items(shownPlaces, key = { it.kind + it.id }) { r -> PlaceRow(vm, r) { r.listingId?.let(onListing) } } }
            rows == null -> Spacer(Modifier.height(1.dp))
            kind == "VIDEO" -> if (flat.isEmpty()) empty(stringResource(R.string.r1_explore_no_videos))
                else {
                    val queue = if (showExpandedPlayer) flat.filterNot { it.item.path == activeVideo?.item?.path } else flat
                    LazyColumn(contentPadding = PaddingValues(top = 10.dp, bottom = listBottom)) {
                        if (showExpandedPlayer && queue.isNotEmpty()) {
                            item(key = "up-next") {
                                Text(
                                    "Up next",
                                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold),
                                    modifier = Modifier.padding(start = Gutter, end = Gutter, bottom = 10.dp).semantics { heading() }
                                )
                            }
                        }
                        items(queue, key = { it.item.path }) { f ->
                            VideoCard(
                                vm, f.post, f.item,
                                onOpen = { activeVideo = f; videoMinimized = false },
                                onVote = { vote(f.post, it) },
                                onPerson = { openPerson(f.post.authorId) },
                                onComments = { comments = f.post.id }
                            )
                        }
                    }
                }
            kind == "IMAGE" -> if (flat.isEmpty()) empty(stringResource(R.string.r1_explore_no_images))
                else LazyVerticalGrid(GridCells.Fixed(3), contentPadding = PaddingValues(start = 2.dp, end = 2.dp, top = 8.dp, bottom = listBottom), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    itemsIndexed(flat, key = { _, f -> f.item.path }) { i, f ->
                        Box(Modifier.aspectRatio(1f).clickable(onClickLabel = stringResource(R.string.g2_cd_view_full_screen)) { viewing = i }) {
                            SignedImage(vm, "posts", f.item.path, Modifier.fillMaxSize())
                            if (f.post.recommenders > 0) Row(Modifier.align(Alignment.BottomStart).padding(4.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 6.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.ArrowUpward, null, Modifier.size(11.dp), tint = Color.White); Text(" ${f.post.recommenders}", color = Color.White, style = MaterialTheme.typography.labelSmall) }
                        } } }
            kind == "FILE" -> { val files = list.flatMap { p -> p.mediaItems().filter { it.isFile }.map { p to it } }
                if (files.isEmpty()) empty(stringResource(R.string.r1_explore_no_files))
                else LazyColumn(contentPadding = PaddingValues(top = 8.dp, bottom = listBottom)) { items(files, key = { it.second.path }) { (p, m) ->
                    val ext = m.path.substringAfterLast('.', "").uppercase().take(5); val name = p.headline(stringResource(R.string.r1_explore_file_by, p.listingTitle ?: p.authorName))
                    val opening = stringResource(R.string.g5_opening); val cantOpen = stringResource(R.string.g5_cant_open_file)
                    ListRow(name, listOfNotNull(ext.ifBlank { null }, p.listingTitle ?: p.authorName, ago(p.createdAt)).joinToString(" · "),
                        leading = { Avatar(icon = if (m.mime == "application/pdf") Icons.Rounded.PictureAsPdf else Icons.Rounded.InsertDriveFile, size = 44) },
                        trailing = { if (p.recommenders > 0) VoteMark(p.recommenders, 0) },
                        onClick = { scope.launch { vm.toast(opening); if (!FileOpener.open(ctx, social, "posts", m.path, name + (if (ext.isNotBlank()) ".${ext.lowercase()}" else ""), m.mime)) vm.toast(cantOpen) } })
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant) } } }
            else -> if (list.isEmpty() && shownPlaces.isEmpty() && popular.isEmpty() && !showPeople) empty(stringResource(R.string.r1_explore_empty_body))
                else LazyColumn(contentPadding = PaddingValues(top = 8.dp, bottom = listBottom)) {
                    // Shops, pros and products my people recommend: a row of cards above the posts.
                    if (shownPlaces.isNotEmpty()) {
                        item(key = "places-title") { Text(stringResource(R.string.r1_explore_from_people), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(start = Gutter, end = Gutter, top = 6.dp, bottom = 8.dp)) }
                        item(key = "places") { LazyRow(contentPadding = PaddingValues(horizontal = Gutter), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            items(shownPlaces, key = { it.kind + it.id }) { r -> PlaceCard(vm, r) { r.listingId?.let(onListing) } } } }
                        item(key = "places-gap") { Spacer(Modifier.height(10.dp)) }
                    }
                    if (showPeople) item(key = "people-may-know") { ExplorePeopleRow(vm, pymk, notNow) }
                    val fromSyncs = list.filter { it.recommenders > 0 }; val others = list.filter { it.recommenders <= 0 }
                    if (kind == "NEARBY") item(key = "nearby-note") { Muted(stringResource(R.string.gl_nearby_note), Modifier.padding(horizontal = Gutter, vertical = 4.dp)) }
                    if (kind == "ALL" && fromSyncs.isEmpty() && popular.isNotEmpty() && q.isBlank()) {
                        item(key = "popular-title") { Column(Modifier.padding(start = Gutter, end = Gutter, top = 6.dp, bottom = 4.dp)) {
                            Text(stringResource(R.string.gl_popular_near), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold), modifier = Modifier.semantics { heading() })
                            Muted(stringResource(R.string.gl_popular_near_note)) } }
                        items(popular.take(8), key = { "pop-" + it.id }) { l -> PopularRow(l) { onListing(l.id) } }
                        items(popularPosts, key = { "popp-" + it.id }) { p -> SocialPostCard(vm, p, onVote = { vote(p, it) }, onComments = { comments = p.id }, onDelete = { social.deletePost(p.id); rows = rows?.filterNot { it.id == p.id }; popularPosts = popularPosts.filterNot { it.id == p.id } }, onOpenMedia = { i -> openMedia(p, i) }) }
                        item(key = "popular-gap") { Spacer(Modifier.height(12.dp)) }
                    }
                    items(fromSyncs, key = { it.id }) { p ->
                        SocialPostCard(vm, p, onVote = { vote(p, it) }, onComments = { comments = p.id }, onDelete = { social.deletePost(p.id); rows = rows?.filterNot { it.id == p.id }; popularPosts = popularPosts.filterNot { it.id == p.id } }, onOpenMedia = { i -> openMedia(p, i) },
                            header = { RecommendedBy(p.recommenderName, p.recommenders) })
                    }
                    if (others.isNotEmpty() && fromSyncs.isNotEmpty() || (others.isNotEmpty() && popular.isNotEmpty() && q.isBlank())) item(key = "public-title") {
                        Text(stringResource(R.string.gl_public_posts), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold), modifier = Modifier.padding(start = Gutter, end = Gutter, top = 10.dp, bottom = 4.dp).semantics { heading() }) }
                    items(others, key = { it.id }) { p ->
                        SocialPostCard(vm, p, onVote = { vote(p, it) }, onComments = { comments = p.id }, onDelete = { social.deletePost(p.id); rows = rows?.filterNot { it.id == p.id }; popularPosts = popularPosts.filterNot { it.id == p.id } }, onOpenMedia = { i -> openMedia(p, i) },
                            header = if (p.recommenders > 0) ({ RecommendedBy(p.recommenderName, p.recommenders) }) else null)
                    }
                }
        }
    }
    if (showMiniBar) {
        val mv = activeVideo!!
        val who = mv.post.listingTitle ?: mv.post.authorName
        val title = mv.post.headline(stringResource(R.string.r1_explore_video_by, who))
        GlassSurface(
            modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                .padding(bottom = tabInset)
                .padding(horizontal = Gutter, vertical = 10.dp)
                .clickable { kind = "VIDEO"; videoMinimized = false },
            tier = GlassTier.THICK,
            shape = androidx.compose.foundation.shape.RoundedCornerShape(18.dp),
            elevated = true
        ) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(
                    Modifier.size(width = 64.dp, height = 38.dp)
                        .clip(androidx.compose.foundation.shape.RoundedCornerShape(8.dp))
                        .background(Brush.linearGradient(listOf(Color(0xFF2B1B4D), Color(0xFF0E0A18)))),
                    contentAlignment = Alignment.Center
                ) {
                    if (!mv.item.poster.isNullOrBlank()) SignedImage(vm, "posts", mv.item.poster, Modifier.fillMaxSize())
                    Icon(Icons.Rounded.PlayArrow, null, Modifier.size(18.dp), tint = Color.White)
                }
                Column(Modifier.weight(1f)) {
                    Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Muted(who, maxLines = 1)
                }
                IconButton({ kind = "VIDEO"; videoMinimized = false }) {
                    Icon(Icons.Rounded.KeyboardArrowUp, "Expand video")
                }
                IconButton({ activeVideo = null; videoMinimized = false }) {
                    Icon(Icons.Rounded.Close, "Close video")
                }
            }
        }
    }
    }
    comments?.let { id -> CommentsSheet(vm, id) { comments = null } }
    viewing?.takeIf { it in flat.indices }?.let { start ->
        LaunchedEffect(Unit) { com.bucks.app.data.Analytics.log(com.bucks.app.data.Analytics.EXPLORE_OPEN, "kind" to kind) }
        MediaViewer(vm, flat.map { it.item.viewer }, start = start,
            titleAt = { i -> flat.getOrNull(i)?.post?.let { it.listingTitle ?: it.authorName } },
            voteAt = { i -> flat.getOrNull(i)?.post?.let { fp -> (rows?.firstOrNull { it.id == fp.id } ?: fp).let { now -> ViewerVote(now.up, now.down, now.myVote ?: 0) { v -> vote(now, v) } } } }) { viewing = null }
    }
}

/** A page near me in "Popular near you": name, category, ↑ % from its votes is not in suggest_listings, so category and distance only. */
@Composable
private fun PopularRow(l: ListingSuggestion, onOpen: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onOpen).padding(horizontal = Gutter, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(44.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(14.dp)).background(MaterialTheme.colorScheme.onSurface), contentAlignment = Alignment.Center) {
            Text(initials(l.title.ifBlank { "?" }), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.surface) }
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(l.title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Muted(listOfNotNull(l.category.ifBlank { null }, l.area.ifBlank { null }, l.distanceM?.let { com.bucks.app.ui.formatDistance(it) }).joinToString(" · "), maxLines = 1)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** "Asha and 22 others recommended": one of the people I'm synced with, by name, and how many more of them. Without a name, the count alone. */
@Composable
fun RecommendedBy(name: String?, count: Int, modifier: Modifier = Modifier) {
    if (count <= 0) return
    // Under-18 viewers see the count only, never who recommended (spec v1.2 strict rules). Leaving minors' own votes out of the
    // count is the server's job (explore / for_you_named, backend 1b).
    val first = (if (LocalViewerIsMinor.current) null else name)?.trim()?.substringBefore(' ')?.takeIf { it.isNotBlank() }
    val text = when { first == null -> pluralStringResource(R.plurals.g3_foryou_recommended_by, count, count); count == 1 -> stringResource(R.string.r1_rec_name, first)
        else -> pluralStringResource(R.plurals.r1_rec_name_others, count - 1, first, count - 1) }
    // Brief 5: the pill shows "↑ Zeenath" or "↑ Zeenath +2" so it is never clipped; the full sentence is what TalkBack reads.
    val short = com.bucks.app.ui.social.FeedPolish.recommendPill(first, count) ?: return
    Row(modifier.clip(CircleShape).background(MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.6f)).semantics(mergeDescendants = true) { contentDescription = text }.padding(horizontal = 10.dp, vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.ArrowUpward, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.primary)
        Text(" $short", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onPrimaryContainer, maxLines = 1, softWrap = false)
    }
}

private object ExplorePosterCache {
    private val ram = LruCache<String, Pair<Bitmap, Int>>(40)

    fun get(key: String): Pair<Bitmap, Int>? = ram.get(key)
    fun put(key: String, bmp: Bitmap, durSec: Int) { ram.put(key, bmp to durSec) }

    fun fileFor(cacheDir: File, key: String): File {
        val dir = File(cacheDir, "bucks-posters").apply { mkdirs() }
        val safe = key.replace('/', '_').replace(':', '_')
        return File(dir, "$safe.jpg")
    }

    fun clock(sec: Int): String {
        val s = sec.coerceAtLeast(0)
        val h = s / 3600; val m = (s % 3600) / 60; val r = s % 60
        return if (h > 0) "%d:%02d:%02d".format(h, m, r) else "%d:%02d".format(m, r)
    }
}

/** In-place pinned 16:9 video stage inside Explore with compact actions and local shop CTA. */
@Composable
private fun ExplorePinnedPlayer(
    vm: BucksViewModel,
    post: FeedRow,
    item: PostMediaItem,
    onMinimize: () -> Unit,
    onClose: () -> Unit,
    onFullscreen: () -> Unit,
    onVote: (Int) -> Unit,
    onComments: () -> Unit,
    onPerson: () -> Unit,
    onListing: (String) -> Unit,
) {
    val ctx = LocalContext.current
    val hasPage = !post.listingId.isNullOrBlank()
    val pageId = post.listingId.orEmpty()
    val who = post.listingTitle ?: post.authorName
    val title = post.headline(stringResource(R.string.r1_explore_video_by, who))
    val videoUrl by produceState<String?>(null, item.path) {
        value = runCatching { vm.social.fileUrl("posts", item.path) }.getOrNull()
    }
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface)) {
        Box(
            Modifier.fillMaxWidth().aspectRatio(16f / 9f).background(Color.Black),
            contentAlignment = Alignment.Center
        ) {
            val u = videoUrl
            if (u != null) {
                MomentVideo(u, paused = false, modifier = Modifier.fillMaxSize(), loop = false, showControls = true, onFullscreen = onFullscreen)
            } else {
                if (!item.poster.isNullOrBlank()) SignedImage(vm, "posts", item.poster, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                CircularProgressIndicator(Modifier.size(28.dp), color = Color.White, strokeWidth = 2.5.dp)
            }
            Row(
                Modifier.align(Alignment.TopEnd).padding(8.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                IconButton(
                    onClick = onMinimize,
                    modifier = Modifier.size(34.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.56f))
                ) { Icon(Icons.Rounded.KeyboardArrowDown, "Minimize player", Modifier.size(20.dp), tint = Color.White) }
                IconButton(
                    onClick = onClose,
                    modifier = Modifier.size(34.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.56f))
                ) { Icon(Icons.Rounded.Close, "Close player", Modifier.size(18.dp), tint = Color.White) }
            }
        }
        Column(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.clip(CircleShape).clickable { if (hasPage) onListing(pageId) else onPerson() }) {
                    Avatar(initials(who.ifBlank { "?" }), size = 34, photoUrl = vm.social.photoOf(post.authorId))
                }
                Column(Modifier.weight(1f)) {
                    Text(title, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Muted(listOfNotNull(who, ago(post.createdAt), post.area.ifBlank { null }).joinToString(" · "), maxLines = 1)
                }
            }
            Row(
                Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                VotePill(post.myVote ?: 0, post.up, post.down, onVote = onVote)
                SmallButton(if (post.comments > 0) "Comments (${post.comments})" else "Comments", tonal = true, onClick = onComments)
                val sharer = com.bucks.app.ui.social.LocalShare.current
                SmallButton(stringResource(R.string.g8_share), tonal = true) {
                    sharer(postShareTarget(post).copy(external = "$title · $who"))
                }
                if (hasPage) {
                    Button(
                        onClick = { onListing(pageId) },
                        shape = CircleShape,
                        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 0.dp),
                        modifier = Modifier.heightIn(min = 38.dp)
                    ) {
                        Icon(Icons.Rounded.Storefront, null, Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("Open shop", style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold))
                    }
                }
            }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    }
}

/** A video the way a video site lists it: 16:9 thumbnail (poster JPEG, or cached frame fallback), duration pill, play mark, title & votes. */
@Composable
private fun VideoCard(vm: BucksViewModel, p: FeedRow, m: PostMediaItem, onOpen: () -> Unit, onVote: (Int) -> Unit, onPerson: () -> Unit, onComments: () -> Unit) {
    var showRecommenders by remember { mutableStateOf(false) }
    if (showRecommenders) com.bucks.app.ui.social.RecommendersSheet(vm, p.id, p.up, p.myVote ?: 0) { showRecommenders = false }
    val ctx = LocalContext.current
    val openListing = com.bucks.app.ui.social.LocalOpenListing.current
    val hasPage = !p.listingId.isNullOrBlank(); val pageId = p.listingId.orEmpty()
    val who = p.listingTitle ?: p.authorName; val title = p.headline(stringResource(R.string.r1_explore_video_by, who))
    val posterUrl by produceState<String?>(null, m.poster) {
        value = m.poster?.let { runCatching { vm.social.fileUrl("posts", it) }.getOrNull() }
    }
    val fallback by produceState<Pair<Bitmap, Int>?>(null, m.path, m.poster) {
        if (!m.poster.isNullOrBlank()) { value = null; return@produceState }
        ExplorePosterCache.get(m.path)?.let { value = it; return@produceState }
        val disk = ExplorePosterCache.fileFor(ctx.cacheDir, m.path)
        val cachedBmp = withContext(Dispatchers.IO) {
            if (disk.exists()) runCatching { BitmapFactory.decodeFile(disk.absolutePath) }.getOrNull() else null
        }
        if (cachedBmp != null) {
            val entry = cachedBmp to 0
            ExplorePosterCache.put(m.path, cachedBmp, 0)
            value = entry
            return@produceState
        }
        val videoUrl = runCatching { vm.social.fileUrl("posts", m.path) }.getOrNull() ?: return@produceState
        val extracted = withContext(Dispatchers.IO) {
            val r = MediaMetadataRetriever()
            try {
                r.setDataSource(videoUrl, emptyMap())
                val durMs = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                val durSec = (durMs / 1000L).toInt().coerceAtLeast(0)
                val atUs = if (durMs > 1000L) 500_000L else 0L
                val raw = r.getFrameAtTime(atUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: r.frameAtTime
                if (raw == null) null else {
                    val scale = 640f / maxOf(raw.width, raw.height).coerceAtLeast(1)
                    val scaled = if (scale < 1f) Bitmap.createScaledBitmap(raw, (raw.width * scale).toInt().coerceAtLeast(1), (raw.height * scale).toInt().coerceAtLeast(1), true) else raw
                    runCatching {
                        val bos = ByteArrayOutputStream()
                        scaled.compress(Bitmap.CompressFormat.JPEG, 76, bos)
                        disk.writeBytes(bos.toByteArray())
                    }
                    scaled to durSec
                }
            } catch (_: Throwable) {
                null
            } finally {
                runCatching { r.release() }
            }
        }
        if (extracted != null) {
            ExplorePosterCache.put(m.path, extracted.first, extracted.second)
            value = extracted
        }
    }
    Column(Modifier.fillMaxWidth().padding(bottom = 20.dp)) {
        Box(
            Modifier.fillMaxWidth().aspectRatio(16f / 9f)
                .background(Brush.linearGradient(listOf(Color(0xFF2B1B4D), Color(0xFF0E0A18))))
                .clickable(onClickLabel = stringResource(R.string.g2_cd_play_video), onClick = onOpen),
            contentAlignment = Alignment.Center
        ) {
            when {
                posterUrl != null -> AsyncImage(posterUrl, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                fallback != null -> Image(fallback!!.first.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            }
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.45f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.34f))))
            Box(Modifier.size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.58f)), contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.PlayArrow, null, Modifier.size(34.dp), tint = Color.White)
            }
            val dur = fallback?.second ?: 0
            if (dur > 0) {
                Text(
                    ExplorePosterCache.clock(dur),
                    style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.Bold),
                    color = Color.White,
                    modifier = Modifier.align(Alignment.BottomEnd).padding(10.dp)
                        .clip(androidx.compose.foundation.shape.RoundedCornerShape(6.dp))
                        .background(Color.Black.copy(alpha = 0.72f))
                        .padding(horizontal = 8.dp, vertical = 3.dp)
                )
            }
        }
        Row(Modifier.padding(start = Gutter, end = 8.dp, top = 10.dp), verticalAlignment = Alignment.Top) {
            Box(Modifier.clip(CircleShape).clickable(onClickLabel = stringResource(R.string.g1_cd_open_profile_of, who)) {
                if (hasPage) openListing(pageId) else onPerson()
            }) { Avatar(initials(who.ifBlank { "?" }), size = 38, photoUrl = vm.social.photoOf(p.authorId)) }
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(title, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), maxLines = 2, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.clip(MaterialTheme.shapes.small).clickable { if (hasPage) openListing(pageId) else onPerson() })
                Text(listOfNotNull(who, ago(p.createdAt), p.area.ifBlank { null }).joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.clip(MaterialTheme.shapes.small).clickable { if (hasPage) openListing(pageId) else onPerson() })
                if (hasPage && p.authorName.isNotBlank()) {
                    Text("by ${p.authorName}", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.clip(MaterialTheme.shapes.small).clickable(onClick = onPerson))
                }
                if (p.recommenders > 0) RecommendedBy(p.recommenderName, p.recommenders, Modifier.padding(top = 6.dp))
                com.bucks.app.ui.social.RecommendersLink(p.up, Modifier.padding(top = 2.dp)) { showRecommenders = true }
            }
        }
        Row(Modifier.padding(start = Gutter, end = Gutter, top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            VotePill(p.myVote ?: 0, p.up, p.down, onVote = onVote)
            Row(Modifier.padding(start = 6.dp).clip(CircleShape).clickable(onClick = onComments).minimumInteractiveComponentSize().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.ChatBubbleOutline, pluralStringResource(R.plurals.g1_cd_comments, p.comments, p.comments), Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                if (p.comments > 0) Text(" ${p.comments}", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
    }
}

/** A thumbnail for a recommended shop, product, or post: posts use signed bucket URLs; pages/products use public listing-media URLs. */
@Composable
private fun PlaceThumb(vm: BucksViewModel, item: ForYouItem, modifier: Modifier) {
    Box(modifier.background(MaterialTheme.colorScheme.primaryContainer), contentAlignment = Alignment.Center) {
        Icon(placeIcon(item.kind), null, Modifier.size(28.dp), tint = MaterialTheme.colorScheme.onPrimaryContainer)
        val raw = item.photoUrl?.trim()?.takeIf { it.isNotBlank() }
        when {
            raw == null -> {}
            item.kind == "POST" && !raw.startsWith("http", ignoreCase = true) -> SignedImage(vm, "posts", raw, Modifier.fillMaxSize())
            else -> Backend.listingPhoto(raw)?.let { url -> AsyncImage(url, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
        }
    }
}

/** A shop, pro or product my people recommend, as a card in the row at the top of Explore. */
@Composable
private fun PlaceCard(vm: BucksViewModel, r: ForYouItem, onClick: () -> Unit) =
    Surface(onClick = onClick, shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.width(232.dp)) {
        Column {
            PlaceThumb(vm, r, Modifier.fillMaxWidth().height(118.dp))
            Column(Modifier.padding(12.dp)) {
                Text(r.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(r.subtitle.ifBlank { " " }, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                RecommendedBy(r.recommenderName, r.recommenders, Modifier.padding(top = 8.dp))
            }
        }
    }

@Composable
private fun PlaceRow(vm: BucksViewModel, r: ForYouItem, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = Gutter, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        PlaceThumb(vm, r, Modifier.size(64.dp).clip(MaterialTheme.shapes.medium))
        Column(Modifier.weight(1f).padding(start = 14.dp)) {
            Text(r.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (r.subtitle.isNotBlank()) Muted(r.subtitle, maxLines = 1)
            RecommendedBy(r.recommenderName, r.recommenders, Modifier.padding(top = 6.dp))
        }
    }
    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
}
private fun placeIcon(kind: String): ImageVector = if (kind == "PRODUCT") Icons.Rounded.ShoppingBag else Icons.Rounded.Storefront

@Composable
private fun ExploreEmpty(
    text: String,
    searching: Boolean,
    onFindPeople: () -> Unit,
    inviteGap: com.bucks.app.ui.SearchGap,
    onInvite: () -> Unit,
) = Column(Modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
    Icon(if (searching) Icons.Rounded.SearchOff else Icons.Rounded.Explore, null, Modifier.size(40.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
    Text(if (searching) text else stringResource(R.string.r1_explore_empty_title), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
    if (!searching) {
        Muted(text, Modifier.padding(top = 4.dp), align = androidx.compose.ui.text.style.TextAlign.Center)
        SmallButton(stringResource(R.string.g3_foryou_find_people), Modifier.padding(top = 14.dp), tonal = true, onClick = onFindPeople)
    }
    SearchGapInviteCard(
        gap = inviteGap,
        modifier = Modifier.padding(top = 16.dp),
        showHeadline = false,
        onInvite = onInvite,
    )
}
