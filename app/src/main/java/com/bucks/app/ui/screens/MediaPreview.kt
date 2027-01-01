package com.bucks.app.ui.screens

import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Crop
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.RotateRight
import androidx.compose.material3.Button
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.bucks.app.R
import com.bucks.app.data.PhotoEdit
import com.bucks.app.data.Picked
import com.bucks.app.data.Upload
import kotlin.math.abs
import kotlin.math.min

/**
 * A picked photo or video, full screen, before it goes anywhere: a photo can be turned and cropped; in a chat a caption
 * can go with it. [withCaption] false (the post composer) shows [doneLabel] instead of the caption and Send.
 */
@Composable
fun MediaPreview(picked: Picked, onDone: (Picked, String) -> Unit, onCancel: () -> Unit, withCaption: Boolean = true, doneLabel: String = stringResource(R.string.gl_done)) {
    var turns by remember(picked) { mutableIntStateOf(0) }
    var crop by remember(picked) { mutableStateOf(PhotoEdit.Crop()) }
    var cropping by remember(picked) { mutableStateOf(false) }
    var caption by remember(picked) { mutableStateOf("") }
    val original = remember(picked) { if (picked.isImage) runCatching { BitmapFactory.decodeByteArray(picked.bytes, 0, picked.bytes.size) }.getOrNull() else null }
    val poster = remember(picked) { if (picked.isVideo) Upload.videoPoster(picked.bytes)?.let { BitmapFactory.decodeByteArray(it, 0, it.size) } else null }
    val turned = remember(original, turns) { original?.let { PhotoEdit.turn(it, turns) } }
    // While cropping the whole turned photo shows with the box over it; otherwise the result as it will be sent.
    val shown = remember(turned, crop, cropping) { turned?.let { if (cropping) it else PhotoEdit.crop(it, crop) } ?: poster }

    fun finish() {
        val out = if (picked.isImage) PhotoEdit.apply(picked, turns, crop) ?: picked else picked
        onDone(out, caption.trim())
    }

    Dialog(onDismissRequest = { if (cropping) cropping = false else onCancel() }, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Column(Modifier.fillMaxSize().background(Color.Black).systemBarsPadding().imePadding()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onCancel) { Icon(Icons.Rounded.Close, stringResource(R.string.g2_cancel), tint = Color.White) }
                Spacer(Modifier.weight(1f))
                if (original != null) {
                    IconButton({ turns = (turns + 1) % 4; crop = crop.turned() }) { Icon(Icons.Rounded.RotateRight, stringResource(R.string.media_rotate), tint = Color.White) }
                    IconButton({ cropping = !cropping }) { Icon(Icons.Rounded.Crop, stringResource(R.string.media_crop), tint = if (cropping) MaterialTheme.colorScheme.primary else Color.White) }
                }
            }
            BoxWithConstraints(Modifier.weight(1f).fillMaxWidth().padding(12.dp), contentAlignment = Alignment.Center) {
                val bmp = shown
                if (bmp == null) Text(picked.name, color = Color.White)
                else {
                    val density = LocalDensity.current
                    val boxW = with(density) { maxWidth.toPx() }; val boxH = with(density) { maxHeight.toPx() }
                    val scale = min(boxW / bmp.width, boxH / bmp.height)
                    val w = bmp.width * scale; val h = bmp.height * scale
                    val image = remember(bmp) { bmp.asImageBitmap() }
                    Box(Modifier.size(with(density) { w.toDp() }, with(density) { h.toDp() })) {
                        Image(image, null, Modifier.fillMaxSize(), contentScale = ContentScale.FillBounds)
                        if (picked.isVideo) Icon(Icons.Rounded.PlayCircle, null, Modifier.align(Alignment.Center).size(64.dp), tint = Color.White.copy(alpha = .85f))
                        if (cropping) CropBox(crop, onChange = { crop = it }, Modifier.fillMaxSize())
                    }
                }
            }
            if (cropping) Row(Modifier.fillMaxWidth().padding(12.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton({ crop = PhotoEdit.Crop() }) { Text(stringResource(R.string.media_reset), color = Color.White) }
                Button({ cropping = false }) { Text(stringResource(R.string.gl_done)) }
            } else if (withCaption) Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(caption, { caption = it.take(1000) }, Modifier.weight(1f), placeholder = { Text(stringResource(R.string.media_add_caption)) }, maxLines = 4,
                    shape = RoundedCornerShape(24.dp), colors = OutlinedTextFieldDefaults.colors(focusedTextColor = Color.White, unfocusedTextColor = Color.White,
                        focusedBorderColor = Color.White.copy(alpha = .6f), unfocusedBorderColor = Color.White.copy(alpha = .3f), focusedPlaceholderColor = Color.White.copy(alpha = .6f), unfocusedPlaceholderColor = Color.White.copy(alpha = .6f), cursorColor = Color.White))
                FilledIconButton(::finish, Modifier.padding(start = 8.dp).size(52.dp)) { Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.g2_cd_send)) }
            } else Row(Modifier.fillMaxWidth().padding(12.dp), horizontalArrangement = Arrangement.End) {
                Button(::finish) { Text(doneLabel) }
            }
        }
    }
}

/** The crop box over the photo: drag a corner to resize it, drag inside to move it. */
@Composable
private fun CropBox(crop: PhotoEdit.Crop, onChange: (PhotoEdit.Crop) -> Unit, modifier: Modifier) {
    var current by remember { mutableStateOf(crop) }; current = crop
    val grab = with(LocalDensity.current) { 36.dp.toPx() }
    Canvas(modifier.pointerInput(Unit) {
        var corner = -1 // 0 top-left, 1 top-right, 2 bottom-right, 3 bottom-left, 4 move
        detectDragGestures(onDragStart = { at ->
            val c = current; val w = size.width.toFloat(); val h = size.height.toFloat()
            val corners = listOf(Offset(c.l * w, c.t * h), Offset(c.r * w, c.t * h), Offset(c.r * w, c.b * h), Offset(c.l * w, c.b * h))
            corner = corners.indexOfFirst { abs(it.x - at.x) < grab && abs(it.y - at.y) < grab }
            if (corner < 0) corner = if (at.x in c.l * w..c.r * w && at.y in c.t * h..c.b * h) 4 else -1
        }) { change, drag ->
            if (corner < 0) return@detectDragGestures
            change.consume()
            val dx = drag.x / size.width; val dy = drag.y / size.height; val c = current; val m = PhotoEdit.Crop.MIN
            val next = when (corner) {
                0 -> c.copy(l = (c.l + dx).coerceIn(0f, c.r - m), t = (c.t + dy).coerceIn(0f, c.b - m))
                1 -> c.copy(r = (c.r + dx).coerceIn(c.l + m, 1f), t = (c.t + dy).coerceIn(0f, c.b - m))
                2 -> c.copy(r = (c.r + dx).coerceIn(c.l + m, 1f), b = (c.b + dy).coerceIn(c.t + m, 1f))
                3 -> c.copy(l = (c.l + dx).coerceIn(0f, c.r - m), b = (c.b + dy).coerceIn(c.t + m, 1f))
                else -> { val mx = dx.coerceIn(-c.l, 1f - c.r); val my = dy.coerceIn(-c.t, 1f - c.b); PhotoEdit.Crop(c.l + mx, c.t + my, c.r + mx, c.b + my) }
            }
            current = next; onChange(next)
        }
    }) {
        val c = crop; val l = c.l * size.width; val t = c.t * size.height; val r = c.r * size.width; val b = c.b * size.height
        val shade = Color.Black.copy(alpha = .55f)
        drawRect(shade, Offset.Zero, Size(size.width, t))
        drawRect(shade, Offset(0f, b), Size(size.width, size.height - b))
        drawRect(shade, Offset(0f, t), Size(l, b - t))
        drawRect(shade, Offset(r, t), Size(size.width - r, b - t))
        drawRect(Color.White, Offset(l, t), Size(r - l, b - t), style = Stroke(2.dp.toPx()))
        // Thirds, as a guide.
        for (i in 1..2) {
            val x = l + (r - l) * i / 3; val y = t + (b - t) * i / 3
            drawLine(Color.White.copy(alpha = .4f), Offset(x, t), Offset(x, b), 1.dp.toPx())
            drawLine(Color.White.copy(alpha = .4f), Offset(l, y), Offset(r, y), 1.dp.toPx())
        }
        val k = 6.dp.toPx()
        listOf(Offset(l, t), Offset(r, t), Offset(r, b), Offset(l, b)).forEach { drawCircle(Color.White, k, it) }
    }
}
