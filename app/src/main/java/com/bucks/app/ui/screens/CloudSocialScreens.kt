package com.bucks.app.ui.screens

import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource
import com.bucks.app.R
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.outlined.Inbox
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.AudioAttributes
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import coil.compose.AsyncImage
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.Social
import com.bucks.app.ui.components.*
import com.bucks.app.ui.shareText
import com.bucks.app.ui.theme.status
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/* ---------- shared bits ---------- */

/** "2m", "3h", "Yesterday", "12 Mar" from an ISO timestamp. */
fun ago(iso: String): String = runCatching {
    val t = Instant.parse(iso.replace(" ", "T").let { if (it.endsWith("Z") || it.contains("+")) it else it + "Z" }); val s = (Instant.now().epochSecond - t.epochSecond).coerceAtLeast(0)
    when { s < 60 -> Str.get(R.string.g2_ago_now); s < 3600 -> Str.get(R.string.g2_ago_min, (s / 60).toInt()); s < 86400 -> Str.get(R.string.g2_ago_hours, (s / 3600).toInt()); s < 172800 -> Str.get(R.string.g2_ago_yesterday); else -> DateTimeFormatter.ofPattern("d MMM").format(t.atZone(ZoneId.systemDefault())) }
}.getOrDefault("")

/** Loads a private file's short-lived URL and shows it. */
@Composable
fun SignedImage(vm: BucksViewModel, bucket: String, path: String, modifier: Modifier, contentScale: ContentScale = ContentScale.Crop, maxPx: Int = 960) {
    val ctx = LocalContext.current
    val url by produceState<String?>(null, path) { value = runCatching { vm.social.fileUrl(bucket, path) }.getOrNull() }
    Box(modifier.background(MaterialTheme.colorScheme.surfaceContainer), contentAlignment = Alignment.Center) {
        if (url == null) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
        else {
            val req = remember(url, maxPx) {
                coil.request.ImageRequest.Builder(ctx)
                    .data(url)
                    .size(maxPx)
                    .crossfade(true)
                    .build()
            }
            AsyncImage(req, null, Modifier.fillMaxSize(), contentScale = contentScale)
        }
    }
}
private fun JsonObject.s(k: String) = this[k]?.jsonPrimitive?.content ?: ""

private fun formatClockMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    val h = totalSec / 3600L; val m = (totalSec % 3600L) / 60L; val s = totalSec % 60L
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}

/**
 * Plays one video (a signed URL or a content:// URI picked on the phone) with Media3 ExoPlayer.
 * [onProgress] gets 0..1 from the player's own position; [onEnded] fires once at the end (unless [loop]).
 * When [showControls] is true, displays auto-hiding playback controls: play/pause, ±10s skip, seek slider,
 * elapsed/total duration, mute/unmute, optional full-screen button, and error retry state.
 */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun MomentVideo(
    url: String,
    paused: Boolean,
    modifier: Modifier = Modifier,
    loop: Boolean = false,
    muted: Boolean = false,
    showControls: Boolean = false,
    onToggleChrome: (() -> Unit)? = null,
    onFullscreen: (() -> Unit)? = null,
    onProgress: (Float) -> Unit = {},
    onEnded: () -> Unit = {}
) {
    val ctx = LocalContext.current
    var buffering by remember { mutableStateOf(true) }
    var failed by remember(url) { mutableStateOf(false) }
    var userPaused by remember(url) { mutableStateOf(false) }
    var isMuted by remember(url, muted) { mutableStateOf(muted) }
    var posMs by remember(url) { mutableLongStateOf(0L) }
    var durMs by remember(url) { mutableLongStateOf(0L) }
    var dragging by remember { mutableStateOf(false) }
    var dragFrac by remember { mutableFloatStateOf(0f) }
    var controlsVisible by remember { mutableStateOf(true) }
    var lastTouch by remember { mutableIntStateOf(0) }
    val ended by rememberUpdatedState(onEnded); val progress by rememberUpdatedState(onProgress)
    val effectivePaused = paused || userPaused
    val isPaused by rememberUpdatedState(effectivePaused)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val player = remember(url) {
        // handleAudioFocus: a call or another app's audio pauses the clip instead of playing over it.
        ExoPlayer.Builder(ctx).setMediaSourceFactory(com.bucks.app.data.MediaCache.videoSources(ctx, url)).setAudioAttributes(AudioAttributes.DEFAULT, true).build().apply {
            setMediaItem(MediaItem.fromUri(url)); repeatMode = if (loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            volume = if (muted) 0f else 1f; prepare(); playWhenReady = !paused
        }
    }
    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                buffering = playbackState == Player.STATE_BUFFERING
                if (playbackState == Player.STATE_READY) { failed = false; durMs = player.duration.coerceAtLeast(0L) }
                if (playbackState == Player.STATE_ENDED) ended()
            }
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                buffering = false
                failed = true
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener); player.release() }
    }
    // In the background (Home, a call, another app on top) the clip stops: no sound, and it can't reach its end and move the viewer on.
    DisposableEffect(player, lifecycle) {
        val observer = LifecycleEventObserver { _, e -> when (e) { Lifecycle.Event.ON_STOP -> player.pause(); Lifecycle.Event.ON_START -> player.setPlayWhenReady(!isPaused); else -> {} } }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    LaunchedEffect(player, effectivePaused) { player.playWhenReady = !effectivePaused && lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) }
    LaunchedEffect(player, isMuted) { player.volume = if (isMuted) 0f else 1f }
    LaunchedEffect(player) {
        while (true) {
            val d = player.duration
            if (d > 0) {
                durMs = d
                if (!dragging) posMs = player.currentPosition.coerceIn(0L, d)
                progress((player.currentPosition.toFloat() / d).coerceIn(0f, 1f))
            }
            delay(100)
        }
    }
    LaunchedEffect(showControls, controlsVisible, effectivePaused, dragging, lastTouch) {
        if (showControls && controlsVisible && !effectivePaused && !dragging) {
            delay(3200)
            controlsVisible = false
        }
    }
    Box(
        modifier.background(Color.Black).then(
            if (showControls) Modifier.clickable(
                interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                indication = null
            ) {
                controlsVisible = !controlsVisible
                lastTouch++
                onToggleChrome?.invoke()
            } else Modifier
        ),
        contentAlignment = Alignment.Center
    ) {
        AndroidView(
            factory = { c -> PlayerView(c).apply { useController = false; resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT; setShutterBackgroundColor(android.graphics.Color.BLACK) } },
            update = { it.player = player },
            modifier = Modifier.fillMaxSize()
        )
        if (failed) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(16.dp)) {
                Text("Couldn't play video", color = Color.White, style = MaterialTheme.typography.titleSmall)
                Spacer(Modifier.height(8.dp))
                SmallButton("Retry") { failed = false; buffering = true; player.prepare(); player.playWhenReady = !effectivePaused }
            }
        } else if (buffering) {
            BucksLoader(color = Color.White, label = stringResource(R.string.g2_cd_buffering))
        }
        if (showControls && !failed && (controlsVisible || userPaused)) {
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.25f)))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                IconButton(
                    { player.seekTo((player.currentPosition - 10_000L).coerceAtLeast(0L)); lastTouch++ },
                    Modifier.size(44.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f))
                ) { Icon(Icons.Rounded.Replay10, "Back 10 seconds", tint = Color.White) }
                IconButton(
                    { userPaused = !userPaused; lastTouch++ },
                    Modifier.size(60.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f))
                ) {
                    Icon(if (effectivePaused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause, if (effectivePaused) "Play" else "Pause", Modifier.size(34.dp), tint = Color.White)
                }
                IconButton(
                    { val max = durMs.takeIf { it > 0 } ?: Long.MAX_VALUE; player.seekTo((player.currentPosition + 10_000L).coerceAtMost(max)); lastTouch++ },
                    Modifier.size(44.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f))
                ) { Icon(Icons.Rounded.Forward10, "Forward 10 seconds", tint = Color.White) }
            }
            Column(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.72f))))
                    .padding(horizontal = 12.dp, vertical = 6.dp)
            ) {
                if (durMs > 0) {
                    Slider(
                        value = if (dragging) dragFrac else (posMs.toFloat() / durMs.toFloat()).coerceIn(0f, 1f),
                        onValueChange = { dragging = true; dragFrac = it; lastTouch++ },
                        onValueChangeFinished = {
                            val target = (dragFrac * durMs).toLong().coerceIn(0L, durMs)
                            player.seekTo(target); posMs = target; dragging = false; lastTouch++
                        },
                        colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.35f)),
                        modifier = Modifier.fillMaxWidth().height(24.dp)
                    )
                }
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                    val shownMs = if (dragging) (dragFrac * durMs).toLong() else posMs
                    Text(
                        if (durMs > 0) "${formatClockMs(shownMs)} / ${formatClockMs(durMs)}" else formatClockMs(shownMs),
                        color = Color.White, style = MaterialTheme.typography.labelSmall, modifier = Modifier.weight(1f)
                    )
                    IconButton({ isMuted = !isMuted; lastTouch++ }, Modifier.size(36.dp)) {
                        Icon(if (isMuted) Icons.Rounded.VolumeOff else Icons.Rounded.VolumeUp, if (isMuted) "Unmute" else "Mute", Modifier.size(20.dp), tint = Color.White)
                    }
                    if (onFullscreen != null) {
                        IconButton({ onFullscreen() }, Modifier.size(36.dp)) {
                            Icon(Icons.Rounded.Fullscreen, stringResource(R.string.g2_cd_full_screen), Modifier.size(20.dp), tint = Color.White)
                        }
                    }
                }
            }
        }
    }
}

/* ---------- FEED with the Moments tray ---------- */

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CloudFeedScreen(vm: BucksViewModel, onMenu: () -> Unit, onMessages: () -> Unit, onOpenMoments: (String) -> Unit, onNewMoment: () -> Unit, onFindPeople: () -> Unit = {}, onExplore: () -> Unit = {}) {
    val social = vm.social; val ctx = LocalContext.current
    var compose by remember { mutableStateOf(false) }; var comments by remember { mutableStateOf<String?>(null) }
    var muteFor by remember { mutableStateOf<TrayRow?>(null) }; var showMuted by remember { mutableStateOf(false) }
    LaunchedEffect(social.me?.id) { if (social.me != null) social.refreshFeed() }
    var hintSeen by remember { mutableStateOf(com.bucks.app.data.Prefs.voteHintSeen) }
    // Phase 1b (B1/B2, switch app_feed_v2): synced-only Feed from feed_v2 with Newest / Most recommended and Videos / Images / Files.
    // Off, or if feed_v2 fails (not on the server yet), the Feed is today's (feed_synced) without the chips.
    val v2On = com.bucks.app.data.Features.has(com.bucks.app.data.Features.FEED_V2)
    var v2Failed by remember { mutableStateOf(false) }
    val v2 = v2On && !v2Failed
    var fSort by rememberSaveable { mutableStateOf("NEWEST") }; var fKind by rememberSaveable { mutableStateOf("ALL") }
    // The last good page per sort and kind comes back from the session cache, so an offline return to the tab still shows it.
    val v2Key = "$fSort/$fKind"
    var v2Rows by remember(v2Key) { mutableStateOf(social.feedV2Cache[v2Key].orEmpty()) }; var v2End by remember { mutableStateOf(false) }; var v2Loading by remember { mutableStateOf(false) }
    var v2Offline by remember { mutableStateOf(false) }
    val v2Scope = rememberCoroutineScope()
    fun loadV2(more: Boolean) { if (v2Loading) return; v2Loading = true; v2Scope.launch {
        runCatching { com.bucks.app.data.Phase1b.feedV2(fSort, fKind, if (more && fSort == "NEWEST") v2Rows.lastOrNull()?.createdAt else null, if (more && fSort != "NEWEST") v2Rows.size else 0) }
            .onSuccess { page -> v2Rows = if (more) (v2Rows + page).distinctBy { it.id } else page; social.feedV2Cache[v2Key] = v2Rows; v2Offline = false; v2End = page.size < 30; runCatching { social.namesFor(page.map { it.authorId }) } }
            // With posts already on screen a failure is a dropped connection: keep them and say so. With none, feed_v2 may simply not be
            // on the server yet, so fall back to today's Feed (which reports its own failure).
            .onFailure { if (v2Rows.isNotEmpty()) v2Offline = true else v2Failed = true }
        v2Loading = false } }
    LaunchedEffect(v2On, fSort, fKind, social.me?.id) { if (v2On && social.me != null) loadV2(false) }
    fun voteV2(p: FeedRow, v: Int) { val me = social.me?.id ?: return
        val prev = p.myVote ?: 0; val next = if (prev == v) 0 else v
        fun shift(from: Int, to: Int) { v2Rows = v2Rows.map { if (it.id != p.id) it else it.copy(myVote = to.takeIf { n -> n != 0 }, up = it.up - (if (from == 1) 1 else 0) + (if (to == 1) 1 else 0), down = it.down - (if (from == -1) 1 else 0) + (if (to == -1) 1 else 0)) } }
        shift(prev, next); v2Scope.launch { runCatching { com.bucks.app.data.Backend.vote(p.id, me, next) }.onFailure { shift(next, prev) } } }
    val posts = if (v2) v2Rows else social.feed
    val loadFailed = if (v2) v2Offline else social.feedFailed
    fun retryFeed() { social.refreshFeed(); if (v2On) { v2Failed = false; loadV2(false) } }
    ContentColumn(Modifier.fillMaxHeight()) {
        GlassLargeTitle(stringResource(R.string.g2_feed_title)) {
            IconButton(onClick = { compose = true }) { Icon(Icons.Rounded.Add, stringResource(R.string.g5_cd_create_post)) }
            InboxButton(social.unread, onMessages)
        }
        // No sort or kind chips above Moments (QA BUG-074): the Feed is newest first.
        LazyColumn {
            item { MomentsTray(social.tray, myName = social.me?.name ?: stringResource(R.string.g2_you), onOpen = onOpenMoments, onNew = onNewMoment, onMute = { muteFor = it }, onMore = { showMuted = true }, myPhoto = social.me?.photoUrl, photoOf = social::photoOf) }
            item { Box(Modifier.padding(horizontal = Gutter, vertical = 8.dp)) { Surface(Modifier.fillMaxWidth().height(56.dp).clip(MaterialTheme.shapes.medium).clickable { compose = true }, shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainer) {
                Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.Edit, null, Modifier.size(24.dp)); Spacer(Modifier.width(16.dp)); Text(stringResource(R.string.g2_feed_compose_prompt), style = MaterialTheme.typography.bodyLarge) } } } }
            // Once: why only one number shows on a post before voting.
            if (!hintSeen && social.feed.any { it.myVote == null && it.authorId != social.me?.id }) item {
                Surface(color = MaterialTheme.colorScheme.secondaryContainer, shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) {
                    Row(Modifier.padding(start = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.g2_feed_vote_hint), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSecondaryContainer, modifier = Modifier.weight(1f).padding(vertical = 10.dp))
                        TextButton({ hintSeen = true; com.bucks.app.data.Prefs.voteHintSeen = true }) { Text(stringResource(R.string.g2_got_it)) }
                    }
                }
            }
            // The Feed is the people you've synced with (and pages you sync with); strangers' posts never land here.
            // Cold start (spec v1.1 §6b): an empty Feed suggests people (suggest_people) and pages near me (suggest_listings) to sync with.
            // A failed load is never shown as an empty Feed (QA BUG-029): say so, keep what was there, offer Try again.
            if (loadFailed) item { LoadFailedBar(kept = posts.isNotEmpty(), Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) { retryFeed() } }
            if (posts.isEmpty() && !loadFailed && !(v2 && (v2Loading || fKind != "ALL"))) item { FeedColdStart(vm, onFindPeople, onExplore) }
            if (v2 && posts.isEmpty() && !v2Loading && fKind != "ALL") item { Muted(stringResource(R.string.gl_feed_kind_empty), Modifier.padding(Gutter)) }
            items(posts, key = { it.id }) { p -> CloudPostCard(vm, p, onVote = { if (v2) voteV2(p, it) else social.vote(p.id, it); if (!hintSeen) { hintSeen = true; com.bucks.app.data.Prefs.voteHintSeen = true } }, onComments = { comments = p.id }, onDelete = { social.deletePost(p.id) }) }
            if (v2 && posts.isNotEmpty() && !v2End) item { TextButton({ loadV2(true) }, Modifier.fillMaxWidth().padding(8.dp), enabled = !v2Loading) { Text(stringResource(R.string.g2_load_more)) } }
            if (!v2 && social.feed.isNotEmpty() && !social.feedEnd) item { TextButton({ social.loadMoreFeed() }, Modifier.fillMaxWidth().padding(8.dp)) { Text(stringResource(R.string.g2_load_more)) } }
            item { Spacer(Modifier.height(24.dp)) }
        }
    }
    if (compose) NewPostSheet(vm) { compose = false }
    comments?.let { id -> CloudCommentsSheet(vm, id) { comments = null } }
    muteFor?.let { t -> AlertDialog(onDismissRequest = { muteFor = null }, title = { Text(stringResource(R.string.g2_mute_moments_title, t.authorName.substringBefore(' '))) },
        text = { Text(stringResource(R.string.g2_mute_moments_body)) },
        confirmButton = { TextButton({ social.muteMoments(t.authorId, true); muteFor = null }) { Text(stringResource(R.string.g2_mute)) } }, dismissButton = { TextButton({ muteFor = null }) { Text(stringResource(R.string.g2_cancel)) } }) }
    if (showMuted) MutedMomentsSheet(vm) { showMuted = false }
}

/** The row of circles at the top of the feed: me first (with a + to add), then people with unseen moments ringed. Long-press someone to mute them; the last circle lists who's muted. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MomentsTray(tray: List<TrayRow>, myName: String, onOpen: (String) -> Unit, onNew: () -> Unit, onMute: ((TrayRow) -> Unit)? = null, onMore: (() -> Unit)? = null,
    /** Profile pictures for the tiles (Brief 5): my own, and a person's by id. A page's moments keep the page's initials. */
    myPhoto: String? = null, photoOf: (String) -> String? = { null }) {
    val mine = tray.firstOrNull { it.isMe }; val others = tray.filter { !it.isMe }
    LazyRow(contentPadding = PaddingValues(horizontal = Gutter, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        // My tile grows to fit its label, so "Your Moment" is never cut to "Your mome…" (Brief 5).
        item { Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.widthIn(min = 68.dp)) {
            Box(Modifier.size(64.dp).clickable { if (mine != null) onOpen(mine.authorId) else onNew() }, contentAlignment = Alignment.Center) {
                MomentStack(initials(myName), count = mine?.moments ?: 0, unseen = false, photoUrl = myPhoto)
                Box(Modifier.align(Alignment.BottomEnd).size(22.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary).border(2.dp, MaterialTheme.colorScheme.surface, CircleShape).clickable(onClick = onNew), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Add, stringResource(R.string.g2_cd_add_moment), Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onPrimary) }
            }
            Text(stringResource(if (mine != null) R.string.sp_your_moment else R.string.g2_add_moment), style = MaterialTheme.typography.labelSmall, maxLines = 1, softWrap = false, modifier = Modifier.padding(top = 4.dp)) } }
        items(others, key = { it.authorId }) { t -> Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(68.dp).combinedClickable(onClick = { onOpen(t.authorId) }, onLongClick = { onMute?.invoke(t) })) {
            MomentStack(initials(t.listingTitle ?: t.authorName), count = t.moments, unseen = t.unseen > 0, photoUrl = if (t.listingTitle == null) photoOf(t.authorId) else null)
            Text(t.listingTitle ?: t.authorName.substringBefore(' '), style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp)) } }
        if (onMore != null) item { Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(68.dp).clickable(onClick = onMore)) {
            MomentRing(unseen = false, has = false) { Avatar(icon = Icons.Rounded.MoreHoriz, size = 56, tinted = false) }
            Text(stringResource(R.string.g2_more), style = MaterialTheme.typography.labelSmall, modifier = Modifier.padding(top = 4.dp)) } }
    }
}
/**
 * One person's moments as a small square card (QA BUG-071): a card peeks out behind it for each further moment, up to two, and a
 * count shows when there is more than one. Unseen ones get the bright edge; seen ones a plain outline; none yet (my "add" card) no edge.
 */
@Composable
private fun MomentStack(initials: String, count: Int, unseen: Boolean, photoUrl: String? = null) {
    val shape = RoundedCornerShape(14.dp); val back = MaterialTheme.colorScheme.surfaceContainerHighest
    val edge = when { unseen -> Brush.linearGradient(listOf(MaterialTheme.colorScheme.primary, Color(0xFFFF4D8D))); count > 0 -> Brush.linearGradient(listOf(MaterialTheme.colorScheme.outline, MaterialTheme.colorScheme.outline)); else -> null }
    Box(Modifier.size(64.dp)) {
        // The cards behind, farthest first, each nudged up and right so the stack reads at a glance.
        for (i in minOf(count - 1, 2) downTo 1) Box(Modifier.size(52.dp).offset(x = (6 + 5 * i).dp, y = (6 - 5 * i).dp).clip(shape).background(back).border(1.dp, MaterialTheme.colorScheme.outline, shape))
        Box(Modifier.size(52.dp).offset(x = 6.dp, y = 6.dp).clip(shape).then(if (edge != null) Modifier.background(edge).padding(2.5.dp) else Modifier).background(MaterialTheme.colorScheme.surface, shape).padding(2.dp).clip(RoundedCornerShape(11.dp)).background(MaterialTheme.colorScheme.primaryContainer), contentAlignment = Alignment.Center) {
            Text(initials, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onPrimaryContainer)
            // The picture covers the initials once it loads; the initials stay if it can't.
            if (!photoUrl.isNullOrBlank()) AsyncImage(photoUrl, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        }
        if (count > 1) Box(Modifier.align(Alignment.TopStart).padding(top = 2.dp).clip(CircleShape).background(MaterialTheme.colorScheme.inverseSurface).padding(horizontal = 6.dp, vertical = 1.dp)) {
            Text("$count", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.inverseOnSurface)
        }
    }
}

@Composable
private fun MomentRing(unseen: Boolean, has: Boolean, content: @Composable () -> Unit) {
    val ring = when { unseen -> Brush.sweepGradient(listOf(MaterialTheme.colorScheme.primary, Color(0xFFFF4D8D), MaterialTheme.colorScheme.primary)); has -> Brush.linearGradient(listOf(MaterialTheme.colorScheme.outline, MaterialTheme.colorScheme.outline)); else -> null }
    val outer = RoundedCornerShape(17.dp)
    val inner = RoundedCornerShape(15.dp)
    Box(Modifier.size(64.dp).then(if (ring != null) Modifier.background(ring, outer).padding(3.dp) else Modifier.padding(3.dp)).background(MaterialTheme.colorScheme.surface, inner).padding(2.dp), contentAlignment = Alignment.Center) { content() }
}

/** Who I've muted from the Moments row, with a way back. Reached from the row's More circle. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MutedMomentsSheet(vm: BucksViewModel, onDismiss: () -> Unit) {
    val social = vm.social
    LaunchedEffect(Unit) { social.refreshMutedMoments() }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) { Column(Modifier.padding(20.dp).padding(bottom = 24.dp)) {
        Text(stringResource(R.string.g2_muted_moments_title), style = MaterialTheme.typography.titleLarge)
        Muted(stringResource(R.string.g2_muted_moments_info), Modifier.padding(top = 4.dp, bottom = 10.dp))
        if (social.mutedMoments.isEmpty()) Muted(stringResource(R.string.g2_muted_moments_empty), Modifier.padding(vertical = 12.dp))
        else social.mutedMoments.forEach { p -> PersonRow(p, trailing = { SmallButton(stringResource(R.string.g2_unmute), tonal = true) { social.unmuteMoments(p.id) } }) }
    } }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun CloudPostCard(vm: BucksViewModel, p: FeedRow, onVote: (Int) -> Unit, onComments: () -> Unit, onShare: (() -> Unit)? = null, onDelete: () -> Unit) {
    // Share opens the Bucks share drawer (social wave 1), or the phone's share sheet while the drawer is switched off.
    val sharer = com.bucks.app.ui.social.LocalShare.current
    val shareIt: () -> Unit = onShare ?: { sharer(postShareTarget(p)) }
    val mine = p.authorId == vm.social.me?.id; var menu by remember { mutableStateOf(false) }; var confirmDelete by remember { mutableStateOf(false) }
    // QA BUG-041: my post's words can be changed; the card shows the new words at once wherever it is listed.
    var body by remember(p.id, p.body) { mutableStateOf(p.body) }; var editing by remember { mutableStateOf(false) }
    if (editing) { var draft by remember { mutableStateOf(body) }
        AlertDialog(onDismissRequest = { editing = false }, title = { Text(stringResource(R.string.gl_post_edit)) },
            text = { BucksField(draft, { draft = it.take(2000) }, singleLine = false, minLines = 3) },
            confirmButton = { TextButton({ val t = draft.trim(); editing = false; if (t != body && (t.isNotEmpty() || p.media.isNotEmpty())) vm.social.editPost(p.id, t) { body = t } }, enabled = draft.isNotBlank() || p.media.isNotEmpty()) { Text(stringResource(R.string.gl_save)) } },
            dismissButton = { TextButton({ editing = false }) { Text(stringResource(R.string.g1_action_cancel)) } }) }
    val report = com.bucks.app.ui.social.LocalReporter.current; val openPerson = com.bucks.app.ui.social.LocalOpenPerson.current; val openListing = com.bucks.app.ui.social.LocalOpenListing.current; val clipboard = androidx.compose.ui.platform.LocalClipboardManager.current
    val hasPage = !p.listingId.isNullOrBlank(); val pageId = p.listingId.orEmpty()
    if (confirmDelete) AlertDialog(onDismissRequest = { confirmDelete = false }, title = { Text(stringResource(R.string.g1_home_delete_title)) }, text = { Text(stringResource(R.string.g1_home_delete_body)) },
        confirmButton = { TextButton({ confirmDelete = false; onDelete() }) { Text(stringResource(R.string.g1_action_delete), color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton({ confirmDelete = false }) { Text(stringResource(R.string.g1_action_cancel)) } })
    Column(Modifier.fillMaxWidth().combinedClickable(onClick = {}, onLongClick = { menu = true }).padding(horizontal = Gutter, vertical = 14.dp)) {
        // Picture and title open the listing page (if posted by a page) or the author's profile.
        Row(verticalAlignment = Alignment.CenterVertically) {
            val avatarMod = if (hasPage) Modifier.opensListing(pageId, p.listingTitle.orEmpty()) else Modifier.opensProfile(p.authorId, p.authorName)
            Box(avatarMod) { Avatar(initials((p.listingTitle ?: p.authorName).ifBlank { "?" }), size = 40, photoUrl = vm.social.photoOf(p.authorId)) }
            Column(Modifier.padding(start = 10.dp).weight(1f).then(if (hasPage) Modifier.opensListing(pageId, p.listingTitle.orEmpty()) else Modifier.opensProfile(p.authorId, p.authorName))) {
                Row(verticalAlignment = Alignment.CenterVertically) { Text(p.listingTitle ?: p.authorName, style = MaterialTheme.typography.titleMedium); if (mine) Muted("  ·  " + stringResource(R.string.g2_you)) else if (p.synced) Muted("  ·  " + stringResource(R.string.g2_synced)) }
                if (hasPage && p.authorName.isNotBlank()) {
                    Text("by ${p.authorName}", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary, modifier = Modifier.opensProfile(p.authorId, p.authorName))
                }
                Muted(listOfNotNull(ago(p.createdAt), p.area.ifBlank { null }, when (p.visibility) { "SYNCED" -> stringResource(R.string.g2_visibility_synced); "PUBLIC" -> stringResource(R.string.g2_visibility_public); else -> null }).joinToString(" · ")) }
            // Every post has a ⋯ menu (QA BUG-052): share and copy for all; delete (after a confirm) on mine; profile, report and block on others'.
            Box { IconButton({ menu = true }) { Icon(Icons.Rounded.MoreHoriz, stringResource(R.string.g2_more)) }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text(stringResource(R.string.chat_share)) }, { menu = false; shareIt() }, leadingIcon = { Icon(Icons.Rounded.IosShare, null) })
                    if (body.isNotBlank()) DropdownMenuItem({ Text(stringResource(R.string.chat_copy)) }, { menu = false; clipboard.setText(androidx.compose.ui.text.AnnotatedString(body)) }, leadingIcon = { Icon(Icons.Rounded.ContentCopy, null) })
                    if (mine) DropdownMenuItem({ Text(stringResource(R.string.gl_post_edit)) }, { menu = false; editing = true }, leadingIcon = { Icon(Icons.Rounded.Edit, null) })
                    if (mine) DropdownMenuItem({ Text(stringResource(R.string.g2_delete_post), color = MaterialTheme.colorScheme.error) }, { menu = false; confirmDelete = true }, leadingIcon = { Icon(Icons.Rounded.DeleteOutline, null, tint = MaterialTheme.colorScheme.error) })
                    else {
                        if (hasPage) DropdownMenuItem({ Text("View ${p.listingTitle ?: "page"}") }, { menu = false; openListing(pageId) }, leadingIcon = { Icon(Icons.Rounded.Storefront, null) })
                        DropdownMenuItem({ Text(stringResource(R.string.g1_home_view_profile)) }, { menu = false; openPerson(p.authorId) }, leadingIcon = { Icon(Icons.Rounded.Person, null) })
                        if (report != null) DropdownMenuItem({ Text(stringResource(R.string.g1_home_report_post)) }, { menu = false; report(com.bucks.app.ui.social.ReportTarget("POST", p.id, p.authorId, p.authorName)) }, leadingIcon = { Icon(Icons.Rounded.OutlinedFlag, null) })
                        DropdownMenuItem({ Text(stringResource(R.string.g1_home_block, p.authorName.substringBefore(' '))) }, { menu = false; vm.social.block(p.authorId); vm.social.refreshFeed() }, leadingIcon = { Icon(Icons.Rounded.Block, null) })
                    }
                } } }
        com.bucks.app.ui.social.AskBadge(p.id) // Ask my Syncs (Brief 2): "Ask · answers · Solved" on an ask
        if (body.isNotBlank()) com.bucks.app.ui.social.TranslatableText(p.id, body) { Text(it, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 10.dp)) } // Translate (wave 2)
        // The same one-tap vote in the full-screen viewer as on the arrows below the post.
        PostMedia(vm, p.media, vote = com.bucks.app.ui.ViewerVote(p.up, p.down, p.myVote ?: 0, onVote = onVote))
        // Brief 5: the balanced action bar (↑ ↓, comments, Save, Send) and a slim comment row, in ui/social/PostActions.kt.
        com.bucks.app.ui.social.PostActionBar(vm, p, onVote = onVote, onComments = onComments, onSend = shareIt)
        com.bucks.app.ui.social.CommentPreviewRow(vm, p.comments, onComments)
    }
    Divider()
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CloudCommentsSheet(vm: BucksViewModel, postId: String, onDismiss: () -> Unit) {
    if (com.bucks.app.ui.social.AskAnswersInstead(vm, postId, onDismiss)) return // an ask opens its answers (Brief 2)
    val social = vm.social; var rows by remember { mutableStateOf<List<CommentRow>>(emptyList()) }; var reply by remember { mutableStateOf("") }; var tick by remember { mutableIntStateOf(0) }
    LaunchedEffect(postId, tick) { rows = runCatching { social.comments(postId) }.getOrDefault(emptyList()) }
    // QA BUG-041: my comment, or any comment on my post, can be removed (after a confirm).
    val myPost = social.feed.firstOrNull { it.id == postId }?.authorId == social.me?.id; var removing by remember { mutableStateOf<CommentRow?>(null) }
    removing?.let { c -> AlertDialog(onDismissRequest = { removing = null }, title = { Text(stringResource(R.string.gl_comment_delete)) }, text = { Text(c.body, maxLines = 3) },
        confirmButton = { TextButton({ removing = null; social.deleteComment(postId, c.id) { rows = rows.filterNot { it.id == c.id } } }) { Text(stringResource(R.string.g1_action_delete), color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton({ removing = null }) { Text(stringResource(R.string.g1_action_cancel)) } }) }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) { Column(Modifier.padding(20.dp).padding(bottom = 24.dp)) { Text(stringResource(R.string.g2_comments), style = MaterialTheme.typography.titleLarge)
        if (rows.isEmpty()) Muted(stringResource(R.string.g2_comments_empty), Modifier.padding(vertical = 12.dp)) else rows.forEach { c -> Row(Modifier.padding(vertical = 10.dp), verticalAlignment = Alignment.Top) { Box(Modifier.padding(end = 10.dp).opensProfile(c.authorId, social.nameOf(c.authorId), before = onDismiss)) { Avatar(initials(social.nameOf(c.authorId).ifBlank { "?" }), size = 34, photoUrl = social.photoOf(c.authorId)) }; Column(Modifier.weight(1f)) { Row(Modifier.opensProfile(c.authorId, social.nameOf(c.authorId), before = onDismiss)) { Text(social.nameOf(c.authorId), style = MaterialTheme.typography.titleSmall); Muted("  ${ago(c.createdAt)}") }; com.bucks.app.ui.social.TranslatableText(c.id, c.body) { Text(it, style = MaterialTheme.typography.bodyMedium) } }
            if (myPost || c.authorId == social.me?.id) IconButton({ removing = c }) { Icon(Icons.Rounded.DeleteOutline, stringResource(R.string.gl_comment_delete), tint = MaterialTheme.colorScheme.onSurfaceVariant) } }; Divider() }
        Row(Modifier.padding(top = 14.dp), verticalAlignment = Alignment.CenterVertically) { OutlinedTextField(reply, { reply = it }, placeholder = { Text(stringResource(R.string.g2_reply)) }, modifier = Modifier.weight(1f), shape = MaterialTheme.shapes.medium, singleLine = true); Spacer(Modifier.width(8.dp))
            FilledIconButton(onClick = { val t = reply.trim(); if (t.isNotEmpty()) social.comment(postId, t) { reply = ""; tick++ } }, enabled = reply.isNotBlank()) { Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.g2_cd_send)) } } } }
}

/** The cloud post composer (social.post): used by the feed, my profile and the create-post route in cloud builds. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NewPostSheet(vm: BucksViewModel, initialText: String? = null, asAsk: Boolean = false, onDismiss: () -> Unit) {
    val social = vm.social; val ctx = LocalContext.current; val s by vm.state.collectAsState()
    val drafts = remember { ctx.getSharedPreferences("bucks_post_draft", android.content.Context.MODE_PRIVATE) }
    var text by remember { mutableStateOf(initialText ?: drafts.getString("body", "").orEmpty()) }
    var isAsk by remember { mutableStateOf(asAsk && com.bucks.app.data.SocialWave.asks) } // Ask my Syncs (Brief 2)
    var visibility by remember { mutableStateOf(drafts.getString("vis", "LOCAL") ?: "LOCAL") }
    var asListingId by remember { mutableStateOf<String?>(null) }
    var photos by remember { mutableStateOf<List<Picked>>(emptyList()) }
    var editingPhoto by remember { mutableStateOf<Int?>(null) }
    val myPages = vm.myListings.listings.filter { it.status == "LIVE" && (it.kind == "BUSINESS" || it.kind == "SKILL") }
    LaunchedEffect(text, visibility) { if (initialText == null) drafts.edit().putString("body", text).putString("vis", visibility).apply() }
    // Up to 10 attachments (1 MP4 video up to 30 MB, PDFs up to 15 MB, images compressed on-device).
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(10)) { uris ->
        var videos = photos.count { it.isVideo }; var skipped = 0
        val added = uris.mapNotNull { u ->
            val mime = ctx.contentResolver.getType(u).orEmpty()
            when {
                mime.startsWith("video/") -> when {
                    mime != "video/mp4" -> { vm.toast(Str.get(R.string.g2_post_mp4_only)); null }
                    ++videos > 1 -> { skipped++; null }
                    (contentSize(ctx, u) ?: 0L) > Social.MAX_POST_VIDEO_BYTES -> { vm.toast("Video exceeds 30 MB limit."); null }
                    else -> Upload.read(ctx, u) ?: run { vm.toast(Str.get(R.string.g2_video_open_failed)); null }
                }
                else -> Upload.read(ctx, u) ?: run { vm.toast(Str.get(R.string.g2_photo_read_failed)); null }
            }
        }
        photos = (photos + added).take(10)
        if (skipped > 0) vm.toast(Str.get(R.string.g2_post_one_video))
    }
    val pickPdf = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        val existingPdfs = photos.count { it.mime == "application/pdf" }
        val room = (3 - existingPdfs).coerceAtLeast(0)
        if (room == 0) { vm.toast("Up to 3 PDF files per post."); return@rememberLauncherForActivityResult }
        val added = uris.take(room).mapNotNull { u ->
            val size = contentSize(ctx, u) ?: 0L
            if (size > 15L * 1024L * 1024L) { vm.toast("PDF must be under 15 MB."); null }
            else runCatching {
                val bytes = ctx.contentResolver.openInputStream(u)?.use { it.readBytes() } ?: return@runCatching null
                Picked(bytes, "document.pdf", "application/pdf")
            }.getOrNull()
        }
        photos = (photos + added).take(10)
    }
    fun addCaptured(u: Uri, video: Boolean) {
        if (photos.size >= 10) { vm.toast("Up to 10 attachments per post."); return }
        if (video && photos.any { it.isVideo }) { vm.toast(Str.get(R.string.g2_post_one_video)); return }
        if (video && (contentSize(ctx, u) ?: 0L) > Social.MAX_POST_VIDEO_BYTES) { vm.toast("Video exceeds 30 MB limit."); return }
        Upload.read(ctx, u)?.let { photos = photos + it } ?: vm.toast(Str.get(R.string.g2_camera_open_failed))
    }
    val camera = com.bucks.app.ui.rememberCamera(maxVideoBytes = Social.MAX_POST_VIDEO_BYTES.toLong(), onError = { vm.toast(it) }, onPhoto = { addCaptured(it, false) }, onVideo = { addCaptured(it, true) })
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) { Column(Modifier.padding(20.dp).padding(bottom = 24.dp)) {
        Text(stringResource(if (isAsk) R.string.ask_my_syncs else R.string.g2_new_post), style = MaterialTheme.typography.titleLarge)
        if (myPages.isNotEmpty()) {
            Row(Modifier.padding(top = 10.dp).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Chip("Personal", selected = asListingId == null) { asListingId = null }
                myPages.forEach { pg -> Chip(pg.title.take(20), selected = asListingId == pg.id) { asListingId = pg.id } }
            }
        }
        com.bucks.app.ui.social.AskComposerToggle(isAsk, asPage = asListingId != null) { isAsk = it }
        BucksField(text, { text = it }, placeholder = stringResource(if (isAsk) R.string.ask_compose_hint else R.string.g2_new_post_hint), modifier = Modifier.padding(top = 12.dp), singleLine = false, minLines = 4)
        Label(stringResource(R.string.g2_who_can_see)); Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) { listOf("LOCAL" to stringResource(R.string.g2_audience_nearby), "SYNCED" to stringResource(R.string.g2_visibility_synced), "PUBLIC" to stringResource(R.string.g2_audience_everyone)).forEach { (k, l) -> Chip(l, selected = visibility == k) { visibility = k } } }
        if (photos.isNotEmpty()) {
            Spacer(Modifier.height(10.dp))
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                photos.forEachIndexed { idx, p ->
                    val mb = "%.1f MB".format(p.bytes.size / (1024f * 1024f))
                    Box(Modifier.size(84.dp).clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surfaceContainer)
                        .then(if (p.isImage) Modifier.clickable(onClickLabel = stringResource(R.string.media_edit)) { editingPhoto = idx } else Modifier)) {
                        when {
                            // A photo opens the editor (turn, crop) on a tap; the pencil says so.
                            p.isImage -> { AsyncImage(p.bytes, p.name, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                                Icon(Icons.Rounded.Edit, null, Modifier.align(Alignment.BottomStart).padding(4.dp).size(20.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.65f)).padding(3.dp), tint = Color.White) }
                            p.mime == "application/pdf" -> Box(Modifier.fillMaxSize().padding(6.dp), contentAlignment = Alignment.Center) {
                                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                    Icon(Icons.Rounded.PictureAsPdf, null, tint = MaterialTheme.colorScheme.primary)
                                    Text("PDF · $mb", style = MaterialTheme.typography.labelSmall, maxLines = 1)
                                }
                            }
                            else -> Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
                                Icon(Icons.Rounded.PlayArrow, null, Modifier.size(30.dp), tint = Color.White)
                                Text(mb, color = Color.White, style = MaterialTheme.typography.labelSmall, modifier = Modifier.align(Alignment.BottomStart).padding(4.dp))
                            }
                        }
                        IconButton(
                            { photos = photos.filterIndexed { i, _ -> i != idx } },
                            Modifier.align(Alignment.TopEnd).padding(2.dp).size(24.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.65f))
                        ) { Icon(Icons.Rounded.Close, "Remove attachment", Modifier.size(14.dp), tint = Color.White) }
                    }
                }
            }
        }
        Row(Modifier.padding(top = 12.dp).horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            SmallButton(stringResource(R.string.g2_camera), tonal = true) { camera.takePhoto() }
            SmallButton(stringResource(R.string.g2_record), tonal = true) { camera.recordVideo() }
            SmallButton(if (photos.isEmpty()) stringResource(R.string.g2_gallery) else pluralStringResource(R.plurals.g2_attached, photos.size, photos.size), tonal = true) { pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) }
            SmallButton("PDF", tonal = true) { pickPdf.launch(arrayOf("application/pdf")) }
        }
        editingPhoto?.let { i -> photos.getOrNull(i)?.let { p -> MediaPreview(p, withCaption = false, onDone = { out, _ -> photos = photos.mapIndexed { j, q -> if (j == i) out else q }; editingPhoto = null }, onCancel = { editingPhoto = null }) } }
        PrimaryButton(if (social.busy) stringResource(R.string.g2_posting) else stringResource(if (isAsk && asListingId == null) R.string.ask_post_action else R.string.g2_post_action), Modifier.padding(top = 14.dp), enabled = !social.busy && (text.isNotBlank() || photos.isNotEmpty())) {
            val cleanBody = text.trim()
            // Closes only once the post is up: a failed post keeps the words and photos here to try again.
            social.post(cleanBody, photos, visibility, s.user?.area?.substringBefore(',') ?: "", listingId = asListingId, isAsk = isAsk && asListingId == null) {
                if (initialText == null) drafts.edit().clear().apply()
                onDismiss()
            }
        }
    } }
}

/** What the share drawer needs for a post: its card, a short line for the fallback text, and the old share sheet text. */
fun postShareTarget(p: FeedRow) = com.bucks.app.ui.social.ShareTarget(CardRef("post", p.id),
    title = listOf(p.listingTitle ?: p.authorName, p.body.trim().replace('\n', ' ').take(60)).filter { it.isNotBlank() }.joinToString(": "),
    external = Str.get(R.string.g2_share_post, p.authorName, p.body), publicPost = p.visibility == "PUBLIC")

/* ---------- MOMENTS: viewer and composer ---------- */

@Composable
fun MomentViewerScreen(vm: BucksViewModel, author: String, onClose: () -> Unit, onOpenChat: (String) -> Unit, onOpenPost: (String) -> Unit = {}) {
    val social = vm.social; val scope = rememberCoroutineScope()
    var slides by remember { mutableStateOf<List<Pair<MomentRow, String>>>(emptyList()) }; var index by remember { mutableIntStateOf(0) }
    var progress by remember { mutableFloatStateOf(0f) }; var reply by remember { mutableStateOf("") }; var replyFocused by remember { mutableStateOf(false) }
    var viewers by remember { mutableStateOf<List<ViewerRow>?>(null) }
    val mine = author == social.me?.id
    // Photos and videos both wait while the reply field is in use or the viewers list is open.
    val paused = replyFocused || reply.isNotBlank() || social.replyingMoment || viewers != null
    LaunchedEffect(author) { slides = runCatching { social.momentsOf(author) }.getOrDefault(emptyList()); if (slides.isEmpty()) onClose() }
    val cur = slides.getOrNull(index)
    val isVideo = cur?.first?.mediaType == "VIDEO"
    fun next() { if (index < slides.lastIndex) index++ else onClose() }
    LaunchedEffect(cur?.first?.id) { progress = 0f; reply = ""; replyFocused = false; cur?.let { if (!mine) social.viewMoment(it.first.id) } }
    // Photos: 6 seconds each. Videos: the player drives the bar and moves on when the clip ends.
    LaunchedEffect(cur?.first?.id, paused, isVideo) { if (cur == null || paused || isVideo) return@LaunchedEffect
        while (progress < 1f) { delay(50); progress += 50f / 6000f }
        next() }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        cur?.let { (m, url) ->
            if (isVideo) key(m.id) { MomentVideo(url, paused = paused, modifier = Modifier.fillMaxSize(), onProgress = { progress = it }, onEnded = { next() }) }
            else AsyncImage(url, m.caption, Modifier.fillMaxSize().clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) {}, contentScale = ContentScale.Fit)
            // Tap zones: left third goes back, the rest goes forward.
            Row(Modifier.fillMaxSize()) { Box(Modifier.weight(1f).fillMaxHeight().clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) { if (index > 0) index-- else progress = 0f })
                Box(Modifier.weight(2f).fillMaxHeight().clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) { next() }) }
            Column(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 8.dp, vertical = 8.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { slides.forEachIndexed { i, _ -> LinearProgressIndicator(progress = { when { i < index -> 1f; i == index -> progress; else -> 0f } }, modifier = Modifier.weight(1f).height(3.dp).clip(CircleShape), color = Color.White, trackColor = Color.White.copy(alpha = .35f)) } }
                Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) { Box(Modifier.opensProfile(m.authorId, social.nameOf(m.authorId))) { Avatar(initials(social.nameOf(m.authorId).ifBlank { "?" }), size = 32, photoUrl = social.photoOf(m.authorId)) }
                    Column(Modifier.weight(1f).padding(start = 10.dp).opensProfile(m.authorId, social.nameOf(m.authorId))) { Text(social.nameOf(m.authorId), color = Color.White, style = MaterialTheme.typography.titleSmall); Text(listOfNotNull(ago(m.createdAt), if (isVideo) stringResource(R.string.g2_video) else null).joinToString(" · "), color = Color.White.copy(alpha = .7f), style = MaterialTheme.typography.labelSmall) }
                    if (mine) IconButton({ social.deleteMoment(m.id); if (slides.size == 1) onClose() else { slides = slides.filterNot { it.first.id == m.id }; index = index.coerceAtMost(slides.lastIndex) } }) { Icon(Icons.Rounded.DeleteOutline, stringResource(R.string.g2_cd_delete), tint = Color.White) }
                    if (!mine) com.bucks.app.ui.social.LocalReporter.current?.let { rep -> IconButton({ val t = com.bucks.app.ui.social.ReportTarget("MOMENT", m.id, m.authorId, social.nameOf(m.authorId)); onClose(); rep(t) }) { Icon(Icons.Rounded.OutlinedFlag, stringResource(R.string.g2_cd_report_moment), tint = Color.White) } }
                    IconButton(onClose) { Icon(Icons.Rounded.Close, stringResource(R.string.g2_close), tint = Color.White) } }
            }
            Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = .7f)))).clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) {}.navigationBarsPadding().imePadding().padding(16.dp)) {
                if (m.caption.isNotBlank()) Text(m.caption, color = Color.White, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(bottom = 10.dp))
                // A Moment made from a public post links back to it (social wave 1).
                m.postId?.let { pid -> androidx.compose.material3.FilledTonalButton({ onOpenPost(pid) }, modifier = Modifier.padding(bottom = 10.dp)) { Icon(Icons.Rounded.Article, null, Modifier.size(18.dp)); Text("  " + stringResource(R.string.sw_view_original)) } }
                if (mine) TextButton({ scope.launch { val list = runCatching { social.momentViewers(m.id) }.getOrDefault(emptyList()); runCatching { social.namesFor(list.map { it.viewerId }) }; viewers = list } }) { Icon(Icons.Rounded.Visibility, null, tint = Color.White); Text("  " + stringResource(R.string.g2_seen_by), color = Color.White) }
                else {
                    Row(Modifier.padding(bottom = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) { listOf("❤️", "🔥", "👏", "😂", "😮").forEach { e -> Text(e, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.clip(CircleShape).clickable { social.viewMoment(m.id, e) }.padding(6.dp)) } }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        OutlinedTextField(reply, { reply = it }, enabled = !social.replyingMoment, placeholder = { Text(stringResource(R.string.g2_reply_to, social.nameOf(m.authorId).substringBefore(' ')), color = Color.White.copy(alpha = .7f)) }, modifier = Modifier.weight(1f).onFocusChanged { replyFocused = it.isFocused }, shape = CircleShape, singleLine = true,
                            colors = OutlinedTextFieldDefaults.colors(focusedTextColor = Color.White, unfocusedTextColor = Color.White, focusedBorderColor = Color.White, unfocusedBorderColor = Color.White.copy(alpha = .5f), cursorColor = Color.White))
                        Spacer(Modifier.width(8.dp)); FilledIconButton({ val t = reply.trim(); if (t.isNotEmpty()) social.replyToMoment(m.id, t) { conv -> reply = ""; replyFocused = false; onOpenChat(conv) } }, enabled = reply.isNotBlank() && !social.replyingMoment) { Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.g2_cd_send)) }
                    }
                }
            }
        } ?: Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { BucksLoader(color = Color.White) }
    }
    viewers?.let { list -> AlertDialog(onDismissRequest = { viewers = null }, title = { Text(stringResource(R.string.g2_seen_by_count, list.size)) }, text = { Column { if (list.isEmpty()) Muted(stringResource(R.string.g2_no_views)); list.take(30).forEach { v -> Row(Modifier.fillMaxWidth().opensProfile(v.viewerId, v.name, before = { viewers = null }).padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) { Avatar(initials(v.name), size = 32, photoUrl = social.photoOf(v.viewerId)); Text(v.name, Modifier.weight(1f).padding(start = 10.dp)); Text(v.reaction ?: "") } } } }, confirmButton = { TextButton({ viewers = null }) { Text(stringResource(R.string.g2_close)) } }) }
}

/** Byte size of a picked file, before reading it, so a huge video is refused without loading it. */
private fun contentSize(ctx: Context, uri: Uri): Long? = runCatching { ctx.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { c -> if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null } }.getOrNull()

@Composable
fun NewMomentScreen(vm: BucksViewModel, onClose: () -> Unit) {
    val social = vm.social; val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    var picked by remember { mutableStateOf<Picked?>(null) }; var preview by remember { mutableStateOf<Uri?>(null) }; var caption by remember { mutableStateOf("") }
    var audience by remember { mutableStateOf(social.settings?.momentsAudience ?: "SYNCED") }; var reading by remember { mutableStateOf(false) }; var wantVideo by remember { mutableStateOf(false) }
    // One path for a gallery pick and a camera capture: check the type and size, read it, show it.
    fun handle(uri: Uri) {
        // Some galleries don't report a type; the chooser the user tapped is the next best guess.
        val mime = ctx.contentResolver.getType(uri) ?: if (wantVideo) "video/mp4" else ""
        if (mime.startsWith("video/")) {
            if (mime != "video/mp4") { vm.toast(Str.get(R.string.g2_moment_mp4_only)); return }
            val size = contentSize(ctx, uri); if (size != null && size > Social.MAX_VIDEO_BYTES) { vm.toast(Str.get(R.string.g2_moment_video_too_big, humanSize(size))); return }
        }
        reading = true
        scope.launch {
            val p = withContext(Dispatchers.IO) { runCatching { Upload.read(ctx, uri, maxPx = 1920) }.getOrNull() }
                ?.let { r -> if (wantVideo && !r.isVideo && !r.isImage) Picked(r.bytes, if (r.name.endsWith(".mp4", true)) r.name else "${r.name}.mp4", "video/mp4") else r }
            reading = false
            when { p == null -> vm.toast(Str.get(R.string.g2_file_open_failed_other))
                   p.isVideo && p.bytes.size > Social.MAX_VIDEO_BYTES -> vm.toast(Str.get(R.string.g2_moment_video_limit))
                   else -> { preview = uri; picked = p } }
        }
    }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> if (uri != null) handle(uri) }
    val camera = com.bucks.app.ui.rememberCamera(maxVideoBytes = Social.MAX_VIDEO_BYTES.toLong(), onError = { vm.toast(it) }, onPhoto = { wantVideo = false; handle(it) }, onVideo = { wantVideo = true; handle(it) })
    fun choose(video: Boolean) { wantVideo = video; pick.launch(PickVisualMediaRequest(if (video) ActivityResultContracts.PickVisualMedia.VideoOnly else ActivityResultContracts.PickVisualMedia.ImageOnly)) }
    Column(Modifier.fillMaxSize().background(Color.Black).statusBarsPadding().navigationBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) { IconButton(onClose) { Icon(Icons.Rounded.Close, stringResource(R.string.g2_close), tint = Color.White) }; Text(stringResource(R.string.g2_new_moment), color = Color.White, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            if (picked != null) TextButton({ picked = null; preview = null }) { Text(stringResource(R.string.g2_change), color = Color.White) } }
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            val p = picked; val u = preview
            when {
                reading -> Column(horizontalAlignment = Alignment.CenterHorizontally) { BucksLoader(color = Color.White, label = stringResource(R.string.g2_cd_preparing)); Text(stringResource(R.string.g2_preparing), color = Color.White.copy(alpha = .7f), modifier = Modifier.padding(top = 12.dp)) }
                p != null && u != null && p.isVideo -> MomentVideo(u.toString(), paused = false, modifier = Modifier.fillMaxSize(), loop = true)
                p != null && u != null -> AsyncImage(u, null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                else -> Column(Modifier.padding(horizontal = 32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(stringResource(R.string.g2_moment_what), color = Color.White, style = MaterialTheme.typography.titleLarge)
                    Text(stringResource(R.string.g2_moment_24h), color = Color.White.copy(alpha = .7f), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 6.dp, bottom = 24.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        MediaChoice(Icons.Rounded.PhotoCamera, stringResource(R.string.g2_take_photo), stringResource(R.string.g2_use_camera), Modifier.weight(1f)) { camera.takePhoto() }
                        MediaChoice(Icons.Rounded.Videocam, stringResource(R.string.g2_record_video), stringResource(R.string.g2_up_to_30s), Modifier.weight(1f)) { camera.recordVideo() }
                    }
                    Row(Modifier.padding(top = 14.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        MediaChoice(Icons.Rounded.Image, stringResource(R.string.g2_photo), stringResource(R.string.g2_from_gallery), Modifier.weight(1f)) { choose(false) }
                        MediaChoice(Icons.Rounded.Videocam, stringResource(R.string.g2_video), stringResource(R.string.g2_from_gallery_30mb), Modifier.weight(1f)) { choose(true) }
                    }
                }
            }
        }
        if (picked != null) Column(Modifier.padding(16.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) { listOf("SYNCED" to stringResource(R.string.g2_synced), "LOCAL" to stringResource(R.string.g2_audience_nearby), "CLOSE" to stringResource(R.string.g2_close_friends)).forEach { (k, l) -> Chip(l, selected = audience == k) { audience = k } } }
            OutlinedTextField(caption, { caption = it.take(200) }, placeholder = { Text(stringResource(R.string.g2_add_caption), color = Color.White.copy(alpha = .6f)) }, modifier = Modifier.fillMaxWidth().padding(top = 10.dp), shape = MaterialTheme.shapes.medium, singleLine = true,
                colors = OutlinedTextFieldDefaults.colors(focusedTextColor = Color.White, unfocusedTextColor = Color.White, focusedBorderColor = Color.White, unfocusedBorderColor = Color.White.copy(alpha = .5f), cursorColor = Color.White))
            PrimaryButton(if (social.busy) stringResource(R.string.g2_uploading) else stringResource(R.string.g2_share_24h), Modifier.padding(top = 12.dp), enabled = picked != null && !social.busy) { picked?.let { social.postMoment(it, caption.trim(), audience) { onClose() } } }
        }
    }
}
@Composable
private fun MediaChoice(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, hint: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Column(modifier.clip(MaterialTheme.shapes.large).background(Color.White.copy(alpha = .12f)).clickable(onClick = onClick).padding(vertical = 22.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, null, Modifier.size(36.dp), tint = Color.White); Text(title, color = Color.White, style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 8.dp)); Text(hint, color = Color.White.copy(alpha = .7f), style = MaterialTheme.typography.labelSmall)
    }
}

/* ---------- MESSAGES and CHAT ---------- */

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CloudMessagesScreen(vm: BucksViewModel, onBack: (() -> Unit)?, onOpen: (String) -> Unit, onSync: () -> Unit, onNewGroup: () -> Unit, onRoute: (String) -> Unit = {}, initialTab: Int = 0) {
    val social = vm.social; var menuFor by remember { mutableStateOf<InboxRow?>(null) }; var leaveFor by remember { mutableStateOf<InboxRow?>(null) }
    var tab by rememberSaveable { mutableIntStateOf(initialTab) }
    val report = com.bucks.app.ui.social.LocalReporter.current
    LaunchedEffect(Unit) { while (true) { social.refreshInbox(); delay(20_000) } }
    val chatUnread = social.inbox.sumOf { it.unread }
    ContentColumn(Modifier.fillMaxHeight()) { BucksTopBar(stringResource(R.string.gl_inbox_title), onBack = onBack, actions = {
            if (tab == 0) { IconButton(onNewGroup) { Icon(Icons.Rounded.GroupAdd, stringResource(R.string.g2_new_group)) }; IconButton(onSync) { Icon(Icons.Rounded.PersonAddAlt, stringResource(R.string.g2_cd_sync_someone)) } }
            else if (social.notesUnread > 0) IconButton({ social.markAllNotesRead() }) { Icon(Icons.Rounded.Done, stringResource(R.string.g2_cd_mark_all_read)) } })
        // Two tabs in one place: conversations, and everything else that needs me (sync requests, invites, orders, recommendations, documents).
        // Inbox board: Messages and Alerts as one segmented control; the counts are in the labels.
        SegmentedControl(listOf(stringResource(R.string.g2_messages) + (if (chatUnread > 0) " · $chatUnread" else ""), stringResource(R.string.gl_inbox_alerts) + (if (social.notesUnread > 0) " · ${social.notesUnread}" else "")),
            tab, { tab = it }, Modifier.padding(horizontal = Gutter, vertical = 8.dp))
        if (tab == 1) NotificationsList(vm, onRoute) else {
        if (social.inboxFailed) LoadFailedBar(kept = social.inbox.isNotEmpty(), Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) { social.refreshInbox() }
        else if (social.inbox.isEmpty()) Muted(stringResource(R.string.g2_inbox_empty), Modifier.padding(horizontal = Gutter, vertical = 8.dp))
        LazyColumn {
          // Starting a group is a labelled row at the top, not only an icon in the bar (pilot feedback: it wasn't found).
          item(key = "new-group") { ListRow(stringResource(R.string.g2_new_group), stringResource(R.string.messages_new_group_sub), leading = { Avatar(icon = Icons.Rounded.GroupAdd) }, onClick = onNewGroup); Divider() }
          items(social.inbox.filter { !it.archived }, key = { it.conversationId }) { c ->
            // A listing chat names the customer for the people who run the listing (the server fills other_* only for them); customers see the listing.
            val customerRow = c.kind == "LISTING" && c.otherName != null
            val name = c.otherName ?: c.title ?: stringResource(if (c.kind == "GROUP") R.string.g2_group else R.string.g2_chat)
            ListRow(name, listOfNotNull(if (customerRow) c.title?.let { stringResource(R.string.g2_about, it) } else null, c.lastBody?.let { b -> if (com.bucks.app.data.e2ee.E2eeText.isHidden(b)) stringResource(R.string.e2ee_preview) else b.take(60) }, ago(c.lastAt)).joinToString("  ·  "),
                leading = { Box { if (c.kind == "GROUP") Avatar(icon = Icons.Rounded.Group) else if (c.kind == "DIRECT") Box(Modifier.opensProfile(c.otherId, name)) { Avatar(initials(name), photoUrl = c.otherId?.let { social.photoOf(it) }) } else Avatar(initials(name), photoUrl = c.otherId?.let { social.photoOf(it) }); if (c.kind == "LISTING") Icon(Icons.Rounded.Storefront, null, Modifier.align(Alignment.BottomEnd).size(16.dp), tint = MaterialTheme.colorScheme.primary) } },
                trailing = { Row(verticalAlignment = Alignment.CenterVertically) { if (c.muted) Icon(Icons.Rounded.NotificationsOff, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant); CountBadge(c.unread, Modifier.padding(start = 6.dp)); IconButton({ menuFor = c }) { Icon(Icons.Rounded.MoreVert, stringResource(R.string.g2_more)) } } },
                onClick = { onOpen(c.conversationId) })
            Divider() } }
        }
    }
    menuFor?.let { c -> AlertDialog(onDismissRequest = { menuFor = null }, title = { Text(c.otherName ?: c.title ?: stringResource(R.string.g2_chat)) }, text = { Column {
        TextButton({ social.mute(c.conversationId, !c.muted); menuFor = null }) { Text(stringResource(if (c.muted) R.string.g2_unmute else R.string.g2_mute_notifications)) }
        if (c.kind == "GROUP") TextButton({ leaveFor = c; menuFor = null }) { Text(stringResource(R.string.g2_leave_group), color = MaterialTheme.colorScheme.error) }
        c.otherId?.let { o -> TextButton({ social.block(o); menuFor = null }) { Text(stringResource(R.string.g2_block_name, c.otherName ?: ""), color = MaterialTheme.colorScheme.error) } }
        if (report != null) c.otherId?.let { o -> TextButton({ report(com.bucks.app.ui.social.ReportTarget("PROFILE", o, o, c.otherName ?: "")); menuFor = null }) { Text(stringResource(R.string.g2_report_name, c.otherName ?: ""), color = MaterialTheme.colorScheme.error) } }
    } }, confirmButton = { TextButton({ menuFor = null }) { Text(stringResource(R.string.g2_close)) } }) }
    leaveFor?.let { c -> LeaveGroupDialog(c.title, onConfirm = { social.leaveConversation(c.conversationId); leaveFor = null }, onDismiss = { leaveFor = null }) }
}

@Composable
private fun LeaveGroupDialog(title: String?, onConfirm: () -> Unit, onDismiss: () -> Unit) = AlertDialog(onDismissRequest = onDismiss, title = { Text(if (title != null) stringResource(R.string.g2_leave_named_q, title) else stringResource(R.string.g2_leave_group_q)) },
    text = { Text(stringResource(R.string.g2_leave_group_body)) },
    confirmButton = { TextButton(onConfirm) { Text(stringResource(R.string.g2_leave), color = MaterialTheme.colorScheme.error) } }, dismissButton = { TextButton(onDismiss) { Text(stringResource(R.string.g2_cancel)) } })

/** Pick synced people by name: a search box, then a checklist. Shared by New group and Add people. */
@Composable
private fun PeoplePicker(people: List<ProfileRow>, selected: Set<String>, onToggle: (String) -> Unit, modifier: Modifier = Modifier, emptyText: String) {
    var q by remember { mutableStateOf("") }
    val shown = people.filter { q.isBlank() || it.name.contains(q.trim(), true) || it.area.contains(q.trim(), true) || it.shortCode.contains(q.trim().replace(" ", ""), true) }.sortedBy { it.name.lowercase() }
    Column(modifier) {
        OutlinedTextField(q, { q = it }, placeholder = { Text(stringResource(R.string.g2_search_name_id)) }, leadingIcon = { Icon(Icons.Rounded.Search, null) }, modifier = Modifier.fillMaxWidth().padding(horizontal = Gutter), shape = MaterialTheme.shapes.medium, singleLine = true,
            trailingIcon = { if (q.isNotEmpty()) IconButton({ q = "" }) { Icon(Icons.Rounded.Close, stringResource(R.string.g2_cd_clear)) } })
        if (selected.isNotEmpty()) LazyRow(contentPadding = PaddingValues(horizontal = Gutter, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            items(people.filter { it.id in selected }, key = { it.id }) { p -> Chip(p.name.substringBefore(' '), selected = true, icon = Icons.Rounded.Close) { onToggle(p.id) } } }
        when {
            people.isEmpty() -> Muted(emptyText, Modifier.padding(Gutter))
            shown.isEmpty() -> Muted(stringResource(R.string.g2_picker_no_match, q.trim()), Modifier.padding(Gutter))
        }
        LazyColumn(Modifier.weight(1f, fill = false).padding(top = 4.dp)) { items(shown, key = { it.id }) { p ->
            ListRow(p.name, p.area.ifBlank { pretty(p.shortCode) }, leading = { Avatar(initials(p.name), size = 40, photoUrl = p.photoUrl) }, trailing = { Checkbox(checked = p.id in selected, onCheckedChange = { onToggle(p.id) }) }, onClick = { onToggle(p.id) })
            Divider() } }
    }
}

/** Start a group: name it, tick synced people, Create. Only people synced with you can be members. */
@Composable
fun NewGroupScreen(vm: BucksViewModel, onBack: () -> Unit, onCreated: (String) -> Unit, onSync: (() -> Unit)? = null) {
    val social = vm.social
    var title by remember { mutableStateOf("") }; var selected by remember { mutableStateOf<Set<String>>(emptySet()) }; var creating by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { social.refreshSyncs() }
    ContentColumn(Modifier.fillMaxHeight()) { BucksTopBar(stringResource(R.string.g2_new_group), onBack = onBack)
        Column(Modifier.weight(1f)) {
            Column(Modifier.padding(horizontal = Gutter)) {
                // The name is optional: left blank, the group is named after its first members.
                BucksField(title, { title = it.take(60) }, label = stringResource(R.string.group_name_optional), placeholder = stringResource(R.string.group_name_optional_hint))
                Label(stringResource(R.string.g2_people)); Muted(stringResource(R.string.g2_group_only_synced), Modifier.padding(bottom = 8.dp))
            }
            PeoplePicker(social.synced, selected, onToggle = { id -> selected = if (id in selected) selected - id else selected + id }, modifier = Modifier.weight(1f),
                emptyText = stringResource(R.string.g2_group_none_synced))
            if (social.synced.isEmpty() && onSync != null) SmallButton(stringResource(R.string.group_sync_first), Modifier.padding(horizontal = Gutter), tonal = true, onClick = onSync)
        }
        Column(Modifier.padding(Gutter)) {
            PrimaryButton(when { creating -> stringResource(R.string.g2_creating); selected.isEmpty() -> stringResource(R.string.g2_create_group); else -> pluralStringResource(R.plurals.g2_create_group_with, selected.size, selected.size) }, enabled = selected.isNotEmpty() && !creating) {
                val name = title.trim().ifBlank { defaultGroupName(social.synced.filter { it.id in selected }.map { it.name }) }
                creating = true; social.createGroup(name, selected.toList(), onCreated = onCreated, onFailed = { creating = false }) }
        }
    }
}

/** A group with no name given: its first members' first names, at most 60 characters ("Asha, Ravi and 2 more"). */
internal fun defaultGroupName(names: List<String>): String {
    val first = names.map { it.trim().substringBefore(' ') }.filter { it.isNotBlank() }
    val shown = first.take(3); val more = first.size - shown.size
    val base = when { shown.isEmpty() -> "Group"; more > 0 -> shown.joinToString(", ") + " and $more more"; shown.size == 1 -> shown[0]; else -> shown.dropLast(1).joinToString(", ") + " and " + shown.last() }
    return base.take(60)
}

/** Title row for a group or listing chat: the title itself opens the members sheet or the listing. */
@Composable
private fun ChatTopBar(title: String, subtitle: String?, onBack: () -> Unit, onTitle: (() -> Unit)?, photoUrl: String? = null, avatarIcon: androidx.compose.ui.graphics.vector.ImageVector? = null, actions: @Composable RowScope.() -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.g2_cd_back)) }
        Row(Modifier.weight(1f).clip(MaterialTheme.shapes.small).then(if (onTitle != null) Modifier.clickable(onClick = onTitle) else Modifier).padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            if (avatarIcon != null) Avatar(icon = avatarIcon, size = 36)
            else Avatar(initials(title.ifBlank { "?" }), size = 36, photoUrl = photoUrl)
            Column(Modifier.weight(1f).padding(start = 10.dp)) {
                Text(title, style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (subtitle != null) Muted(subtitle, maxLines = 1)
            }
        }
        actions()
    }
}

/** One row of the chat list: a date pill, the "New messages" line, or a message with its place in a run from one sender. */
private sealed interface ChatEntry { val key: String
    data class Day(val day: java.time.LocalDate) : ChatEntry { override val key = "day-$day" }
    data object Unread : ChatEntry { override val key = "unread" }
    data class Msg(val m: MessageRow, val first: Boolean, val last: Boolean) : ChatEntry { override val key = m.id }
}
/** A run: the same sender, the same day, at most five minutes apart. */
private fun chatEntries(msgs: List<MessageRow>, unreadFrom: String?): List<ChatEntry> {
    val out = ArrayList<ChatEntry>(msgs.size + 8)
    fun sameRun(a: MessageRow?, b: MessageRow?): Boolean { if (a == null || b == null || a.senderId != b.senderId) return false
        val ta = chatInstant(a.createdAt); val tb = chatInstant(b.createdAt); if (ta == null || tb == null) return false
        return chatDay(a.createdAt) == chatDay(b.createdAt) && kotlin.math.abs(tb.epochSecond - ta.epochSecond) <= 300 }
    msgs.forEachIndexed { i, m -> val prev = msgs.getOrNull(i - 1); val next = msgs.getOrNull(i + 1)
        val day = chatDay(m.createdAt); if (day != null && (prev == null || chatDay(prev.createdAt) != day)) out += ChatEntry.Day(day)
        val unread = m.id == unreadFrom; if (unread) out += ChatEntry.Unread
        out += ChatEntry.Msg(m, first = unread || !sameRun(prev, m), last = next?.id == unreadFrom || !sameRun(m, next))
    }
    return out
}

@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
fun CloudChatScreen(vm: BucksViewModel, id: String, onBack: () -> Unit, onOpenListing: (String) -> Unit) {
    val social = vm.social; val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    var msgs by remember { mutableStateOf<List<MessageRow>>(emptyList()) }; var text by remember { mutableStateOf("") }
    var receipts by remember { mutableStateOf<ChatReceipts?>(null) }
    var editing by remember { mutableStateOf<MessageRow?>(null) }; var replyTo by remember { mutableStateOf<MessageRow?>(null) }
    var flash by remember { mutableStateOf<String?>(null) }   // the original a reply quote jumped to, lit up for a moment
    val composerFocus = remember { androidx.compose.ui.focus.FocusRequester() }
    var actionsFor by remember { mutableStateOf<MessageRow?>(null) }; var infoFor by remember { mutableStateOf<MessageRow?>(null) }
    var viewing by remember { mutableStateOf<Triple<String, String, String>?>(null) }   // photo or video open in the viewer: path, mime, name
    var reading by remember { mutableStateOf<Pair<String, String>?>(null) }             // PDF open in the reader: path, name
    var conv by remember { mutableStateOf<ConversationRow?>(null) }; var members by remember { mutableStateOf<List<ConversationMemberRow>>(emptyList()) }; var showMembers by remember { mutableStateOf(false) }
    var loaded by remember { mutableStateOf(false) }; var sending by remember { mutableStateOf(false) }
    // A failed first load says so with a retry, instead of "No messages yet" (realtime and the next open fill it in too).
    var loadFailed by remember { mutableStateOf(false) }; var reload by remember { mutableIntStateOf(0) }
    val listState = rememberLazyListState(); val meId = social.me?.id
    // Shared posts, pages, products and jobs in this chat, resolved together (social wave 1).
    val cards = com.bucks.app.ui.social.rememberCardCache()
    LaunchedEffect(msgs) { cards.want(msgs.filter { it.deletedAt == null }.mapNotNull { CardRef.of(it.card) }) }
    // Plans in this chat (social wave 1, Brief 3: ui/social/Plans.kt), live while the chat is open.
    val plans = com.bucks.app.ui.social.rememberChatPlans(id, msgs); var planSheet by remember { mutableStateOf(false) }
    val reportMsg = com.bucks.app.ui.social.LocalReporter.current
    val clipboard = androidx.compose.ui.platform.LocalClipboardManager.current
    val inboxRow = social.inbox.firstOrNull { it.conversationId == id }
    // How many were unread when the chat opened: the "New messages" line goes above the first of them.
    val unreadAtOpen = remember(id) { inboxRow?.unread ?: 0 }
    val kind = conv?.kind ?: inboxRow?.kind ?: "DIRECT"
    val listingTitle = conv?.title ?: inboxRow?.title ?: stringResource(R.string.g2_listing)
    val customer = if (kind == "LISTING" && members.any { it.profileId == meId && it.role == "ADMIN" }) members.firstOrNull { it.role == "MEMBER" }?.let { social.nameOf(it.profileId) }
        else if (kind == "LISTING" && members.isEmpty()) inboxRow?.otherName else null
    val title = when (kind) { "DIRECT" -> inboxRow?.title ?: stringResource(R.string.g2_chat); "LISTING" -> customer ?: listingTitle; else -> conv?.title ?: inboxRow?.title ?: stringResource(R.string.g2_group) }
    val unreadFrom = remember(id, loaded) { if (!loaded || unreadAtOpen <= 0) null else msgs.filter { it.senderId != meId }.takeLast(unreadAtOpen).firstOrNull()?.id }
    val entries = remember(msgs, unreadFrom) { chatEntries(msgs, unreadFrom) }
    val byId = remember(msgs) { msgs.associateBy { it.id } }
    val youLabel = stringResource(R.string.chat_you)
    fun senderLabel(m: MessageRow) = if (m.senderId == meId) youLabel else social.nameOf(m.senderId)

    LaunchedEffect(id, reload) {
        conv = runCatching { social.conversation(id) }.getOrNull() ?: conv
        com.bucks.app.data.e2ee.E2ee.open(id)   // encrypted chats: join or start the group first (data/e2ee)
        val got = runCatching { social.messages(id) }
        got.onSuccess { msgs = com.bucks.app.data.e2ee.E2ee.display(id, it) }; loadFailed = got.isFailure; loaded = true
        social.markRead(id); receipts = social.receipts(id)
    }
    LaunchedEffect(id, kind) { if (kind != "DIRECT") members = runCatching { social.members(id) }.getOrDefault(emptyList()) }
    // Ticks move while the chat is open; a small check every few seconds (realtime carries new messages, not receipts).
    LaunchedEffect(id) { while (true) { delay(4_000); social.receipts(id)?.let { receipts = it } } }
    DisposableEffect(id) {
        val (channel, flow) = Backend.liveMessages(id)
        val job = scope.launch { runCatching { flow.collect { m -> if (msgs.none { it.id == m.id }) { social.namesFor(listOf(m.senderId)); msgs = msgs + com.bucks.app.data.e2ee.E2ee.display(id, listOf(m)); if (m.senderId != meId) social.markRead(id) } } } }
        onDispose { job.cancel(); Backend.releaseChannel(channel) }
    }
    // Opening: start at "New messages" when there are some, else at the bottom. Afterwards follow new messages only when already at the bottom (or I sent one).
    var positioned by remember(id) { mutableStateOf(false) }
    val atBottom by remember { derivedStateOf { val info = listState.layoutInfo; val last = info.visibleItemsInfo.lastOrNull(); last == null || last.index >= info.totalItemsCount - 2 } }
    var unseenBelow by remember { mutableIntStateOf(0) }
    LaunchedEffect(entries.size, loaded) {
        if (!loaded || entries.isEmpty()) return@LaunchedEffect
        if (!positioned) { positioned = true; val i = entries.indexOfFirst { it is ChatEntry.Unread }; listState.scrollToItem(if (i >= 0) i else entries.size - 1); return@LaunchedEffect }
        val newest = msgs.lastOrNull()
        if (atBottom || newest?.senderId == meId) { listState.animateScrollToItem(entries.size - 1); unseenBelow = 0 } else unseenBelow++
    }
    LaunchedEffect(atBottom) { if (atBottom) unseenBelow = 0 }
    // Tapping a quote: bring the original about a third of the way down the screen and light it up briefly so the eye finds it.
    fun jumpTo(messageId: String) { val i = entries.indexOfFirst { it.key == messageId }; if (i < 0) return
        scope.launch { listState.animateScrollToItem(i, -listState.layoutInfo.viewportSize.height / 3); flash = messageId; delay(1_200); if (flash == messageId) flash = null } }
    // A plan link or reminder opened this chat: bring that plan's card into view once it is loaded (Brief 3).
    LaunchedEffect(com.bucks.app.data.PlanFocus.pending, entries.size, positioned) { if (positioned) com.bucks.app.ui.social.planFocusTarget(id, msgs)?.let { jumpTo(it) } }
    // Reply to a message: from a swipe right on it, or Reply in its menu. Editing gives way, and the keyboard comes up.
    fun startReply(m: MessageRow) { if (editing != null) { editing = null; text = "" }; replyTo = m; runCatching { composerFocus.requestFocus() } }

    // Photos and videos open a preview first (turn, crop, caption); other files go straight away.
    var preview by remember { mutableStateOf<Picked?>(null) }
    var forwarding by remember { mutableStateOf<MessageRow?>(null) }
    fun sendPicked(u: Uri) { val f = Upload.read(ctx, u); when { f == null -> vm.toast(Str.get(R.string.g2_chat_file_open_failed)); f.bytes.size > 25 * 1024 * 1024 -> vm.toast(Str.get(R.string.g2_chat_file_limit)); f.isImage || f.isVideo -> preview = f; else -> social.sendFile(id, f) } }
    val pickImage = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> uri?.let { sendPicked(it) } }
    val camera = com.bucks.app.ui.rememberCamera(onError = { vm.toast(it) }, onPhoto = { sendPicked(it) }, onVideo = { sendPicked(it) })
    val pickFile = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let { sendPicked(it) } }
    var attachMenu by remember { mutableStateOf(false) }
    val mediaOk = !com.bucks.app.data.NudityFlags.blocked(kind)   // a chat media ban (nudity_flags.sql) pauses photos, videos and files
    val listingId = conv?.listingId
    fun submit() { val t = text.trim(); if (t.isEmpty() || sending) return
        editing?.let { e -> val before = msgs.firstOrNull { it.id == e.id }
            social.editMessage(e.id, t) { before?.let { b -> msgs = msgs.map { if (it.id == b.id) b else it } } }; msgs = msgs.map { if (it.id == e.id) it.copy(body = t, editedAt = "now") else it }; editing = null; text = ""; return }
        val reply = replyTo?.id; sending = true
        scope.launch { val m = social.sendNow(id, t, reply); sending = false
            if (m != null) { if (msgs.none { it.id == m.id }) msgs = msgs + m; text = ""; replyTo = null } }
    }

    Column(Modifier.fillMaxSize().imePadding()) {
        var startingCall by remember { mutableStateOf(false) }
        fun placeCall(callKind: String) {
            if (startingCall || com.bucks.app.ui.calls.CallController.active != null) return
            startingCall = true
            scope.launch {
                if (kind == "GROUP") {
                    runCatching { Backend.createCallRoom(conversationId = id, kind = callKind, mode = "GROUP", title = title) }
                        .onSuccess { rm ->
                            val synth = com.bucks.app.data.CallRow(
                                id = rm.id,
                                conversationId = id,
                                callerId = rm.hostId,
                                calleeId = rm.hostId,
                                kind = rm.kind,
                                roomName = rm.roomName,
                                status = "ANSWERED"
                            )
                            com.bucks.app.ui.calls.CallController.active =
                                com.bucks.app.ui.calls.ActiveCall(synth, peerName = title.ifBlank { "Group call" }, incoming = false, roomId = rm.id)
                        }
                        .onFailure { e -> vm.toast(e.message ?: "Could not start group call.") }
                } else {
                    runCatching { Backend.startCall(id, callKind) }
                        .onSuccess { row ->
                            com.bucks.app.ui.calls.CallController.active =
                                com.bucks.app.ui.calls.ActiveCall(row, peerName = title, incoming = false)
                        }
                        .onFailure { e -> vm.toast(e.message ?: "Could not start call.") }
                }
                startingCall = false
            }
        }
        when (kind) {
            "DIRECT" -> { val openPerson = com.bucks.app.ui.social.LocalOpenPerson.current
                ChatTopBar(title, if (inboxRow?.otherId != null) stringResource(R.string.r1_tap_for_profile) else null, onBack, onTitle = inboxRow?.otherId?.let { o -> { openPerson(o) } },
                    photoUrl = inboxRow?.otherId?.let { social.photoOf(it) },
                    actions = {
                        IconButton({ placeCall("AUDIO") }, enabled = !startingCall) { Icon(Icons.Rounded.Call, "Voice call") }
                        IconButton({ placeCall("VIDEO") }, enabled = !startingCall) { Icon(Icons.Rounded.Videocam, "Video call") }
                    }) }
            "LISTING" -> ChatTopBar(title, when { customer != null -> stringResource(R.string.g2_chat_customer_about, listingTitle); listingId != null -> stringResource(R.string.g2_chat_shop_tap); else -> null }, onBack, onTitle = listingId?.let { l -> { onOpenListing(l) } },
                photoUrl = if (customer != null) members.firstOrNull { it.role == "MEMBER" }?.profileId?.let { social.photoOf(it) } else null,
                actions = {
                    IconButton({ placeCall("AUDIO") }, enabled = !startingCall) { Icon(Icons.Rounded.Call, "Voice call") }
                    IconButton({ placeCall("VIDEO") }, enabled = !startingCall) { Icon(Icons.Rounded.Videocam, "Video call") }
                    if (listingId != null) IconButton({ onOpenListing(listingId) }) { Icon(Icons.Rounded.Storefront, stringResource(R.string.g2_open_listing)) }
                    IconButton({ showMembers = true }) { Icon(Icons.Rounded.Group, stringResource(R.string.g2_cd_people_in_chat)) }
                })
            else -> ChatTopBar(title, if (members.isEmpty()) stringResource(R.string.g2_group) else pluralStringResource(R.plurals.g2_members_tap, members.size, members.size), onBack, onTitle = { showMembers = true },
                avatarIcon = Icons.Rounded.Group,
                actions = {
                    IconButton({ placeCall("AUDIO") }, enabled = !startingCall) { Icon(Icons.Rounded.Call, "Group voice call") }
                    IconButton({ placeCall("VIDEO") }, enabled = !startingCall) { Icon(Icons.Rounded.Videocam, "Group video call") }
                    IconButton({ showMembers = true }) { Icon(Icons.Rounded.Group, stringResource(R.string.g2_cd_members)) }
                })
        }
        if (kind == "DIRECT") com.bucks.app.ui.e2ee.E2eeChatLine(id, inboxRow?.otherId, title)   // lock line, opens the safety number
        Box(Modifier.weight(1f)) {
            if (loaded && loadFailed && msgs.isEmpty()) LoadFailedBar(kept = false, Modifier.fillMaxWidth().padding(Gutter).align(Alignment.Center)) { reload++ }
            else if (loaded && msgs.isEmpty()) Muted(stringResource(when (kind) { "GROUP" -> R.string.g2_chat_empty_group; "LISTING" -> R.string.g2_chat_empty_listing; else -> R.string.g2_chat_empty }), Modifier.padding(Gutter).align(Alignment.Center), align = TextAlign.Center)
            LazyColumn(Modifier.fillMaxSize().padding(horizontal = 12.dp), state = listState, contentPadding = PaddingValues(vertical = 8.dp)) {
                items(entries, key = { it.key }) { e -> when (e) {
                    is ChatEntry.Day -> DaySeparator(e.day)
                    ChatEntry.Unread -> UnreadDivider()
                    is ChatEntry.Msg -> { val m = e.m; val mine = m.senderId == meId
                        val bubbleColor = if (mine) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHigh
                        val fg = if (mine) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurface
                        val accent = if (mine) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.primary
                        val lit by androidx.compose.animation.animateColorAsState(if (flash == m.id) MaterialTheme.colorScheme.primary.copy(alpha = .16f) else Color.Transparent, label = "flash")
                        val replyLabel = stringResource(R.string.chat_reply)
                        val isCallCard = m.deletedAt == null && m.attachment?.s("type") == "call"
                        if (isCallCard) {
                            val att = m.attachment!!
                            val cKind = att.s("kind").ifBlank { "AUDIO" }
                            val cStatus = att.s("status").ifBlank { "ENDED" }
                            val cDur = att.s("duration_sec").toIntOrNull() ?: 0
                            val callerId = att.s("caller_id").ifBlank { m.senderId }
                            val iCalled = callerId == meId
                            val missed = cStatus == "MISSED" || cStatus == "BUSY"
                            val video = cKind == "VIDEO"
                            val label = when (cStatus) {
                                "ENDED" -> (if (video) "Video call" else "Voice call") + if (cDur > 0) " · %d:%02d".format(cDur / 60, cDur % 60) else ""
                                "MISSED" -> if (iCalled) (if (video) "No answer · video" else "No answer") else (if (video) "Missed video call" else "Missed voice call")
                                "DECLINED" -> if (iCalled) "Call declined" else "Declined"
                                "BUSY" -> "Line busy"
                                else -> if (video) "Video call" else "Voice call"
                            }
                            val tint = if (missed && !iCalled) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface
                            val iconBg = if (missed && !iCalled) MaterialTheme.colorScheme.errorContainer else MaterialTheme.colorScheme.primaryContainer
                            val iconVec = when {
                                missed && !iCalled -> Icons.Rounded.PhoneMissed
                                video -> Icons.Rounded.Videocam
                                iCalled -> Icons.Rounded.CallMade
                                else -> Icons.Rounded.CallReceived
                            }
                            Row(Modifier.fillMaxWidth().padding(top = if (e.first) 6.dp else 2.dp), horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start) {
                                Surface(
                                    shape = RoundedCornerShape(18.dp),
                                    color = MaterialTheme.colorScheme.surfaceContainerHigh,
                                    tonalElevation = 1.dp,
                                    modifier = Modifier.widthIn(min = 216.dp, max = 300.dp)
                                ) {
                                    Row(Modifier.padding(horizontal = 12.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Box(Modifier.size(40.dp).clip(CircleShape).background(iconBg), contentAlignment = Alignment.Center) {
                                            Icon(iconVec, null, tint = if (missed && !iCalled) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onPrimaryContainer, modifier = Modifier.size(20.dp))
                                        }
                                        Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                                            Text(label, style = MaterialTheme.typography.titleSmall, color = tint, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            Text(chatClock(ctx, m.createdAt), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                        }
                                        if (kind == "DIRECT" || kind == "LISTING") {
                                            FilledTonalIconButton(onClick = { placeCall(cKind) }, enabled = !startingCall, modifier = Modifier.size(38.dp)) {
                                                Icon(if (video) Icons.Rounded.Videocam else Icons.Rounded.Call, "Call back", modifier = Modifier.size(18.dp))
                                            }
                                        }
                                    }
                                }
                            }
                        } else SwipeToReply(enabled = m.deletedAt == null, onReply = { startReply(m) }) {
                        Row(Modifier.fillMaxWidth().padding(top = if (e.first) 6.dp else 2.dp).clip(RoundedCornerShape(14.dp)).background(lit), horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start, verticalAlignment = Alignment.Bottom) {
                            if (!mine && kind != "DIRECT") {
                                if (e.first) Box(Modifier.padding(end = 6.dp).opensProfile(m.senderId, social.nameOf(m.senderId))) {
                                    Avatar(initials(social.nameOf(m.senderId).ifBlank { "?" }), size = 28, photoUrl = social.photoOf(m.senderId))
                                } else Spacer(Modifier.width(34.dp))
                            }
                            Column(Modifier.widthIn(max = 300.dp).clip(bubbleShape(mine, e.first, e.last)).background(bubbleColor)
                                .semantics { if (m.deletedAt == null) customActions = listOf(androidx.compose.ui.semantics.CustomAccessibilityAction(replyLabel) { startReply(m); true }) }
                                .combinedClickable(onClick = {}, onLongClickLabel = stringResource(R.string.chat_more_options), onLongClick = { if (m.deletedAt == null) actionsFor = m }).padding(3.dp)) {
                                if (!mine && kind != "DIRECT" && e.first) Text(social.nameOf(m.senderId), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(start = 9.dp, top = 5.dp, end = 9.dp).opensProfile(m.senderId, social.nameOf(m.senderId)))
                                m.replyTo?.let { r -> val orig = byId[r]
                                    ReplyQuote(vm, orig?.let { senderLabel(it) } ?: "", orig?.let { messageSummary(it) } ?: stringResource(R.string.chat_original_gone), orig?.let { replyThumb(it) }, fg, accent, onClick = orig?.let { { jumpTo(it.id) } }) }
                                if (m.deletedAt == null) m.attachment?.let { a -> val path = a.s("path"); val mime = a.s("mime"); val name = a.s("name")
                                    when {
                                        com.bucks.app.ui.e2ee.isEncryptedAttachment(a) -> com.bucks.app.ui.social.NudityShield(vm, m, kind) { com.bucks.app.ui.e2ee.E2eeAttachment(vm, a, fg) }   // the ban blur and Report nudity cover encrypted files too
                                        mime.startsWith("image/") -> com.bucks.app.ui.social.NudityShield(vm, m, kind) { SignedImage(vm, "chat", path, Modifier.size(240.dp).clip(RoundedCornerShape(16.dp)).clickable { viewing = Triple(path, mime, name) }) }
                                        mime.startsWith("audio/") -> VoiceNoteBubble(vm, path, name, fg, accent)
                                        isPdf(a) -> PdfCard(vm, "chat", path, name, humanSize(a.s("size").toLongOrNull() ?: 0), fg) { reading = path to name }
                                        else -> com.bucks.app.ui.social.NudityShield(vm, m, kind) { Row(Modifier.clip(RoundedCornerShape(14.dp)).background(fg.copy(alpha = .10f)).clickable {
                                            if (mime.startsWith("video/")) viewing = Triple(path, mime, name)
                                            else scope.launch { vm.toast(Str.get(R.string.g2_opening)); if (!com.bucks.app.ui.FileOpener.open(ctx, social, "chat", path, name, mime)) vm.toast(Str.get(R.string.g2_file_cant_open)) } }.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                            Icon(if (mime.startsWith("video/")) Icons.Rounded.PlayCircle else Icons.Rounded.Description, null, tint = fg, modifier = Modifier.size(28.dp))
                                            Column(Modifier.padding(start = 10.dp)) { Text(name, style = MaterialTheme.typography.titleSmall, color = fg, maxLines = 1, overflow = TextOverflow.Ellipsis); Text(humanSize(a.s("size").toLongOrNull() ?: 0), style = MaterialTheme.typography.labelSmall, color = fg.copy(alpha = .8f)) } } }
                                    } }
                                val cardRef = if (m.deletedAt == null) CardRef.of(m.card) else null
                                cardRef?.let { ref -> Box(Modifier.padding(2.dp)) {
                                    if (ref.kind == "plan" && com.bucks.app.data.SocialWave.plans) com.bucks.app.ui.social.PlanCard(vm, plans, ref.id, fg, onFocus = { jumpTo(m.id) })
                                    // A plan card while chat_plans_on is 0 stays read-only; it is in this chat already, so tapping it only lights it up.
                                    else com.bucks.app.ui.social.ChatCard(vm, ref, cards.resolved[ref], fg, onOpen = { if (ref.kind == "plan") jumpTo(m.id) else vm.open(it) }, onVoted = { cards.refresh(ref) }) } }
                                val shownBody = cardRef?.let { CardText.note(m.body, it) } ?: com.bucks.app.ui.social.TranslateUi.shown(m.id, m.body) // Translate (wave 2)
                                if (m.deletedAt == null && m.momentId != null) Text(stringResource(R.string.chat_moment_reply), style = MaterialTheme.typography.labelSmall, color = fg.copy(alpha = .75f), modifier = Modifier.padding(start = 9.dp, end = 9.dp, top = 5.dp))
                                if (m.deletedAt != null) Text(stringResource(R.string.g2_message_deleted), style = MaterialTheme.typography.bodyMedium.copy(fontStyle = androidx.compose.ui.text.font.FontStyle.Italic), color = fg.copy(alpha = .7f), modifier = Modifier.padding(horizontal = 9.dp, vertical = 6.dp))
                                else if (shownBody.isNotBlank()) Text(com.bucks.app.ui.components.Links.annotate(shownBody, accent), style = MaterialTheme.typography.bodyLarge, color = fg, modifier = Modifier.padding(start = 9.dp, end = 9.dp, top = if (m.momentId != null) 2.dp else 5.dp))
                                // Time, "edited" and, on my messages, the ticks: bottom right of the bubble.
                                Row(Modifier.align(Alignment.End).padding(start = 9.dp, end = 7.dp, bottom = 3.dp, top = 1.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Text(listOfNotNull(if (m.editedAt != null) stringResource(R.string.g2_edited) else null, chatClock(ctx, m.createdAt)).joinToString(" · "), style = MaterialTheme.typography.labelSmall, color = fg.copy(alpha = .7f))
                                    if (mine && m.deletedAt == null) { Spacer(Modifier.width(4.dp)); TickMark(tickFor(m.createdAt, receipts), fg, group = kind != "DIRECT") }
                                }
                            }
                        }
                        }
                        com.bucks.app.ui.social.ScamShieldBanner(vm, m, indent = kind != "DIRECT")   // Scam Shield (Brief 4): incoming only, behind scam_shield_on
                        com.bucks.app.ui.social.TranslateNote(m.id, m.body, eligible = m.card == null && m.deletedAt == null && !isCallCard, mine = mine, indent = kind != "DIRECT") // Translate (wave 2)
                    }
                } }
            }
            // Scrolled up: a button back to the newest message, with how many arrived meanwhile.
            androidx.compose.animation.AnimatedVisibility(!atBottom && entries.isNotEmpty(), Modifier.align(Alignment.BottomEnd).padding(16.dp)) {
                BadgedBox(badge = { if (unseenBelow > 0) Badge { Text("$unseenBelow") } }) {
                    SmallFloatingActionButton(onClick = { scope.launch { listState.animateScrollToItem(entries.size - 1) } }, containerColor = MaterialTheme.colorScheme.surfaceContainerHighest) {
                        Icon(Icons.Rounded.KeyboardArrowDown, stringResource(R.string.chat_jump_latest)) }
                }
            }
        }
        if (social.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        com.bucks.app.ui.social.NudityChatHost(vm, kind)   // chat media ban notice and the Report nudity confirmation
        // Above the composer: what I'm replying to, or that I'm editing.
        replyTo?.let { r -> val label = stringResource(R.string.chat_replying_to, senderLabel(r))
            Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(start = 16.dp, top = 2.dp, bottom = 2.dp).semantics(mergeDescendants = false) { contentDescription = label }, verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Reply, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(10.dp))
            ReplyQuote(vm, senderLabel(r), messageSummary(r), replyThumb(r), MaterialTheme.colorScheme.onSurface, MaterialTheme.colorScheme.primary, null, Modifier.weight(1f), lines = 1, framed = false)
            IconButton({ replyTo = null }) { Icon(Icons.Rounded.Cancel, stringResource(R.string.chat_cancel_reply), tint = MaterialTheme.colorScheme.onSurfaceVariant) } } }
        editing?.let { _ -> Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Edit, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp)); Muted(stringResource(R.string.g2_editing), Modifier.weight(1f).padding(start = 8.dp))
            IconButton({ editing = null; text = "" }) { Icon(Icons.Rounded.Close, stringResource(R.string.g2_cd_cancel_edit)) } } }
        var recordingVoice by remember { mutableStateOf(false) }
        var voiceElapsed by remember { mutableIntStateOf(0) }
        val voiceRecorder = remember(ctx) { VoiceRecorder(ctx) }
        val micPerm = androidx.activity.compose.rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
            if (ok) {
                if (voiceRecorder.start()) { recordingVoice = true; voiceElapsed = 0 }
                else vm.toast("Could not start voice recording.")
            } else {
                vm.toast("Allow microphone permission to send voice messages.")
            }
        }
        DisposableEffect(Unit) {
            onDispose { voiceRecorder.cancel() }
        }
        LaunchedEffect(recordingVoice) {
            while (recordingVoice) {
                delay(1000)
                voiceElapsed++
                if (voiceElapsed >= 300) {
                    recordingVoice = false
                    voiceRecorder.stopAndBuild()?.let { social.sendFile(id, it) }
                }
            }
        }
        Surface(tonalElevation = 2.dp) {
            if (recordingVoice) {
                Row(
                    Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 10.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    IconButton({ voiceRecorder.cancel(); recordingVoice = false }) {
                        Icon(Icons.Rounded.Delete, "Discard voice message", tint = MaterialTheme.colorScheme.error)
                    }
                    Row(
                        Modifier.weight(1f).heightIn(min = 44.dp).clip(CircleShape)
                            .background(MaterialTheme.colorScheme.errorContainer.copy(alpha = 0.65f))
                            .padding(horizontal = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Box(Modifier.size(10.dp).clip(CircleShape).background(MaterialTheme.colorScheme.error))
                        Text("Recording · ${formatVoiceClock(voiceElapsed)}", style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold), color = MaterialTheme.colorScheme.onErrorContainer)
                    }
                    FilledIconButton(
                        onClick = {
                            recordingVoice = false
                            val clip = voiceRecorder.stopAndBuild()
                            if (clip != null) social.sendFile(id, clip) else vm.toast("Recording too short.")
                        },
                        modifier = Modifier.size(52.dp)
                    ) { Icon(Icons.AutoMirrored.Rounded.Send, "Send voice message") }
                }
            } else {
                Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 8.dp, vertical = 8.dp), verticalAlignment = Alignment.Bottom) {
                    Box { IconButton({ attachMenu = true }, enabled = !social.busy && editing == null) { Icon(Icons.Rounded.AddCircleOutline, stringResource(R.string.chat_attach), tint = MaterialTheme.colorScheme.primary) }
                        DropdownMenu(attachMenu, { attachMenu = false }) {
                            DropdownMenuItem({ Text(stringResource(R.string.chat_attach_gallery)) }, { attachMenu = false; pickImage.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) }, leadingIcon = { Icon(Icons.Rounded.Image, null) }, enabled = mediaOk)
                            DropdownMenuItem({ Text(stringResource(R.string.g2_take_photo)) }, { attachMenu = false; camera.takePhoto() }, leadingIcon = { Icon(Icons.Rounded.PhotoCamera, null) }, enabled = mediaOk)
                            DropdownMenuItem({ Text(stringResource(R.string.g2_record_video)) }, { attachMenu = false; camera.recordVideo() }, leadingIcon = { Icon(Icons.Rounded.Videocam, null) }, enabled = mediaOk)
                            DropdownMenuItem({ Text(stringResource(R.string.chat_attach_document)) }, { attachMenu = false; pickFile.launch(arrayOf("application/pdf", "*/*")) }, leadingIcon = { Icon(Icons.Rounded.Description, null) }, enabled = mediaOk)
                            com.bucks.app.ui.social.PlanMenuItem(kind) { attachMenu = false; planSheet = true }
                        } }
                    // The server posts the plan's message; load the chat again so it shows even if realtime is slow.
                    if (planSheet) com.bucks.app.ui.social.PlanSheet(vm, id, onDismiss = { planSheet = false },
                        onCreated = { scope.launch { runCatching { social.messages(id) }.getOrNull()?.let { rows -> msgs = com.bucks.app.data.e2ee.E2ee.display(id, rows) } } })
                    TextField(text, { text = it }, placeholder = { Text(stringResource(R.string.g2_message)) }, modifier = Modifier.weight(1f).focusRequester(composerFocus), shape = RoundedCornerShape(24.dp), maxLines = 5,
                        colors = TextFieldDefaults.colors(focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, disabledIndicatorColor = Color.Transparent,
                            focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHighest, unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHighest))
                    Spacer(Modifier.width(6.dp))
                    if (text.isBlank() && editing == null) {
                        FilledIconButton(
                            onClick = {
                                val hasPerm = androidx.core.content.ContextCompat.checkSelfPermission(ctx, android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED
                                if (hasPerm) {
                                    if (voiceRecorder.start()) { recordingVoice = true; voiceElapsed = 0 }
                                    else vm.toast("Could not start voice recording.")
                                } else {
                                    micPerm.launch(android.Manifest.permission.RECORD_AUDIO)
                                }
                            },
                            enabled = !social.busy,
                            modifier = Modifier.size(52.dp)
                        ) { Icon(Icons.Rounded.Mic, "Record voice message") }
                    } else {
                        FilledIconButton(onClick = { submit() }, enabled = text.isNotBlank() && !sending, modifier = Modifier.size(52.dp)) {
                            Icon(if (editing != null) Icons.Rounded.Check else Icons.AutoMirrored.Rounded.Send, stringResource(R.string.g2_cd_send)) }
                    }
                }
            }
        }
    }
    viewing?.let { (path, mime, _) -> com.bucks.app.ui.AttachmentViewer(vm, "chat", path, mime) { viewing = null } }
    preview?.let { p -> MediaPreview(p, onDone = { out, caption -> preview = null
        if (out.bytes.size > 25 * 1024 * 1024) vm.toast(Str.get(R.string.g2_chat_file_limit)) else social.sendFile(id, out, caption) }, onCancel = { preview = null }) }
    forwarding?.let { m -> ForwardSheet(vm, m, exclude = id) { forwarding = null } }
    reading?.let { (path, name) -> PdfReader(vm, "chat", path, name) { reading = null } }
    infoFor?.let { m -> MessageInfoSheet(vm, m) { infoFor = null } }
    // Long press: one sheet with everything that can be done to a message.
    actionsFor?.let { m -> val mine = m.senderId == meId
        ModalBottomSheet(onDismissRequest = { actionsFor = null }, dragHandle = { SheetCloseHandle { actionsFor = null } }) { Column(Modifier.padding(bottom = 24.dp)) {
            Text(messageSummary(m), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 24.dp, vertical = 8.dp))
            @Composable fun action(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, danger: Boolean = false, onClick: () -> Unit) =
                ListItem(headlineContent = { Text(label, color = if (danger) MaterialTheme.colorScheme.error else Color.Unspecified) }, leadingContent = { Icon(icon, null, tint = if (danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant) },
                    modifier = Modifier.clickable { actionsFor = null; onClick() })
            action(Icons.Rounded.Reply, stringResource(R.string.chat_reply)) { startReply(m) }
            val sealed = com.bucks.app.data.e2ee.E2ee.isEncrypted(m.id)   // an encrypted message can't be forwarded or edited (E1)
            if (!sealed && m.attachment?.s("type") != "call" && (m.body.isNotBlank() || m.attachment != null)) action(Icons.Rounded.Forward, stringResource(R.string.chat_forward)) { forwarding = m }
            com.bucks.app.ui.social.translateAction(m.id, m.body)?.let { (label, run) -> action(Icons.Rounded.Translate, stringResource(label), onClick = run) } // Translate (wave 2)
            if (m.body.isNotBlank()) action(Icons.Rounded.ContentCopy, stringResource(R.string.chat_copy)) { clipboard.setText(androidx.compose.ui.text.AnnotatedString(m.body)); vm.toast(Str.get(R.string.chat_copied)) }
            if (mine) action(Icons.Rounded.Info, stringResource(R.string.chat_info)) { infoFor = m }
            if (mine && !sealed && m.body.isNotBlank() && m.card == null) action(Icons.Rounded.Edit, stringResource(R.string.g2_edit)) { replyTo = null; editing = m; text = m.body }
            if (mine) action(Icons.Rounded.Delete, stringResource(R.string.g2_delete_for_everyone), danger = true) { social.deleteMessage(m.id) { msgs = msgs.map { if (it.id == m.id) m else it } }; msgs = msgs.map { if (it.id == m.id) it.copy(body = "", attachment = null, deletedAt = "now") else it } }
            if (com.bucks.app.ui.social.NudityUi.canReport(vm, m, kind)) action(Icons.Rounded.VisibilityOff, stringResource(R.string.nf_report), danger = true) { com.bucks.app.ui.social.NudityUi.ask(m) }
            if (!mine && reportMsg != null) action(Icons.Rounded.Flag, stringResource(R.string.g2_report), danger = true) { reportMsg(com.bucks.app.ui.social.ReportTarget("MESSAGE", m.id, m.senderId, social.nameOf(m.senderId))) }
        } }
    }
    if (showMembers) MembersSheet(vm, id, kind, title, members, onReload = { scope.launch { members = runCatching { social.members(id) }.getOrDefault(emptyList()) } },
        onRenamed = { conv = conv?.copy(title = it) }, onLeft = { showMembers = false; onBack() }, onOpenListing = listingId?.let { l -> { onOpenListing(l) } }, onDismiss = { showMembers = false })
}

/** Forward a message: tick one or more of my chats, then Send. Sending happens on this phone (Social.forward). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ForwardSheet(vm: BucksViewModel, m: MessageRow, exclude: String, onDismiss: () -> Unit) {
    val social = vm.social; var picked by remember { mutableStateOf<Set<String>>(emptySet()) }; var sending by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { social.refreshInbox() }
    val chats = social.inbox.filter { !it.archived && it.conversationId != exclude }
    ModalBottomSheet(onDismissRequest = { if (!sending) onDismiss() }, dragHandle = { SheetCloseHandle { if (!sending) onDismiss() } }) { Column(Modifier.padding(bottom = 24.dp)) {
        Text(stringResource(R.string.chat_forward_to), style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(horizontal = 24.dp))
        Text(messageSummary(m), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 24.dp, vertical = 8.dp))
        if (chats.isEmpty()) Muted(stringResource(R.string.chat_forward_none), Modifier.padding(horizontal = 24.dp, vertical = 12.dp))
        LazyColumn(Modifier.heightIn(max = 420.dp)) { items(chats, key = { it.conversationId }) { c ->
            val name = c.otherName ?: c.title ?: stringResource(if (c.kind == "GROUP") R.string.g2_group else R.string.g2_chat)
            fun toggle() { picked = if (c.conversationId in picked) picked - c.conversationId else picked + c.conversationId }
            ListRow(name, null, leading = { if (c.kind == "GROUP") Avatar(icon = Icons.Rounded.Group, size = 40) else Avatar(initials(name), size = 40, photoUrl = c.otherId?.let { social.photoOf(it) }) },
                trailing = { Checkbox(checked = c.conversationId in picked, onCheckedChange = { toggle() }) }, onClick = { toggle() })
        } }
        PrimaryButton(if (picked.isEmpty()) stringResource(R.string.chat_forward) else pluralStringResource(R.plurals.chat_forward_send, picked.size, picked.size), Modifier.padding(horizontal = 20.dp).padding(top = 12.dp), enabled = picked.isNotEmpty() && !sending) {
            sending = true
            social.forward(m, picked.toList()) { n -> sending = false; if (n > 0) { vm.toast(Str.plural(R.plurals.chat_forwarded, n, n)); onDismiss() } }
        }
    } }
}

/** Who's in a group or listing chat. Groups: add synced people, rename, admins remove, anyone leaves. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MembersSheet(vm: BucksViewModel, conv: String, kind: String, title: String, members: List<ConversationMemberRow>, onReload: () -> Unit, onRenamed: (String) -> Unit, onLeft: () -> Unit, onOpenListing: (() -> Unit)?, onDismiss: () -> Unit) {
    val social = vm.social; val meId = social.me?.id
    val iAmAdmin = members.any { it.profileId == meId && it.role == "ADMIN" }; val group = kind == "GROUP"
    var rename by remember { mutableStateOf<String?>(null) }; var adding by remember { mutableStateOf(false) }; var removeFor by remember { mutableStateOf<ConversationMemberRow?>(null) }; var leaving by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { onReload(); if (group) social.refreshSyncs() }
    LaunchedEffect(members.map { it.profileId }) { if (members.isNotEmpty()) runCatching { social.namesFor(members.map { it.profileId }) } }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) { Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 24.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) { Text(title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (group) IconButton({ rename = title }) { Icon(Icons.Rounded.Edit, stringResource(R.string.g2_rename_group)) } }
        Muted(if (group) pluralStringResource(R.plurals.g2_members_synced_only, members.size, members.size) else stringResource(R.string.g2_listing_chat_info), Modifier.padding(bottom = 8.dp))
        if (group) Row(Modifier.padding(bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) { SmallButton(stringResource(R.string.g2_add_people), tonal = true) { adding = true }; SmallButton(stringResource(R.string.g2_rename), tonal = true) { rename = title } }
        if (!group && onOpenListing != null) SmallButton(stringResource(R.string.g2_open_listing), Modifier.padding(bottom = 6.dp), tonal = true, onClick = onOpenListing)
        if (members.isEmpty()) Muted(stringResource(R.string.g2_loading_people), Modifier.padding(vertical = 12.dp))
        LazyColumn(Modifier.heightIn(max = 320.dp)) { items(members, key = { it.profileId }) { m -> val name = social.nameOf(m.profileId)
            Row(Modifier.fillMaxWidth().opensProfile(m.profileId, name, before = onDismiss).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Avatar(initials(name.ifBlank { "?" }), size = 40, photoUrl = social.photoOf(m.profileId))
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) { Text(if (m.profileId == meId) stringResource(R.string.g2_name_you, name) else name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis); if (m.role == "ADMIN") Muted(stringResource(if (group) R.string.g2_admin else R.string.g2_runs_listing)) }
                if (group && iAmAdmin && m.profileId != meId) IconButton({ removeFor = m }) { Icon(Icons.Rounded.PersonRemove, stringResource(R.string.g2_cd_remove_name, name), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
            }; Divider() } }
        if (group) BadButton(stringResource(R.string.g2_leave_group), Modifier.padding(top = 10.dp)) { leaving = true }
    } }
    rename?.let { r -> AlertDialog(onDismissRequest = { rename = null }, title = { Text(stringResource(R.string.g2_rename_group)) },
        text = { OutlinedTextField(r, { rename = it.take(60) }, placeholder = { Text(stringResource(R.string.g2_group_name)) }, singleLine = true, shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth()) },
        confirmButton = { TextButton({ val t = r.trim(); if (t.isNotEmpty()) social.renameGroup(conv, t) { onRenamed(t) }; rename = null }, enabled = r.isNotBlank()) { Text(stringResource(R.string.g2_save)) } }, dismissButton = { TextButton({ rename = null }) { Text(stringResource(R.string.g2_cancel)) } }) }
    removeFor?.let { m -> AlertDialog(onDismissRequest = { removeFor = null }, title = { Text(stringResource(R.string.g2_remove_member_q, social.nameOf(m.profileId))) }, text = { Text(stringResource(R.string.g2_remove_member_body)) },
        confirmButton = { TextButton({ social.removeFromGroup(conv, m.profileId) { onReload() }; removeFor = null }) { Text(stringResource(R.string.g2_remove), color = MaterialTheme.colorScheme.error) } }, dismissButton = { TextButton({ removeFor = null }) { Text(stringResource(R.string.g2_cancel)) } }) }
    if (leaving) LeaveGroupDialog(title, onConfirm = { leaving = false; social.leaveConversation(conv) { onLeft() } }, onDismiss = { leaving = false })
    if (adding) AddPeopleSheet(vm, conv, already = members.map { it.profileId }.toSet(), onAdded = { adding = false; onReload() }, onDismiss = { adding = false })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AddPeopleSheet(vm: BucksViewModel, conv: String, already: Set<String>, onAdded: () -> Unit, onDismiss: () -> Unit) {
    val social = vm.social; var selected by remember { mutableStateOf<Set<String>>(emptySet()) }; var busy by remember { mutableStateOf(false) }
    val candidates = social.synced.filter { it.id !in already }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) { Column(Modifier.padding(bottom = 24.dp)) {
        Text(stringResource(R.string.g2_add_people), style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(horizontal = Gutter))
        Muted(stringResource(R.string.g2_add_people_info), Modifier.padding(horizontal = Gutter, vertical = 6.dp))
        PeoplePicker(candidates, selected, onToggle = { id -> selected = if (id in selected) selected - id else selected + id }, modifier = Modifier.heightIn(max = 420.dp),
            emptyText = stringResource(if (social.synced.isEmpty()) R.string.g2_add_none_synced else R.string.g2_add_all_in))
        PrimaryButton(if (busy) stringResource(R.string.g2_adding) else if (selected.isEmpty()) stringResource(R.string.g2_add) else pluralStringResource(R.plurals.g2_add_count, selected.size, selected.size), Modifier.padding(Gutter), enabled = selected.isNotEmpty() && !busy) { busy = true; social.addToGroup(conv, selected.toList()) { onAdded() } }
    } }
}
private fun humanSize(b: Long) = when { b >= 1_048_576 -> "%.1f MB".format(b / 1_048_576.0); b >= 1024 -> "${b / 1024} KB"; b > 0 -> "$b B"; else -> "" }


/** A post's photos and video: one fills the width, several scroll sideways. A video shows a play button and streams when tapped. */
@Composable
/** [vote]: the post's arrows, shown in the full-screen viewer so people can recommend a photo or video where they see it. */
/** [onOpen]: when given, a tap hands over the index of the photo or video (among this post's) and the caller shows it; Explore uses it to open a viewer that swipes on to the next post. */
fun PostMedia(vm: BucksViewModel, media: kotlinx.serialization.json.JsonArray, modifier: Modifier = Modifier, vote: com.bucks.app.ui.ViewerVote? = null, onOpen: ((Int) -> Unit)? = null) {
    val items = media.mapNotNull { (it as? JsonObject)?.let { o -> o.s("path").takeIf { p -> p.isNotBlank() }?.let { p -> Triple(p, o.s("mime"), o.s("poster")) } } }
    if (items.isEmpty()) return
    val width = if (items.size == 1) Modifier.fillMaxWidth() else Modifier.width(280.dp)
    val thumbMaxPx = if (items.size == 1) 1080 else 720
    val scroll = rememberScrollState()
    // Tapping a photo opens all of the post's photos and videos full screen, on that one.
    var shown by remember { mutableStateOf<Int?>(null) }
    fun show(i: Int) { if (onOpen != null) onOpen(i) else shown = i }
    Row(modifier.padding(top = 10.dp).then(if (items.size > 1) Modifier.horizontalScroll(scroll) else Modifier), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items.forEachIndexed { i, (path, mime, poster) ->
            val shape = Modifier.then(width).height(260.dp).clip(MaterialTheme.shapes.medium)
            if (mime.startsWith("video/") || path.endsWith(".mp4", true)) Box(shape) {
                PostVideo(vm, path, posterPath = poster, modifier = Modifier.fillMaxSize(), onFullscreen = { show(i) })
                IconButton({ show(i) }, Modifier.align(Alignment.TopEnd).padding(6.dp).size(36.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f))) {
                    Icon(Icons.Rounded.Fullscreen, stringResource(R.string.g2_cd_full_screen), tint = Color.White) }
            }
            else SignedImage(vm, "posts", path, shape.clickable(onClickLabel = stringResource(R.string.g2_cd_view_full_screen)) { show(i) }, maxPx = thumbMaxPx)
        }
    }
    shown?.let { i -> com.bucks.app.ui.MediaViewer(vm, com.bucks.app.ui.ViewerMedia.ofPost(media), start = i, vote = vote) { shown = null } }
}

@Composable
private fun PostVideo(vm: BucksViewModel, path: String, posterPath: String, modifier: Modifier, onFullscreen: () -> Unit) {
    var playing by remember { mutableStateOf(false) }
    val url by produceState<String?>(null, playing) { if (playing) value = runCatching { vm.social.fileUrl("posts", path) }.getOrNull() }
    Box(modifier.background(Color.Black), contentAlignment = Alignment.Center) {
        val u = url
        if (playing && u != null) {
            MomentVideo(u, paused = false, modifier = Modifier.fillMaxSize(), loop = true, showControls = true, onFullscreen = onFullscreen)
        } else if (playing) {
            BucksLoader(color = Color.White, label = stringResource(R.string.g2_cd_loading))
        } else {
            Box(Modifier.fillMaxSize().clickable { playing = true }, contentAlignment = Alignment.Center) {
                if (posterPath.isNotBlank()) {
                    SignedImage(vm, "posts", posterPath, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, maxPx = 800)
                } else {
                    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color(0xFF1F2937), Color(0xFF0F172A)))))
                }
                Box(Modifier.size(60.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.PlayArrow, stringResource(R.string.g2_cd_play_video), Modifier.size(36.dp), tint = Color.White)
                }
                Text(
                    stringResource(R.string.g2_video),
                    color = Color.White,
                    style = MaterialTheme.typography.labelSmall,
                    modifier = Modifier.align(Alignment.BottomStart).padding(10.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 8.dp, vertical = 3.dp)
                )
            }
        }
    }
}


private fun noteIcon(kind: String) = when (kind) {
    "SYNC_REQUEST", "SYNC_ACCEPTED", "SYNC_AUTO", "PAGE_SYNC_REQUEST", "PAGE_SYNC_ACCEPTED" -> Icons.Rounded.PersonAddAlt
    "INVITE" -> Icons.Rounded.MailOutline
    "ORDER_NEW", "ORDER_UPDATE" -> Icons.Rounded.ShoppingBag
    "BOOKING_OFFER", "BOOKING_DECLINED", "BOOKING_CONFIRMED", "BOOKING_COMPLETED", "BOOKING_CANCELLED" -> Icons.Rounded.DirectionsCar
    "RECOMMENDED" -> Icons.Rounded.ArrowUpward
    "LISTING_LIVE" -> Icons.Rounded.Verified
    "NEW_BUSINESS" -> Icons.Rounded.Storefront
    "NEW_PRODUCT" -> Icons.Rounded.NewReleases
    "PRO" -> Icons.Rounded.WorkspacePremium
    "LISTING_PAUSED" -> Icons.Rounded.Block
    "DOCUMENT_VERIFIED", "DOCUMENT_REJECTED" -> Icons.Rounded.Description
    "REVIEW" -> Icons.Rounded.SwapVert
    "JOB_APPLICATION", "JOB_UPDATE" -> Icons.Rounded.WorkOutline
    "MOMENT_SHARE" -> Icons.Rounded.AddCircleOutline
    "ASK" -> Icons.Rounded.QuestionAnswer
    else -> Icons.Rounded.Notifications
}

/** The Notifications tab: newest first, unread in bold with a dot, tap opens the thing it is about, long-press or the x removes it. */
@Composable
private fun NotificationsList(vm: BucksViewModel, onRoute: (String) -> Unit) {
    val social = vm.social; val notes = social.notes; val openPerson = com.bucks.app.ui.social.LocalOpenPerson.current
    LaunchedEffect(Unit) { social.refreshSyncs() }
    if (notes.isEmpty() && social.incoming.isEmpty()) { Column(Modifier.padding(Gutter)) { Text(stringResource(R.string.g2_nothing_new), style = MaterialTheme.typography.titleMedium); Muted(stringResource(R.string.g2_notes_empty), Modifier.padding(top = 4.dp)) }; return }
    LazyColumn {
        // Sync requests waiting for my answer come first, with the answer right here: no trip to the Sync screen.
        if (social.incoming.isNotEmpty()) item(key = "sync-requests") { Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.35f)).padding(bottom = 6.dp)) {
            Text(pluralStringResource(R.plurals.r1_sync_requests, social.incoming.size, social.incoming.size), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(start = Gutter, end = Gutter, top = 14.dp, bottom = 4.dp))
            social.incoming.forEach { p -> Row(Modifier.fillMaxWidth().clickable { openPerson(p.id) }.padding(horizontal = Gutter, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Avatar(initials(p.name.ifBlank { "?" }), size = 40, photoUrl = p.photoUrl)
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) { Text(p.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis); Muted(listOfNotNull(stringResource(R.string.r1_wants_to_sync), p.area.ifBlank { null }).joinToString(" · "), maxLines = 1) }
                SmallButton(stringResource(R.string.g7_id_accept)) { social.acceptSync(p.id) }; Spacer(Modifier.width(6.dp)); SmallButton(stringResource(R.string.g7_id_ignore), tonal = true) { social.unsync(p.id) }
            } } } }
        items(notes, key = { it.id }) { n ->
        val unread = n.readAt == null
        Row(Modifier.fillMaxWidth().clickable { social.markNoteRead(n.id); com.bucks.app.data.Push.tapRoute(n.openRoute, n.route)?.let(onRoute) }.padding(horizontal = Gutter, vertical = 12.dp), verticalAlignment = Alignment.Top) {
            Box(Modifier.size(40.dp).clip(CircleShape).background(if (unread) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
                Icon(noteIcon(n.kind), null, Modifier.size(20.dp), tint = if (unread) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant) }
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(n.title, style = MaterialTheme.typography.titleSmall.copy(fontWeight = if (unread) FontWeight.SemiBold else FontWeight.Normal))
                if (n.body.isNotBlank()) Muted(n.body, maxLines = 2)
                Muted(ago(n.createdAt), Modifier.padding(top = 2.dp))
            }
            if (unread) Box(Modifier.padding(top = 6.dp).size(10.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary))
            IconButton({ social.deleteNote(n.id) }, Modifier.size(32.dp)) { Icon(Icons.Rounded.Close, stringResource(R.string.g2_remove), Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
        Divider()
    } }
}


/**
 * The empty Feed (board "Phase 1a · Feed empty and sync suggestions"): why it is empty, people I may know (suggest_people: mutual
 * syncs, then nearby) and pages near me (suggest_listings: recommended by my syncs, then ↑−↓, then distance), each with Sync, and a
 * way to Explore. Nothing here claims a sync recommended something unless suggest_listings counted one.
 */
@Composable
internal fun FeedColdStart(vm: BucksViewModel, onFindPeople: () -> Unit, onExplore: (() -> Unit)?, intro: Boolean = true) {
    val social = vm.social; val d = vm.discover
    var pages by remember { mutableStateOf<List<ListingSuggestion>?>(null) }
    val sent = remember { androidx.compose.runtime.mutableStateMapOf<String, Boolean>() }
    LaunchedEffect(social.me?.id) {
        if (social.me == null) return@LaunchedEffect
        social.refreshSuggestions(); social.refreshSyncs()
        pages = runCatching { Backend.suggestListings(social.here) }.getOrDefault(emptyList()).filter { it.kind == "BUSINESS" || it.kind == "SKILL" }
    }
    val ink = MaterialTheme.colorScheme.onSurface
    @Composable fun syncButton(state: String, onClick: () -> Unit) {
        val filled = state == "NONE" || state == "INCOMING"
        Box(Modifier.heightIn(min = 40.dp).clip(CircleShape).background(if (filled) ink else MaterialTheme.colorScheme.surfaceContainerHigh)
            .clickable(enabled = filled, role = androidx.compose.ui.semantics.Role.Button, onClick = onClick).padding(horizontal = 14.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
            Text(stringResource(when (state) { "SYNCED" -> R.string.gl_synced; "SENT" -> R.string.gl_requested; "INCOMING" -> R.string.gl_accept; else -> R.string.gl_sync }),
                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.ExtraBold), color = if (filled) MaterialTheme.colorScheme.surface else ink, maxLines = 1)
        }
    }
    Column(Modifier.padding(horizontal = Gutter, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        if (intro) Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(MaterialTheme.colorScheme.surface).border(1.dp, MaterialTheme.colorScheme.outline, RoundedCornerShape(24.dp)).padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.size(64.dp).clip(RoundedCornerShape(22.dp)).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Group, null, Modifier.size(30.dp), tint = ink) }
            Text(stringResource(R.string.gl_feed_empty_title), style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold), textAlign = TextAlign.Center)
            Text(stringResource(R.string.gl_feed_empty_body), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        }
        // Under-18s are not shown people to sync with here (spec v1.2 strict rules); pages only.
        val people = if (vm.safety.isMinor) emptyList() else social.suggestions.take(6)
        if (people.isNotEmpty()) Column {
            Text(stringResource(R.string.gl_people_may_know).uppercase(), style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.ExtraBold), color = MaterialTheme.colorScheme.onSurfaceVariant)
            people.forEach { p ->
                val state = when { social.synced.any { it.id == p.id } -> "SYNCED"; social.incoming.any { it.id == p.id } -> "INCOMING"; sent[p.id] == true -> "SENT"; else -> "NONE" }
                Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f).opensProfile(p.id, p.name), verticalAlignment = Alignment.CenterVertically) {
                        Avatar(initials(p.name), size = 44, photoUrl = social.photoOf(p.id))
                        Column(Modifier.padding(horizontal = 12.dp)) { Text(p.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Muted(if (p.mutual > 0) pluralStringResource(R.plurals.g7_id_mutual, p.mutual, p.mutual) else stringResource(R.string.gl_lives_near), maxLines = 1) } }
                    syncButton(state) { if (state == "INCOMING") social.acceptSync(p.id) else { sent[p.id] = true; social.syncWith(p.id, p.name) } }
                }
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            }
        }
        val pg = pages.orEmpty().take(6)
        if (pg.isNotEmpty()) Column {
            Text(stringResource(R.string.gl_pages_near).uppercase(), style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.ExtraBold), color = MaterialTheme.colorScheme.onSurfaceVariant)
            pg.forEach { l ->
                val state = if (d.isSynced(l.id)) "SYNCED" else "NONE"
                Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f).clickable(role = androidx.compose.ui.semantics.Role.Button) { vm.open(com.bucks.app.ui.nav.Routes.listing(l.id)) }, verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(44.dp).clip(RoundedCornerShape(14.dp)).background(ink), contentAlignment = Alignment.Center) { Text(initials(l.title.ifBlank { "?" }), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.surface) }
                        Column(Modifier.padding(horizontal = 12.dp)) { Text(l.title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Muted(listOfNotNull(l.category.ifBlank { null }, if (l.syncedRecommenders > 0) pluralStringResource(R.plurals.gl_synced_recommend, l.syncedRecommenders, l.syncedRecommenders) else null,
                                l.distanceM?.let { com.bucks.app.ui.formatDistance(it) }).joinToString(" · "), maxLines = 1) } }
                    if (l.id in d.syncing) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp) else syncButton(state) { d.syncListing(l.id, true) }
                }
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            }
        }
        if (people.isEmpty() && pg.isEmpty() && pages != null) SmallButton(stringResource(R.string.g2_feed_find_people), tonal = true, onClick = onFindPeople)
        if (onExplore != null) Box(Modifier.fillMaxWidth().heightIn(min = 52.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surface).border(1.dp, MaterialTheme.colorScheme.outline, CircleShape)
            .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onExplore).padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
            Text(stringResource(R.string.gl_feed_see_popular), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold), color = ink)
        }
    }
}
