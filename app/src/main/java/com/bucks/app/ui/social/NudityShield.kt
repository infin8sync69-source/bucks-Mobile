package com.bucks.app.ui.social

import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.MessageRow
import com.bucks.app.data.NudityFlags
import com.bucks.app.data.NudityRules
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.nav.Routes
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive

/*
 * Chat screen pieces for nudity reports and chat media bans (data/NudityFlags.kt). The chat screen calls each in a line:
 * NudityShield around a photo or video, NudityUi.canReport for the long-press sheet, and NudityChatHost above the composer.
 */

private fun JsonObject?.str(k: String) = this?.get(k)?.jsonPrimitive?.contentOrNull.orEmpty()

object NudityUi {
    /** The message whose "Report nudity" confirmation is open. */
    var asking by mutableStateOf<MessageRow?>(null)
    fun canReport(vm: BucksViewModel, m: MessageRow, chatKind: String) =
        NudityRules.canReport(NudityFlags.on, m.senderId == vm.social.me?.id, m.deletedAt != null, chatKind, m.attachment.str("mime"))
    fun ask(m: MessageRow) { asking = m }
}

/**
 * An incoming photo or video from someone I don't Sync with, in a direct or group chat, stays blurred until tapped, with "Report nudity"
 * on it. Android has no built-in detector, so this is by who sent it, never by what it shows; nothing about it leaves the phone.
 */
@Composable
fun NudityShield(vm: BucksViewModel, m: MessageRow, chatKind: String, content: @Composable () -> Unit) {
    var shown by rememberSaveable(m.id) { mutableStateOf(false) }
    val mine = m.senderId == vm.social.me?.id
    val synced = vm.social.synced.any { it.id == m.senderId }
    if (shown || !NudityRules.blur(NudityFlags.on, mine, chatKind, m.attachment.str("mime"), synced)) { content(); return }
    // Blur needs Android 12; older phones get a nearly solid cover instead.
    val cover = MaterialTheme.colorScheme.surfaceContainerHighest.copy(alpha = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) .55f else .97f)
    Box(Modifier.clip(RoundedCornerShape(16.dp))) {
        Box(Modifier.blur(40.dp)) { content() }
        Column(Modifier.matchParentSize().background(cover).clickable(onClickLabel = stringResource(R.string.nf_tap_to_view)) { shown = true }.padding(10.dp),
            verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Rounded.VisibilityOff, null, tint = MaterialTheme.colorScheme.onSurface)
            Text(stringResource(R.string.nf_tap_to_view), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface, modifier = Modifier.padding(top = 4.dp))
            Text(stringResource(R.string.nf_hidden_hint), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            if (NudityUi.canReport(vm, m, chatKind)) TextButton({ NudityUi.ask(m) }) { Text(stringResource(R.string.nf_report), color = MaterialTheme.colorScheme.error) }
        }
    }
}

/** Above the composer: my ban notice (with why, and how to ask for a review), and the Report nudity confirmation. */
@Composable
fun NudityChatHost(vm: BucksViewModel, chatKind: String) {
    LaunchedEffect(NudityFlags.on) { NudityFlags.refresh() }
    var why by remember { mutableStateOf(false) }
    val until = NudityFlags.banUntil
    if (until != null && NudityFlags.blocked(chatKind)) {
        val date = NudityRules.dateText(until)
        Surface(color = MaterialTheme.colorScheme.errorContainer, modifier = Modifier.fillMaxWidth()) {
            Row(Modifier.padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Block, null, tint = MaterialTheme.colorScheme.onErrorContainer, modifier = Modifier.size(18.dp))
                Text(stringResource(R.string.nf_banned, date), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onErrorContainer, modifier = Modifier.weight(1f).padding(horizontal = 10.dp))
                TextButton({ why = true }) { Text(stringResource(R.string.nf_why)) }
            }
        }
        if (why) AlertDialog(onDismissRequest = { why = false },
            title = { Text(stringResource(R.string.nf_why_title)) }, text = { Text(stringResource(R.string.nf_why_body, date)) },
            confirmButton = { TextButton({ why = false; vm.open(Routes.HELP) }) { Text(stringResource(R.string.nf_help)) } },
            dismissButton = { TextButton({ why = false }) { Text(stringResource(R.string.nf_ok)) } })
    }
    NudityUi.asking?.let { m -> ReportNudityDialog(vm, m) { NudityUi.asking = null } }
}

@Composable
private fun ReportNudityDialog(vm: BucksViewModel, m: MessageRow, onDone: () -> Unit) {
    val scope = rememberCoroutineScope(); var sending by remember { mutableStateOf(false) }
    val name = vm.social.nameOf(m.senderId).ifBlank { stringResource(R.string.nf_this_person) }
    val thanks = stringResource(R.string.nf_thanks); val failed = stringResource(R.string.nf_failed)
    fun send(block: Boolean) { sending = true
        scope.launch {
            // Report first, then block: the block must not come before the report it follows from.
            runCatching { NudityFlags.report(m.id, m.attachment.str("path")) }
                .onSuccess { vm.toast(thanks); if (block) vm.social.block(m.senderId); onDone() }
                .onFailure { vm.toast(com.bucks.app.data.friendlyError(it, failed)); sending = false }
        } }
    AlertDialog(onDismissRequest = { if (!sending) onDone() },
        title = { Text(stringResource(R.string.nf_report_title)) },
        text = { Text(stringResource(R.string.nf_report_body, name)) },
        confirmButton = { Column(horizontalAlignment = Alignment.End) {
            TextButton({ send(false) }, enabled = !sending) { Text(stringResource(R.string.nf_send), color = MaterialTheme.colorScheme.error) }
            TextButton({ send(true) }, enabled = !sending) { Text(stringResource(R.string.nf_report_and_block, name), color = MaterialTheme.colorScheme.error) }
        } },
        dismissButton = { TextButton({ onDone() }, enabled = !sending) { Text(stringResource(R.string.nf_cancel)) } })
}
