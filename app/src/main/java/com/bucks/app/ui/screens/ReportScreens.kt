package com.bucks.app.ui.screens

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.ReportTarget
import com.bucks.app.ui.Reports
import com.bucks.app.ui.components.*
import com.bucks.app.ui.theme.status
import kotlinx.coroutines.launch

/**
 * The report sheet, shown by the app shell for [Reports.asking]: a reason, an optional note (needed for "Something else") and,
 * when the author is someone else, a box to block them as well.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReportSheet(vm: BucksViewModel, t: ReportTarget) {
    val rp = vm.reports
    var reason by remember(t) { mutableStateOf<String?>(null) }
    var note by remember(t) { mutableStateOf("") }
    var alsoBlock by remember(t) { mutableStateOf(false) }
    val canBlock = t.authorId != null && t.authorId != vm.social.me?.id && t.type !in setOf("LISTING", "JOB")
    ModalBottomSheet(onDismissRequest = { rp.close() }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp)) {
            Text("Report ${t.what}", style = MaterialTheme.typography.titleLarge)
            Muted("Bucks reads every report. The person isn't told who reported them.", Modifier.padding(top = 4.dp, bottom = 8.dp))
            REPORT_REASONS.forEach { (key, label) ->
                Row(Modifier.fillMaxWidth().selectable(reason == key, role = Role.RadioButton) { reason = key }.padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(reason == key, null); Text(label, Modifier.padding(start = 8.dp))
                }
            }
            if (reason == "CHILD_SAFETY") Muted("If a child is in danger right now, call 112 or Childline 1098 first.", Modifier.padding(top = 6.dp))
            OutlinedTextField(note, { note = it.take(500) }, Modifier.fillMaxWidth().padding(top = 10.dp),
                label = { Text(if (reason == "OTHER") "What's wrong?" else "Anything else we should know? (optional)") }, minLines = 2)
            if (canBlock) Row(Modifier.fillMaxWidth().clickable { alsoBlock = !alsoBlock }.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Checkbox(alsoBlock, { alsoBlock = it }); Text("Also block ${t.authorName ?: "them"}", Modifier.padding(start = 4.dp))
            }
            PrimaryButton(if (rp.sending) "Sending…" else "Send report", Modifier.fillMaxWidth().padding(top = 14.dp),
                enabled = !rp.sending && reason != null && (reason != "OTHER" || note.isNotBlank())) { rp.send(t, reason!!, note, alsoBlock) }
        }
    }
}

/** What I reported and what Bucks decided. Reached from Settings and from report notifications (route my/reports). */
@Composable
fun MyReportsScreen(vm: BucksViewModel, onBack: () -> Unit) {
    val rp = vm.reports
    LaunchedEffect(Unit) { rp.loadMine() }
    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar("My reports", onBack = onBack)
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 24.dp)) {
            when {
                !rp.mineLoaded -> Box(Modifier.fillMaxWidth().padding(40.dp)) { BucksLoader() }
                rp.mine.isEmpty() -> Muted("You haven't reported anything. To report a post, comment, Moment, message, person or listing, open its menu and tap Report.")
                else -> rp.mine.forEach { r ->
                    BucksCard(Modifier.padding(bottom = 10.dp), padding = 14) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(Reports.typeLabel(r.targetType), style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                            Text(when (r.status) { "OPEN" -> "Waiting"; "ACTIONED" -> "Acted on"; else -> "Reviewed" }, style = MaterialTheme.typography.labelMedium,
                                color = when (r.status) { "ACTIONED" -> MaterialTheme.status.good; "OPEN" -> MaterialTheme.colorScheme.onSurfaceVariant; else -> MaterialTheme.colorScheme.onSurface })
                        }
                        if (r.summary.isNotBlank()) Text("“${r.summary}”", style = MaterialTheme.typography.bodySmall, maxLines = 2, modifier = Modifier.padding(top = 4.dp))
                        Muted("${reportReasonLabel(r.reason)} · ${ago(r.createdAt)}", Modifier.padding(top = 4.dp))
                        if (r.outcome.isNotBlank()) Text(r.outcome, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 6.dp))
                    }
                }
            }
            Muted("Think we got it wrong? Contact Bucks support from Settings.", Modifier.padding(top = 8.dp))
        }
    }
}

/**
 * Bucks staff only: one card per reported thing, most serious first. Dismiss leaves it up, Take down removes it (suspends a listing),
 * Ban also bans whoever posted it. Every reporter and the author are told the outcome.
 */
@Composable
fun StaffReportsScreen(vm: BucksViewModel, onBack: () -> Unit) {
    val rp = vm.reports; val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) { rp.loadQueue() }
    var deciding by remember { mutableStateOf<Pair<ReportCase, String>?>(null) }
    fun open(file: String) = scope.launch {
        val bucket = file.substringBefore('/'); val path = file.substringAfter('/')
        runCatching { Backend.signedUrl(bucket, path) }.onSuccess { url -> runCatching { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }.onFailure { vm.toast("No app on this phone can open that file.") } }
            .onFailure { vm.toast("Couldn't open the file. It may already be gone.") }
    }
    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar("Review reports", onBack = onBack)
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 24.dp)) {
            when {
                !rp.queueLoaded -> Box(Modifier.fillMaxWidth().padding(40.dp)) { BucksLoader() }
                rp.queue.isEmpty() -> Muted("No open reports.")
                else -> rp.queue.forEach { c ->
                    BucksCard(Modifier.padding(bottom = 10.dp), padding = 14) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("${Reports.typeLabel(c.targetType)} by ${c.authorName}", style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                            if (c.priority >= 3) Text("URGENT", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.error)
                        }
                        Muted(listOfNotNull("${c.reports} report${if (c.reports == 1) "" else "s"}", c.reasons.joinToString { reportReasonLabel(it) },
                            if (c.held) "hidden while you decide" else null, "since ${ago(c.firstAt)}").joinToString(" · "), Modifier.padding(top = 2.dp))
                        if (c.text.isNotBlank()) Text(c.text, style = MaterialTheme.typography.bodyMedium, maxLines = 8, modifier = Modifier.padding(top = 8.dp))
                        c.notes.take(3).forEach { Muted("“$it”", Modifier.padding(top = 4.dp)) }
                        c.media.forEachIndexed { i, f -> TextButton({ open(f) }) { Text(if (c.media.size == 1) "Open the file" else "Open file ${i + 1}") } }
                        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            SmallButton("Dismiss", tonal = true) { deciding = c to "DISMISS" }
                            if (c.targetType != "PROFILE") SmallButton(if (c.targetType == "LISTING") "Suspend" else "Take down") { deciding = c to "REMOVE" }
                            if (c.targetType != "LISTING" && c.authorId != null) SmallButton("Ban", tonal = true) { deciding = c to "BAN" }
                        }
                    }
                }
            }
        }
    }
    deciding?.let { (c, action) ->
        var note by remember(c.targetId, action) { mutableStateOf("") }
        val title = when (action) { "DISMISS" -> "Leave it up?"; "BAN" -> "Ban ${c.authorName}?"; else -> if (c.targetType == "LISTING") "Suspend this listing?" else "Take this ${Reports.typeLabel(c.targetType).lowercase()} down?" }
        AlertDialog(onDismissRequest = { deciding = null }, title = { Text(title) },
            text = { Column {
                if (action == "BAN") Muted("They can't use Bucks any more, their listings are suspended and everything they posted is hidden.", Modifier.padding(bottom = 8.dp))
                if (action != "DISMISS") OutlinedTextField(note, { note = it.take(500) }, label = { Text("Note for them (optional)") }, modifier = Modifier.fillMaxWidth())
            } },
            confirmButton = { TextButton({ rp.resolve(c, action, note); deciding = null }) { Text(when (action) { "DISMISS" -> "Dismiss"; "BAN" -> "Ban"; else -> "Confirm" }, color = if (action == "DISMISS") MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error) } },
            dismissButton = { TextButton({ deciding = null }) { Text("Cancel") } })
    }
}

/** Shown instead of the app when Bucks banned this account (profiles.status BANNED): the server answers nothing else for it. */
@Composable
fun BannedScreen(onSignOut: () -> Unit) {
    Column(Modifier.fillMaxSize().padding(32.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(Icons.Rounded.Block, null, Modifier.size(48.dp), tint = MaterialTheme.colorScheme.error)
        Text("This account is banned", style = MaterialTheme.typography.headlineSmall, modifier = Modifier.padding(top = 16.dp), textAlign = TextAlign.Center)
        Muted("Bucks banned this account for breaking the rules. If you think this is a mistake, write to Bucks support and tell us your Bucks ID.",
            Modifier.padding(top = 8.dp), align = TextAlign.Center)
        SmallButton("Sign out", Modifier.padding(top = 24.dp), tonal = true, onClick = onSignOut)
    }
}
