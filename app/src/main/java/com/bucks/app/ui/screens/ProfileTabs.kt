package com.bucks.app.ui.screens

import com.bucks.app.R
import androidx.compose.ui.res.stringResource
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.screens.manage.CenteredLoading
import kotlinx.coroutines.launch
import com.bucks.app.ui.theme.status
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive

/* The tabs of my own profile below the composer: Feed (posts), Media, Files and Recommendations. */

private fun JsonObject.text(k: String) = this[k]?.jsonPrimitive?.contentOrNull.orEmpty()
internal fun humanBytes(n: Long) = when { n >= 1_048_576 -> "%.1f MB".format(n / 1_048_576.0); n >= 1024 -> "${n / 1024} KB"; else -> "$n B" }

private fun isVisualMedia(path: String, mime: String): Boolean {
    if (mime.startsWith("video/", true) || mime.startsWith("image/", true)) return true
    if (mime.isNotBlank()) return false
    val ext = path.substringAfterLast('.', "").lowercase()
    return ext in setOf("jpg", "jpeg", "png", "webp", "heic", "gif", "mp4", "mov")
}

private fun isVideoMedia(path: String, mime: String): Boolean =
    mime.startsWith("video/", true) || path.endsWith(".mp4", true) || path.endsWith(".mov", true)

/** Photos and videos from posts, three to a row; tap for full size or to play. */
@Composable
fun MyMediaTab(vm: BucksViewModel, personId: String? = null) {
    val me = vm.social.me ?: return
    val targetId = personId ?: me.id
    var rawMedia by remember(targetId) { mutableStateOf<List<Pair<String, String>>?>(null) }
    var failed by remember(targetId) { mutableStateOf(false) }
    LaunchedEffect(targetId) {
        runCatching {
            val mediaArr = if (personId == null || personId == me.id) {
                Backend.myPosts(targetId).flatMap { it.media }
            } else {
                BackendSafety.postsBy(targetId).flatMap { it.media }
            }
            mediaArr.mapNotNull { m ->
                (m as? JsonObject)?.let { o -> o.text("path").takeIf { it.isNotBlank() }?.let { path -> path to o.text("mime") } }
            }
        }.onSuccess { rawMedia = it; failed = false }.onFailure { failed = true }
    }
    val items = rawMedia.orEmpty().filter { (path, mime) -> isVisualMedia(path, mime) }
    var open by remember { mutableStateOf<Int?>(null) }
    when {
        rawMedia == null && !failed -> CenteredLoading()
        failed -> Muted(stringResource(R.string.g5_media_load_failed), Modifier.padding(Gutter))
        items.isEmpty() -> Column(Modifier.padding(Gutter)) { Text(stringResource(R.string.g5_media_empty_title), style = MaterialTheme.typography.titleMedium); Muted(stringResource(R.string.g5_media_empty), Modifier.padding(top = 4.dp)) }
        else -> Column(Modifier.padding(horizontal = Gutter, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            items.withIndex().chunked(3).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    row.forEach { (idx, item) ->
                        val (path, mime) = item
                        val video = isVideoMedia(path, mime)
                        Box(Modifier.weight(1f).aspectRatio(1f).clip(MaterialTheme.shapes.small).clickable { open = idx }, contentAlignment = Alignment.Center) {
                            if (video) { Box(Modifier.fillMaxSize().background(Color.Black)); Icon(Icons.Rounded.PlayArrow, stringResource(R.string.g5_cd_video), Modifier.size(36.dp), tint = Color.White) }
                            else SignedImage(vm, "posts", path, Modifier.fillMaxSize())
                        }
                    }
                    repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
    open?.let { i -> com.bucks.app.ui.MediaViewer(vm, items.map { (path, mime) -> com.bucks.app.ui.ViewerMedia.Stored("posts", path, if (isVideoMedia(path, mime)) "video/mp4" else mime.ifBlank { "image/jpeg" }) }, start = i) { open = null } }
}

/** Non-visual files/documents attached to posts (matches iOS AccountMediaTab part .files). */
@Composable
fun MyFilesTab(vm: BucksViewModel, personId: String? = null) {
    val me = vm.social.me ?: return
    val targetId = personId ?: me.id
    var rawMedia by remember(targetId) { mutableStateOf<List<Pair<String, String>>?>(null) }
    var failed by remember(targetId) { mutableStateOf(false) }
    LaunchedEffect(targetId) {
        runCatching {
            val mediaArr = if (personId == null || personId == me.id) {
                Backend.myPosts(targetId).flatMap { it.media }
            } else {
                BackendSafety.postsBy(targetId).flatMap { it.media }
            }
            mediaArr.mapNotNull { m ->
                (m as? JsonObject)?.let { o -> o.text("path").takeIf { it.isNotBlank() }?.let { path -> path to o.text("mime") } }
            }
        }.onSuccess { rawMedia = it; failed = false }.onFailure { failed = true }
    }
    val files = rawMedia.orEmpty().filter { (path, mime) -> !isVisualMedia(path, mime) }
    PostFilesList(vm, files, loading = rawMedia == null && !failed, failed = failed)
}

/** Shared list for non-visual post file attachments on person, business, and skill Files tabs. */
@Composable
fun PostFilesList(vm: BucksViewModel, files: List<Pair<String, String>>, loading: Boolean = false, failed: Boolean = false, emptyHint: String? = null) {
    var open by remember { mutableStateOf<Pair<String, String>?>(null) }
    when {
        loading -> CenteredLoading()
        failed -> Muted(stringResource(R.string.g5_media_load_failed), Modifier.padding(Gutter))
        files.isEmpty() -> Column(Modifier.padding(Gutter)) {
            Text(stringResource(R.string.gl_tab_files), style = MaterialTheme.typography.titleMedium)
            Muted(emptyHint ?: stringResource(R.string.gl_files_empty), Modifier.padding(top = 4.dp))
        }
        else -> Column(Modifier.padding(bottom = 12.dp)) {
            files.forEach { (path, mime) ->
                val name = path.substringAfterLast('/')
                ListRow(
                    name,
                    mime.ifBlank { null },
                    leading = { Avatar(icon = if (mime.equals("application/pdf", true)) Icons.Rounded.PictureAsPdf else Icons.Rounded.Description, size = 40) },
                    onClick = { open = path to mime },
                )
                Divider()
            }
        }
    }
    open?.let { (path, mime) ->
        com.bucks.app.ui.MediaViewer(vm, listOf(com.bucks.app.ui.ViewerMedia.Stored("posts", path, mime.ifBlank { "application/octet-stream" })), start = 0) { open = null }
    }
}

/** Recommendations: locals I recommended, reviews I gave, and how many people recommended my own listings. */
@Composable
fun MyRecommendationsTab(vm: BucksViewModel, onOpen: (String) -> Unit, personId: String? = null) {
    // [personId] someone else: only the reviews they wrote (readable by anyone); in-person recommendations are readable only by their author.
    val me = vm.social.me ?: return
    val whoId = personId ?: me.id; val own = personId == null || personId == me.id
    var given by remember { mutableStateOf<List<Pair<RecGiven, ListingRow?>>?>(null) }; var reviews by remember { mutableStateOf<List<Pair<ReviewRow, ListingRow?>>?>(null) }; var failed by remember { mutableStateOf(false) }
    LaunchedEffect(whoId) {
        given = if (own) runCatching { Backend.recommendationsIGave(whoId) }.onFailure { failed = true }.getOrNull() else emptyList()
        reviews = runCatching { Backend.reviewsIWrote(whoId) }.getOrNull()
    }
    val st = MaterialTheme.status
    Column(Modifier.padding(bottom = 12.dp)) {
        // Personal only: who recommends my pages is shown on each page's Pro dashboard, not here.
        if (own) SectionTitle(stringResource(R.string.g5_recs_given), Modifier.padding(start = Gutter, end = Gutter, top = 14.dp, bottom = 4.dp))
        if (own) when {
            given == null && !failed -> CenteredLoading()
            failed -> Muted(stringResource(R.string.g5_recs_load_failed), Modifier.padding(horizontal = Gutter))
            given.orEmpty().isEmpty() -> Muted(stringResource(R.string.g5_recs_empty), Modifier.padding(horizontal = Gutter))
            else -> given.orEmpty().forEach { (r, l) -> ListRow(l?.title ?: stringResource(R.string.g5_a_listing), listOfNotNull(l?.category?.ifBlank { null }, l?.area?.ifBlank { null }, ago(r.createdAt)).joinToString(" · "), leading = { Avatar(icon = Icons.Rounded.Verified, size = 40) },
                onClick = l?.let { x -> { onOpen(Routes.listing(x.id)) } }); Divider() }
        }
        SectionTitle(stringResource(R.string.g5_reviews_given), Modifier.padding(start = Gutter, end = Gutter, top = 18.dp, bottom = 4.dp))
        val rv = reviews
        when {
            rv == null -> {}
            rv.isEmpty() -> Muted(stringResource(R.string.g5_reviews_empty), Modifier.padding(horizontal = Gutter))
            else -> rv.forEach { (r, l) -> ListRow(l?.title ?: stringResource(R.string.g5_a_listing), listOfNotNull(r.comment.take(70), ago(r.createdAt)).joinToString(" · "),
                leading = { Icon(if (r.vote > 0) Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward, stringResource(if (r.vote > 0) R.string.g5_cd_recommended else R.string.g5_cd_not_recommended), tint = if (r.vote > 0) st.good else st.bad, modifier = Modifier.padding(8.dp)) },
                onClick = l?.let { x -> { onOpen(Routes.listing(x.id)) } }); Divider() }
        }
    }
}
