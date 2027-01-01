package com.bucks.app.ui.screens

import android.content.Context
import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.bucks.app.R
import com.bucks.app.data.CardRef
import com.bucks.app.data.CardText
import com.bucks.app.data.ChatReceipts
import com.bucks.app.data.MessageReceipt
import com.bucks.app.data.MessageRow
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.FileOpener
import com.bucks.app.ui.Social
import com.bucks.app.ui.components.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Date
import java.util.Locale

// The chat screen's parts (CloudChatScreen): time and day labels, receipt ticks, replies, message info, and PDFs shown inside Bucks.

// ---------- time ----------

/** A message time from the server ("2026-12-10T08:15:30.123456+00:00", or "now" for a row edited on this phone). */
internal fun chatInstant(iso: String?): Instant? {
    val s = iso?.trim()?.replace(' ', 'T') ?: return null
    if (s.isEmpty()) return null
    if (s == "now") return Instant.now()
    return runCatching { OffsetDateTime.parse(s).toInstant() }
        .recoverCatching { Instant.parse(s) }
        .recoverCatching { OffsetDateTime.parse(if (Regex("[+-]\\d\\d$").containsMatchIn(s)) "$s:00" else s).toInstant() }
        .recoverCatching { LocalDateTime.parse(s).toInstant(ZoneOffset.UTC) }
        .getOrNull()
}
internal fun chatDay(iso: String): LocalDate? = chatInstant(iso)?.atZone(ZoneId.systemDefault())?.toLocalDate()

/** "14:05" or "2:05 pm", following the phone's 24-hour setting. */
internal fun chatClock(ctx: Context, iso: String): String = chatInstant(iso)?.let { android.text.format.DateFormat.getTimeFormat(ctx).format(Date.from(it)) } ?: ""

@Composable
internal fun chatDayLabel(d: LocalDate): String {
    val today = LocalDate.now()
    return when (d) {
        today -> stringResource(R.string.chat_today)
        today.minusDays(1) -> stringResource(R.string.chat_yesterday)
        else -> DateTimeFormatter.ofPattern(if (d.year == today.year) "EEE d MMM" else "d MMM yyyy", Locale.getDefault()).format(d)
    }
}

/** The date pill between days. */
@Composable
internal fun DaySeparator(d: LocalDate) = Box(Modifier.fillMaxWidth().padding(vertical = 10.dp), contentAlignment = Alignment.Center) {
    Text(chatDayLabel(d), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.clip(RoundedCornerShape(50)).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(horizontal = 12.dp, vertical = 4.dp))
}

/** "New messages": where the unread part of the chat starts when it opens. */
@Composable
internal fun UnreadDivider() = Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
    HorizontalDivider(Modifier.weight(1f), color = MaterialTheme.colorScheme.primary.copy(alpha = .4f))
    Text(stringResource(R.string.chat_new_messages), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(horizontal = 10.dp))
    HorizontalDivider(Modifier.weight(1f), color = MaterialTheme.colorScheme.primary.copy(alpha = .4f))
}

// ---------- receipts ----------

enum class Tick { SENT, DELIVERED, READ }

/** Where one of my messages has got to, from the chat's receipts (schema.sql "Receipts"). */
internal fun tickFor(createdAt: String, r: ChatReceipts?): Tick {
    val t = chatInstant(createdAt) ?: return Tick.SENT
    val seen = chatInstant(r?.seenUpTo); val delivered = chatInstant(r?.deliveredUpTo)
    return when { seen != null && !seen.isBefore(t) -> Tick.READ; delivered != null && !delivered.isBefore(t) -> Tick.DELIVERED; else -> Tick.SENT }
}

/** Read ticks: light cyan on a dark bubble, deep blue on a light one (the bubble is the theme's primary, which is light in dark themes). */
internal val ReadTickColor = Color(0xFF7DD3FC)
internal val ReadTickColorOnLight = Color(0xFF0A6CDB)

@Composable
internal fun TickMark(t: Tick, fg: Color, group: Boolean) {
    val label = stringResource(when (t) {
        Tick.SENT -> R.string.chat_tick_sent
        Tick.DELIVERED -> if (group) R.string.chat_tick_delivered_all else R.string.chat_tick_delivered
        Tick.READ -> if (group) R.string.chat_tick_read_all else R.string.chat_tick_read
    })
    val cd = stringResource(R.string.chat_cd_status, label)
    Icon(if (t == Tick.SENT) Icons.Rounded.Done else Icons.Rounded.DoneAll, null,
        tint = if (t == Tick.READ) (if (fg.luminance() > .5f) ReadTickColor else ReadTickColorOnLight) else fg.copy(alpha = .75f),
        modifier = Modifier.size(16.dp).semantics { contentDescription = cd })
}

// ---------- message text in one line ----------

private fun JsonObject.str(k: String) = this[k]?.jsonPrimitive?.content ?: ""
internal fun isPdf(a: JsonObject) = a.str("mime") == "application/pdf" || a.str("name").lowercase().endsWith(".pdf") || a.str("path").lowercase().endsWith(".pdf")

/** A message in one line: for a reply quote, the message info sheet and the reply banner. */
@Composable
internal fun messageSummary(m: MessageRow): String = when {
    m.deletedAt != null -> stringResource(R.string.g2_message_deleted)
    // A shared card: its note, or "Shared a post" (social wave 1).
    CardRef.of(m.card) != null -> CardRef.of(m.card)!!.let { r -> CardText.note(m.body, r).ifBlank { stringResource(R.string.sw_shared_thing, cardKindWord(r.kind)) } }
    m.body.isNotBlank() -> m.body
    else -> m.attachment?.let { a -> val mime = a.str("mime")
        when { mime.startsWith("image/") -> stringResource(R.string.chat_photo); mime.startsWith("video/") -> stringResource(R.string.chat_video); mime.startsWith("audio/") -> { val sec = parseVoiceDurationSec(a.str("name")); if (sec > 0) "Voice message · ${formatVoiceClock(sec)}" else "Voice message" }; else -> a.str("name").ifBlank { stringResource(R.string.chat_attachment) } } }
        ?: stringResource(R.string.chat_attachment)
}

@Composable private fun cardKindWord(kind: String) = stringResource(when (kind) {
    "listing" -> R.string.sw_card_listing; "item" -> R.string.sw_card_item; "job" -> R.string.sw_card_job; "plan" -> R.string.sw_card_plan; else -> R.string.sw_card_post }).lowercase()

/** A photo's path when the message is one, for the thumbnail in a reply quote; everything else is said in words. */
internal fun replyThumb(m: MessageRow): String? = if (m.deletedAt == null) m.attachment?.takeIf { it.str("mime").startsWith("image/") }?.str("path")?.ifBlank { null } else null

/**
 * The quoted message: a bar in the accent colour, the sender, the message, and a thumbnail when it was a photo. In a bubble it is
 * framed and tapping it jumps to the original; above the composer it sits bare on one line.
 */
@Composable
internal fun ReplyQuote(vm: BucksViewModel, sender: String, text: String, thumb: String?, fg: Color, accent: Color, onClick: (() -> Unit)?,
                        modifier: Modifier = Modifier, lines: Int = 2, framed: Boolean = true) {
    Row(modifier.then(if (framed) Modifier.padding(start = 1.dp, end = 1.dp, top = 1.dp).clip(RoundedCornerShape(12.dp)).background(fg.copy(alpha = .10f)) else Modifier.padding(vertical = 6.dp))
        .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).height(IntrinsicSize.Min), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(3.dp).fillMaxHeight().clip(RoundedCornerShape(2.dp)).background(accent))
        Column(Modifier.weight(1f, fill = false).padding(horizontal = 10.dp, vertical = 6.dp)) {
            Text(sender, style = MaterialTheme.typography.labelMedium, color = accent, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(text, style = MaterialTheme.typography.bodySmall, color = fg.copy(alpha = .85f), maxLines = lines, overflow = TextOverflow.Ellipsis)
        }
        thumb?.let { SignedImage(vm, "chat", it, Modifier.padding(end = if (framed) 4.dp else 0.dp).size(40.dp).clip(RoundedCornerShape(8.dp))) }
    }
}

/**
 * Swipe a message right to reply: it follows the finger, a reply arrow shows behind it, and past the threshold a haptic tick says
 * letting go will reply. The row only takes the touch once it has moved mostly rightward, so a vertical or diagonal scroll stays with
 * the chat; a drag that starts in the left system-gesture strip stays the back gesture; and a drag the system cancels (it took the touch
 * for back) never replies. [enabled] false for deleted messages.
 */
@Composable
internal fun SwipeToReply(enabled: Boolean, onReply: () -> Unit, content: @Composable () -> Unit) {
    val scope = rememberCoroutineScope(); val haptics = androidx.compose.ui.platform.LocalHapticFeedback.current
    val density = LocalDensity.current
    val replyAt = with(density) { 60.dp.toPx() }
    // The back-gesture strip: the system's own inset where gesture navigation is on, and never narrower than 24 dp.
    val edge = maxOf(WindowInsets.systemGestures.getLeft(density, androidx.compose.ui.unit.LayoutDirection.Ltr).toFloat(), with(density) { 24.dp.toPx() })
    val drag = remember { androidx.compose.animation.core.Animatable(0f) }
    var armed by remember { mutableStateOf(false) }
    var leftInWindow by remember { mutableFloatStateOf(0f) }
    val latestReply by androidx.compose.runtime.rememberUpdatedState(onReply)
    val progress = (drag.value / replyAt).coerceIn(0f, 1f)
    Box(Modifier.fillMaxWidth()
        .onGloballyPositioned { leftInWindow = it.positionInWindow().x }
        .pointerInput(enabled, edge) {
            if (!enabled) return@pointerInput
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                if (leftInWindow + down.position.x < edge) return@awaitEachGesture
                // Decide once the finger has moved past touch slop: mostly rightward takes the touch, anything else is left to scrolling.
                var moved = androidx.compose.ui.geometry.Offset.Zero
                var claimed = false
                while (true) {
                    val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: return@awaitEachGesture
                    if (!change.pressed || change.isConsumed) return@awaitEachGesture
                    moved += change.position - change.previousPosition
                    if (moved.getDistance() > viewConfiguration.touchSlop) {
                        claimed = moved.x > 0 && moved.x > kotlin.math.abs(moved.y) * 1.6f
                        if (claimed) change.consume()
                        break
                    }
                }
                if (!claimed) return@awaitEachGesture
                // Measured from where the finger went down, so the distance it took to decide counts too (a quick flick covers most
                // of the threshold before then).
                var pulled = moved.x
                fun follow() {
                    val shown = if (pulled < replyAt) pulled else replyAt + (pulled - replyAt) * 0.2f
                    scope.launch { drag.snapTo(shown) }
                    if (pulled >= replyAt && !armed) { armed = true; haptics.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress) } else if (pulled < replyAt && armed) armed = false
                }
                follow()
                val lifted = horizontalDrag(down.id) { c ->
                    pulled = (pulled + (c.position.x - c.previousPosition.x)).coerceAtLeast(0f)
                    follow()
                    c.consume()
                }
                if (armed && lifted) latestReply()
                armed = false
                scope.launch { drag.animateTo(0f, androidx.compose.animation.core.spring(dampingRatio = 0.8f)) }
            }
        }) {
        if (progress > 0f) Box(Modifier.align(Alignment.CenterStart).padding(start = 4.dp).size(32.dp).graphicsLayer { alpha = progress; scaleX = 0.6f + 0.4f * progress; scaleY = scaleX }
            .clip(androidx.compose.foundation.shape.CircleShape).background(if (armed) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.Reply, null, tint = if (armed) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
        }
        Box(Modifier.graphicsLayer { translationX = drag.value }) { content() }
    }
}

// ---------- message info ----------

/** Who has one of my messages: read by, delivered to, waiting. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MessageInfoSheet(vm: BucksViewModel, m: MessageRow, onDismiss: () -> Unit) {
    val social = vm.social; val ctx = LocalContext.current
    var rows by remember(m.id) { mutableStateOf<List<MessageReceipt>?>(null) }; var failed by remember(m.id) { mutableStateOf(false) }
    LaunchedEffect(m.id) { val r = social.messageReceipts(m.id); if (r == null) failed = true else rows = r }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) { Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 28.dp)) {
        Text(stringResource(R.string.chat_info), style = MaterialTheme.typography.titleLarge)
        Surface(color = MaterialTheme.colorScheme.primary, contentColor = MaterialTheme.colorScheme.onPrimary, shape = RoundedCornerShape(18.dp), modifier = Modifier.padding(top = 12.dp)) {
            Text(messageSummary(m), style = MaterialTheme.typography.bodyMedium, maxLines = 4, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp))
        }
        val sentAt = chatInstant(m.createdAt)?.let { DateTimeFormatter.ofPattern("d MMM yyyy", Locale.getDefault()).format(it.atZone(ZoneId.systemDefault())) + ", " + chatClock(ctx, m.createdAt) } ?: ""
        Muted(stringResource(R.string.chat_info_sent_at, sentAt), Modifier.padding(top = 8.dp, bottom = 8.dp))
        when {
            failed -> Muted(stringResource(R.string.chat_info_failed), Modifier.padding(vertical = 12.dp))
            rows == null -> BucksLoader(Modifier.padding(vertical = 16.dp))
            else -> {
                val all = rows!!
                InfoSection(vm, stringResource(R.string.chat_info_read_by), Icons.Rounded.DoneAll, ReadTickColor, all.filter { it.read == true })
                InfoSection(vm, stringResource(R.string.chat_info_delivered_to), Icons.Rounded.DoneAll, MaterialTheme.colorScheme.onSurfaceVariant, all.filter { it.delivered && it.read != true })
                InfoSection(vm, stringResource(R.string.chat_info_waiting), Icons.Rounded.Done, MaterialTheme.colorScheme.onSurfaceVariant, all.filter { !it.delivered && it.read != true }, hideWhenEmpty = true)
                if (all.any { it.read == null && it.delivered }) Muted(stringResource(R.string.chat_info_receipts_off), Modifier.padding(top = 6.dp))
            }
        }
        Muted(stringResource(R.string.chat_info_receipts_note), Modifier.padding(top = 14.dp))
    } }
}

@Composable
private fun InfoSection(vm: BucksViewModel, title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, tint: Color, people: List<MessageReceipt>, hideWhenEmpty: Boolean = false) {
    if (people.isEmpty() && hideWhenEmpty) return
    Row(Modifier.padding(top = 14.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(18.dp)); Text(title, style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(start = 8.dp))
    }
    if (people.isEmpty()) Muted(stringResource(R.string.chat_info_nobody))
    people.forEach { p -> val name = vm.social.nameOf(p.profileId)
        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Avatar(initials(name.ifBlank { "?" }), size = 36, photoUrl = vm.social.photos[p.profileId])
            Text(name, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(start = 12.dp), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// ---------- PDFs ----------

/** PDFs from the chat bucket, kept in the cache for a week so the preview and the reader don't fetch them twice. */
internal object PdfFiles {
    private val locks = HashMap<String, Mutex>()
    private fun lockFor(path: String) = synchronized(locks) { locks.getOrPut(path) { Mutex() } }
    suspend fun get(ctx: Context, social: Social, bucket: String, path: String): File = lockFor(path).withLock {
        withContext(Dispatchers.IO) {
            val dir = File(ctx.cacheDir, "pdf").apply { mkdirs(); listFiles()?.forEach { if (System.currentTimeMillis() - it.lastModified() > 7 * 24 * 3600_000L) it.delete() } }
            val f = File(dir, Integer.toHexString("$bucket/$path".hashCode()) + ".pdf")
            if (f.length() > 0) return@withContext f
            val url = social.fileUrl(bucket, path)
            val part = File(dir, f.name + ".part")
            val c = URL(url).openConnection() as HttpURLConnection
            try { c.connectTimeout = 15_000; c.readTimeout = 60_000; check(c.responseCode in 200..299) { "HTTP ${c.responseCode}" }; c.inputStream.use { i -> part.outputStream().use { o -> i.copyTo(o) } } } finally { c.disconnect() }
            check(part.renameTo(f)) { "cache" }
            f
        }
    }
}

/** Page [index] of [f] as a white-backed bitmap [widthPx] wide, and the page count. */
private fun renderPage(r: PdfRenderer, index: Int, widthPx: Int): Bitmap = r.openPage(index).use { p ->
    val w = widthPx.coerceIn(200, 2400); val h = (w.toFloat() * p.height / p.width.coerceAtLeast(1)).toInt().coerceIn(1, 6000)
    Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { b -> b.eraseColor(android.graphics.Color.WHITE); p.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY) }
}

private class Thumb(val bitmap: Bitmap, val pages: Int)
private val thumbs = object : LruCache<String, Thumb>(16 * 1024 * 1024) { override fun sizeOf(key: String, value: Thumb) = value.bitmap.byteCount }

/** A PDF in a chat bubble: the first page, the file name, "PDF · 3 pages · 1.2 MB". Tap to read it inside Bucks. */
@Composable
internal fun PdfCard(vm: BucksViewModel, bucket: String, path: String, name: String, size: String, fg: Color, onOpen: () -> Unit) {
    val ctx = LocalContext.current; val widthPx = with(LocalDensity.current) { 240.dp.roundToPx() }
    var thumb by remember(path) { mutableStateOf<Thumb?>(thumbs.get(path)) }; var failed by remember(path) { mutableStateOf(false) }
    LaunchedEffect(path) {
        if (thumb == null) runCatching {
            val f = PdfFiles.get(ctx, vm.social, bucket, path)
            withContext(Dispatchers.IO) { ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY).use { pfd -> PdfRenderer(pfd).use { r -> Thumb(renderPage(r, 0, widthPx), r.pageCount) } } }
        }.onSuccess { thumb = it; thumbs.put(path, it) }.onFailure { failed = true }
    }
    Column(Modifier.width(240.dp).clip(RoundedCornerShape(14.dp)).background(fg.copy(alpha = .10f)).clickable(onClick = onOpen)) {
        Box(Modifier.fillMaxWidth().height(150.dp).background(Color.White), contentAlignment = Alignment.Center) {
            val t = thumb
            when {
                t != null -> Image(t.bitmap.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alignment = Alignment.TopCenter)
                failed -> Icon(Icons.Rounded.PictureAsPdf, null, tint = Color(0xFFD32F2F), modifier = Modifier.size(40.dp))
                else -> CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp, color = Color(0xFFD32F2F))
            }
        }
        Row(Modifier.padding(horizontal = 10.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(30.dp).clip(RoundedCornerShape(6.dp)).background(Color(0xFFD32F2F)), contentAlignment = Alignment.Center) {
                Text(stringResource(R.string.chat_pdf), style = MaterialTheme.typography.labelSmall, color = Color.White)
            }
            Column(Modifier.padding(start = 10.dp)) {
                Text(name.ifBlank { stringResource(R.string.chat_pdf) }, style = MaterialTheme.typography.titleSmall, color = fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val pages = thumb?.pages?.let { pluralStringResource(R.plurals.chat_pdf_pages, it, it) }
                Text(listOfNotNull(stringResource(R.string.chat_pdf), pages, size.takeIf { it.isNotBlank() }).joinToString(" · "), style = MaterialTheme.typography.labelSmall, color = fg.copy(alpha = .8f), maxLines = 1)
            }
        }
    }
}

/** Reads a PDF inside Bucks: pages one under another, pinch to zoom, double-tap to reset; Share and Open with at the top. */
@Composable
internal fun PdfReader(vm: BucksViewModel, bucket: String, path: String, name: String, onClose: () -> Unit) = Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
    val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    var renderer by remember { mutableStateOf<PdfRenderer?>(null) }; var pfd by remember { mutableStateOf<ParcelFileDescriptor?>(null) }
    var failed by remember { mutableStateOf(false) }; val lock = remember { Mutex() }
    var widthPx by remember { mutableIntStateOf(0) }
    var scale by remember { mutableFloatStateOf(1f) }; var panX by remember { mutableFloatStateOf(0f) }
    val list = rememberLazyListState()
    LaunchedEffect(path) {
        runCatching {
            val f = PdfFiles.get(ctx, vm.social, bucket, path)
            withContext(Dispatchers.IO) { val d = ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY); d to PdfRenderer(d) }
        }.onSuccess { (d, r) -> pfd = d; renderer = r }.onFailure { failed = true }
    }
    DisposableEffect(Unit) { onDispose { scope.launch { lock.withLock { runCatching { renderer?.close() }; runCatching { pfd?.close() } } } } }
    val count = renderer?.pageCount ?: 0
    Box(Modifier.fillMaxSize().background(Color(0xFF202124)).onSizeChanged { widthPx = it.width }) {
        when {
            failed -> Muted(stringResource(R.string.chat_pdf_failed), Modifier.align(Alignment.Center).padding(32.dp))
            renderer == null -> Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) { CircularProgressIndicator(color = Color.White); Text(stringResource(R.string.chat_pdf_loading), color = Color.White, modifier = Modifier.padding(top = 12.dp)) }
            else -> LazyColumn(state = list, contentPadding = PaddingValues(top = 72.dp, bottom = 24.dp, start = 8.dp, end = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxSize()
                    .pointerInput(Unit) { detectTapGestures(onDoubleTap = { scale = 1f; panX = 0f }) }
                    // Two fingers zoom and pan; one finger still scrolls the pages.
                    .pointerInput(Unit) { awaitEachGesture { awaitFirstDown(requireUnconsumed = false)
                        do { val e = awaitPointerEvent()
                            if (e.changes.count { it.pressed } >= 2) { scale = (scale * e.calculateZoom()).coerceIn(1f, 4f); val maxPan = (scale - 1f) * size.width / 2f
                                panX = (panX + e.calculatePan().x).coerceIn(-maxPan, maxPan); e.changes.forEach { it.consume() } }
                        } while (e.changes.any { it.pressed }) } }
                    .graphicsLayer { scaleX = scale; scaleY = scale; translationX = panX }) {
                items(count) { i -> PdfPage(renderer!!, lock, i, widthPx) }
            }
        }
        // Top bar
        Row(Modifier.fillMaxWidth().background(Color.Black.copy(alpha = .55f)).statusBarsPadding().padding(horizontal = 4.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClose) { Icon(Icons.Rounded.Close, stringResource(R.string.chat_close), tint = Color.White) }
            Column(Modifier.weight(1f).padding(horizontal = 4.dp)) {
                Text(name.ifBlank { stringResource(R.string.chat_pdf) }, color = Color.White, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (count > 0) { val page = (list.firstVisibleItemIndex + 1).coerceAtMost(count)
                    Text(stringResource(R.string.chat_pdf_page_of, page, count), color = Color.White.copy(alpha = .75f), style = MaterialTheme.typography.labelMedium) }
            }
            IconButton({ scope.launch { if (!FileOpener.share(ctx, vm.social, bucket, path, "application/pdf")) vm.toast(ctx.getString(R.string.g2_file_cant_open)) } }) { Icon(Icons.Rounded.Share, stringResource(R.string.chat_share), tint = Color.White) }
            IconButton({ scope.launch { if (!FileOpener.open(ctx, vm.social, bucket, path, name.ifBlank { "document.pdf" }, "application/pdf")) vm.toast(ctx.getString(R.string.g2_file_cant_open)) } }) { Icon(Icons.AutoMirrored.Rounded.OpenInNew, stringResource(R.string.chat_open_with), tint = Color.White) }
        }
    }
}

@Composable
private fun PdfPage(r: PdfRenderer, lock: Mutex, index: Int, widthPx: Int) {
    var bmp by remember(index, widthPx) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(index, widthPx) { if (widthPx > 0) bmp = runCatching { lock.withLock { withContext(Dispatchers.IO) { renderPage(r, index, (widthPx * 1.5f).toInt()) } } }.getOrNull() }
    val b = bmp
    if (b != null) Image(b.asImageBitmap(), null, Modifier.fillMaxWidth().aspectRatio(b.width.toFloat() / b.height), contentScale = ContentScale.FillWidth)
    else Box(Modifier.fillMaxWidth().aspectRatio(1f / 1.414f).background(Color.White.copy(alpha = .08f)), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp, color = Color.White) }
}

/** Corner radii that join a run of bubbles from one sender: the inner corners on their side get small. */
internal fun bubbleShape(mine: Boolean, first: Boolean, last: Boolean, big: Dp = 20.dp, small: Dp = 6.dp) = RoundedCornerShape(
    topStart = if (!mine && !first) small else big, topEnd = if (mine && !first) small else big,
    bottomStart = if (!mine && !last) small else big, bottomEnd = if (mine && !last) small else big)
