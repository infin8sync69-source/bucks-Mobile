package com.bucks.app.ui.social

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.PostRow
import com.bucks.app.data.SocialWave
import com.bucks.app.data.Str
import com.bucks.app.data.friendlyError
import com.bucks.app.data.postById
import com.bucks.app.data.postMomentFromPost
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.BucksLoader
import com.bucks.app.ui.components.PrimaryButton
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.ByteArrayOutputStream
import java.util.UUID

/**
 * Draws a public post as a sticker for a Moment (docs/SOCIAL_WAVE.md Brief 1): a rounded card in the middle of a soft gradient
 * sampled from the post's photo. [full] shows the photo with a line of text; otherwise a quote card with the words. Older builds
 * only see this picture, so everything a viewer needs is in it.
 */
object MomentSticker {
    const val W = 1080; const val H = 1920
    private val brand = intArrayOf(0xFF6D4AFF.toInt(), 0xFF2A1B6B.toInt())

    /** Two soft colours from the photo (its top and bottom halves), darkened so white text reads on them. */
    fun sample(photo: Bitmap?): IntArray {
        photo ?: return brand
        val tiny = Bitmap.createScaledBitmap(photo, 2, 2, true)
        fun avg(a: Int, b: Int): Int { val r = ((a shr 16 and 255) + (b shr 16 and 255)) / 2; val g = ((a shr 8 and 255) + (b shr 8 and 255)) / 2; val bl = ((a and 255) + (b and 255)) / 2
            val k = 0.62f; return (0xFF shl 24) or ((r * k).toInt() shl 16) or ((g * k).toInt() shl 8) or (bl * k).toInt() }
        return intArrayOf(avg(tiny.getPixel(0, 0), tiny.getPixel(1, 0)), avg(tiny.getPixel(0, 1), tiny.getPixel(1, 1))).also { if (tiny != photo) tiny.recycle() }
    }

    fun draw(photo: Bitmap?, full: Boolean, author: String, body: String, overlay: String): Bitmap {
        val out = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888); val c = Canvas(out)
        val colors = sample(photo)
        c.drawRect(0f, 0f, W.toFloat(), H.toFloat(), Paint().apply { shader = LinearGradient(0f, 0f, W.toFloat(), H.toFloat(), colors[0], colors[1], Shader.TileMode.CLAMP) })
        val cardW = 860f; val left = (W - cardW) / 2; val pad = 48f; val radius = 56f
        val namePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFF1B1B1F.toInt(); textSize = 40f; typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD) }
        val textPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFF2B2B31.toInt(); textSize = if (full) 38f else 58f; typeface = if (full) Typeface.DEFAULT else Typeface.create(Typeface.SERIF, Typeface.BOLD) }
        val inner = (cardW - 2 * pad).toInt()
        fun layout(t: String, p: TextPaint, lines: Int) = StaticLayout.Builder.obtain(t, 0, t.length, p, inner).setAlignment(Layout.Alignment.ALIGN_NORMAL).setMaxLines(lines).setEllipsize(android.text.TextUtils.TruncateAt.END).build()
        val words = body.trim().ifBlank { " " }
        val text = layout(if (full) words else "“$words”", textPaint, if (full) 2 else 7)
        val name = layout(author.ifBlank { "Bucks" }, namePaint, 1)
        val showPhoto = full && photo != null
        val photoH = if (showPhoto) (cardW * photo!!.height / photo.width).coerceIn(480f, 1000f) else 0f
        val cardH = photoH + pad + name.height + 16f + (if (body.isBlank() && full) 0 else text.height) + pad
        val top = (H - cardH) / 2 + 40f
        val rect = RectF(left, top, left + cardW, top + cardH)
        c.drawRoundRect(RectF(rect.left, rect.top + 18f, rect.right, rect.bottom + 18f), radius, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0x33000000 })
        c.drawRoundRect(rect, radius, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFFFFFFFF.toInt() })
        var y = top
        if (showPhoto) {
            c.save(); c.clipPath(Path().apply { addRoundRect(RectF(left, top, left + cardW, top + photoH), floatArrayOf(radius, radius, radius, radius, 0f, 0f, 0f, 0f), Path.Direction.CW) })
            val scale = maxOf(cardW / photo!!.width, photoH / photo.height); val dw = photo.width * scale; val dh = photo.height * scale
            c.drawBitmap(photo, null, RectF(left + (cardW - dw) / 2, top + (photoH - dh) / 2, left + (cardW + dw) / 2, top + (photoH + dh) / 2), Paint(Paint.FILTER_BITMAP_FLAG))
            c.restore(); y += photoH
        }
        y += pad
        if (!full) { c.save(); c.translate(left + pad, y); text.draw(c); c.restore(); y += text.height + 24f }
        c.save(); c.translate(left + pad, y); name.draw(c); c.restore(); y += name.height + 16f
        if (full && body.isNotBlank()) { c.save(); c.translate(left + pad, y); text.draw(c); c.restore() }
        if (overlay.isNotBlank()) {
            val op = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFFFFFFFF.toInt(); textSize = 64f; typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD); setShadowLayer(12f, 0f, 4f, 0x66000000) }
            val ol = StaticLayout.Builder.obtain(overlay, 0, overlay.length, op, W - 160).setAlignment(Layout.Alignment.ALIGN_CENTER).setMaxLines(3).build()
            c.save(); c.translate(80f, (top - ol.height - 60f).coerceAtLeast(140f)); ol.draw(c); c.restore()
        }
        return out
    }

    fun jpeg(b: Bitmap): ByteArray = ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.JPEG, 88, it) }.toByteArray()
}

/** The post's first photo (or a video's still frame) as a path in the posts bucket, if it has one. */
internal fun firstPhotoPath(p: PostRow): String? = p.media.firstNotNullOfOrNull { e ->
    val o = runCatching { e.jsonObject }.getOrNull() ?: return@firstNotNullOfOrNull null
    val mime = o["mime"]?.jsonPrimitive?.content.orEmpty()
    when { mime.startsWith("image/") -> o["path"]?.jsonPrimitive?.content; else -> o["poster"]?.jsonPrimitive?.content }
}

/** Add to Moment for a PUBLIC post: preview the sticker, switch photo/quote with a tap, add a line of text, share. */
@Composable
fun PostToMomentScreen(vm: BucksViewModel, postId: String, onClose: () -> Unit) {
    val social = vm.social; val scope = rememberCoroutineScope()
    var post by remember { mutableStateOf<PostRow?>(null) }; var photo by remember { mutableStateOf<Bitmap?>(null) }
    var full by remember { mutableStateOf(true) }; var overlay by remember { mutableStateOf("") }
    var preview by remember { mutableStateOf<Bitmap?>(null) }; var posting by remember { mutableStateOf(false) }
    LaunchedEffect(postId) {
        val p = runCatching { Backend.postById(postId) }.getOrNull()
        if (p == null || p.visibility != "PUBLIC" || !SocialWave.moment) { vm.toast(Str.get(R.string.sw_moment_public_only)); onClose(); return@LaunchedEffect }
        social.namesFor(listOf(p.authorId)); post = p
        photo = firstPhotoPath(p)?.let { path -> withContext(Dispatchers.IO) { runCatching {
            val url = Backend.signedUrl("posts", path)
            java.net.URL(url).openStream().use { s -> BitmapFactory.decodeStream(s, null, BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888 }) }
        }.getOrNull() } }
        full = photo != null
    }
    val author = post?.let { social.nameOf(it.authorId) }.orEmpty()
    LaunchedEffect(post, photo, full, overlay, author) { val p = post ?: return@LaunchedEffect
        preview = withContext(Dispatchers.Default) { MomentSticker.draw(photo, full, author, p.body, overlay.trim()) } }
    fun share() { val p = post ?: return; val me = social.me?.id ?: return; val img = preview ?: return
        posting = true
        scope.launch {
            runCatching {
                val bytes = withContext(Dispatchers.Default) { MomentSticker.jpeg(img) }
                val path = "$me/${UUID.randomUUID().toString().replace("-", "")}.jpg"
                Backend.upload("moments", path, bytes)
                // A Nearby Moment needs a place, and this one has none: it goes to my Syncs (or Close friends) instead.
                val audience = (social.settings?.momentsAudience ?: "SYNCED").let { if (it == "LOCAL") "SYNCED" else it }
                Backend.postMomentFromPost(me, path, "", audience, p.id)
            }.onSuccess { com.bucks.app.data.Analytics.log(com.bucks.app.data.Analytics.MOMENT_CREATED, "from_post" to true); vm.toast(Str.get(R.string.sw_moment_shared)); social.refreshTray(); onClose() }
             .onFailure { vm.toast(friendlyError(it)) }
            posting = false
        }
    }
    Column(Modifier.fillMaxSize().background(Color.Black).statusBarsPadding().navigationBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClose) { Icon(Icons.Rounded.Close, stringResource(R.string.g2_close), tint = Color.White) }
            Text(stringResource(R.string.sw_moment_title), color = Color.White, style = MaterialTheme.typography.titleMedium)
        }
        Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 24.dp), contentAlignment = Alignment.Center) {
            val b = preview
            if (b == null) BucksLoader(color = Color.White)
            else Image(b.asImageBitmap(), stringResource(R.string.sw_moment_hint), Modifier.fillMaxSize()
                .clickable(role = Role.Button, enabled = photo != null, onClickLabel = stringResource(R.string.sw_moment_hint)) { full = !full }, contentScale = ContentScale.Fit)
        }
        Column(Modifier.padding(16.dp)) {
            if (photo != null) Text(stringResource(R.string.sw_moment_hint), color = Color.White.copy(alpha = .7f), style = MaterialTheme.typography.bodySmall)
            OutlinedTextField(overlay, { overlay = it.take(80) }, placeholder = { Text(stringResource(R.string.sw_moment_text), color = Color.White.copy(alpha = .6f)) }, singleLine = true,
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp), shape = MaterialTheme.shapes.medium,
                colors = OutlinedTextFieldDefaults.colors(focusedTextColor = Color.White, unfocusedTextColor = Color.White, focusedBorderColor = Color.White, unfocusedBorderColor = Color.White.copy(alpha = .5f), cursorColor = Color.White))
            PrimaryButton(stringResource(R.string.sw_moment_share), Modifier.padding(top = 12.dp), enabled = preview != null && !posting) { share() }
        }
    }
}
