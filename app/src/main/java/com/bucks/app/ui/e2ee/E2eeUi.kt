package com.bucks.app.ui.e2ee

import android.content.Intent
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import com.bucks.app.R
import com.bucks.app.data.Str
import com.bucks.app.data.e2ee.E2ee
import com.bucks.app.data.e2ee.SafetyNumbers
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.BucksTopBar
import com.bucks.app.ui.components.Gutter
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.PrimaryButton
import com.bucks.app.ui.components.qrBitmap
import com.bucks.app.ui.components.scanQr
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File

/**
 * The line under an encrypted direct chat's header: a lock and "End-to-end encrypted". Tapping it opens the safety number.
 * Shows nothing for a chat that isn't encrypted on this phone.
 */
@Composable
fun E2eeChatLine(conv: String, otherId: String?, otherName: String) {
    if (E2ee.chats[conv] != E2ee.Chat.ENCRYPTED) return
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clickable(enabled = otherId != null) { open = true }.padding(horizontal = Gutter, vertical = 4.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Lock, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(stringResource(R.string.e2ee_header), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(start = 6.dp))
    }
    if (open && otherId != null) SafetyNumberScreen(conv, otherId, otherName) { open = false }
}

/** Safety number: the 60 digits in 12 groups of 5, the QR code of them, and "Scan their code" to compare with the other phone. */
@Composable
fun SafetyNumberScreen(conv: String, otherId: String, otherName: String, onClose: () -> Unit) {
    val ctx = LocalContext.current
    var digits by remember { mutableStateOf<String?>(null) }; var loaded by remember { mutableStateOf(false) }
    var verdict by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(conv, otherId) { digits = E2ee.safetyNumber(conv, otherId); loaded = true }
    val match = stringResource(R.string.e2ee_safety_match); val mismatch = stringResource(R.string.e2ee_safety_mismatch, otherName); val notCode = stringResource(R.string.e2ee_safety_not_code)
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                BucksTopBar(stringResource(R.string.e2ee_safety_title), onBack = onClose)
                Column(Modifier.padding(horizontal = Gutter), horizontalAlignment = Alignment.CenterHorizontally) {
                    val d = digits
                    if (d == null) { if (loaded) Muted(stringResource(R.string.e2ee_safety_waiting), Modifier.padding(vertical = 24.dp)) else CircularProgressIndicator(Modifier.padding(24.dp)) }
                    else {
                        val qr = remember(d) { qrBitmap(SafetyNumbers.qr(d), 560).asImageBitmap() }
                        Image(qr, stringResource(R.string.e2ee_safety_qr_cd), Modifier.padding(top = 12.dp).size(220.dp).clip(RoundedCornerShape(12.dp)).background(Color.White))
                        SafetyDigits(d, Modifier.padding(top = 16.dp))
                        PrimaryButton(stringResource(R.string.e2ee_safety_scan), Modifier.padding(top = 16.dp).fillMaxWidth()) {
                            scanQr(ctx, onResult = { raw -> verdict = when (SafetyNumbers.matches(d, raw)) { true -> match; false -> mismatch; null -> notCode } }, onError = { verdict = it })
                        }
                        verdict?.let { v -> Text(v, style = MaterialTheme.typography.titleSmall, color = if (v == match) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error,
                            textAlign = TextAlign.Center, modifier = Modifier.padding(top = 12.dp)) }
                    }
                    Text(stringResource(R.string.e2ee_safety_compare, otherName), style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 20.dp))
                    Muted(stringResource(R.string.e2ee_safety_history), Modifier.padding(top = 12.dp, bottom = 32.dp), align = TextAlign.Center)
                }
            }
        }
    }
}

@Composable
private fun SafetyDigits(d: String, modifier: Modifier = Modifier) {
    val groups = SafetyNumbers.groups(d)
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        groups.chunked(4).forEach { row ->
            Text(row.joinToString("   "), style = MaterialTheme.typography.titleMedium.copy(fontFamily = FontFamily.Monospace), modifier = Modifier.padding(vertical = 3.dp))
        }
    }
}

private fun JsonObject.s(k: String) = this[k]?.jsonPrimitive?.content ?: ""

/** True for an attachment [E2ee.display] made from an encrypted message (it carries its key). */
fun isEncryptedAttachment(a: JsonObject) = a.s("key").isNotEmpty() && a.s("nonce").isNotEmpty()

/** An encrypted attachment in a bubble: a photo is decrypted and shown; anything else is a row that decrypts and opens it. */
@Composable
fun E2eeAttachment(vm: BucksViewModel, a: JsonObject, fg: Color) {
    val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    val path = a.s("path"); val mime = a.s("mime"); val name = a.s("name").ifBlank { "file" }
    val failed = stringResource(R.string.e2ee_file_failed)
    if (mime.startsWith("image/")) {
        var bmp by remember(path) { mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null) }
        LaunchedEffect(path) {
            bmp = runCatching { val b = E2ee.fileBytes(path, a.s("key"), a.s("nonce")); withContext(Dispatchers.Default) { BitmapFactory.decodeByteArray(b, 0, b.size)?.asImageBitmap() } }.getOrNull()
        }
        Box(Modifier.size(240.dp).clip(RoundedCornerShape(16.dp)).background(fg.copy(alpha = .08f)).clickable { scope.launch { if (!openDecrypted(ctx, path, a, name, mime)) vm.toast(failed) } }, contentAlignment = Alignment.Center) {
            bmp?.let { Image(it, name, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) } ?: CircularProgressIndicator(Modifier.size(24.dp))
        }
    } else Row(Modifier.clip(RoundedCornerShape(14.dp)).background(fg.copy(alpha = .10f)).clickable { scope.launch { if (!openDecrypted(ctx, path, a, name, mime)) vm.toast(failed) } }.padding(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Description, null, tint = fg, modifier = Modifier.size(28.dp))
        Text(name, style = MaterialTheme.typography.titleSmall, color = fg, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 10.dp))
    }
}

/** Decrypts into the app's "opened" cache (cleared after a day, as other opened files are) and hands it to an app that opens [mime]. */
private suspend fun openDecrypted(ctx: android.content.Context, path: String, a: JsonObject, name: String, mime: String): Boolean = runCatching {
    val bytes = E2ee.fileBytes(path, a.s("key"), a.s("nonce"))
    val f = withContext(Dispatchers.IO) {
        File(File(ctx.cacheDir, "opened").apply { mkdirs() }, name.replace(Regex("[^A-Za-z0-9._-]"), "_").takeLast(80).ifBlank { "file" }).apply { writeBytes(bytes) }
    }
    val uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.files", f)
    ctx.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime.ifBlank { "*/*" }).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
    true
}.getOrDefault(false)

/** The text for a failure to send in an encrypted chat. */
fun e2eeSendError(e: Throwable): String? = when (e) {
    is E2ee.NotReady -> Str.get(R.string.e2ee_setting_up)
    is com.bucks.app.data.e2ee.PayloadTooLong -> Str.get(R.string.e2ee_too_long)
    else -> null
}
