package com.bucks.app.ui.screens.discover

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.PageSyncRequest
import com.bucks.app.data.Phase1b
import com.bucks.app.data.Str
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import kotlinx.coroutines.launch

/**
 * Phase 1b B4 (switch app_page_sync), owner or admin of a page: who asked to sync, Accept / Decline, and whether the page accepts
 * syncs automatically (today's behaviour, AUTO) or approves each by hand (MANUAL). Opened from the page and from the
 * PAGE_SYNC_REQUEST notice (route page_sync/<listing>). Anyone else gets an empty list from the server.
 */
@Composable
fun PageSyncScreen(vm: BucksViewModel, listingId: String, onBack: () -> Unit) {
    val scope = rememberCoroutineScope()
    var rows by remember { mutableStateOf<List<PageSyncRequest>?>(null) }; var failed by remember { mutableStateOf(false) }
    var manual by remember { mutableStateOf<Boolean?>(null) }; var busy by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(listingId) {
        rows = runCatching { Phase1b.pageSyncRequests(listingId) }.onFailure { failed = true }.getOrNull()
        manual = runCatching { Phase1b.pageSyncApproval(listingId) }.getOrNull()?.let { it == "MANUAL" }
    }
    fun msg(e: Throwable) = Regex("\"message\"\\s*:\\s*\"([^\"]+)\"").find(e.message ?: "")?.groupValues?.get(1) ?: Str.get(R.string.g5_something_wrong)
    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar(stringResource(R.string.gl_page_sync_title), onBack = onBack)
        Column(Modifier.verticalScroll(rememberScrollState()).padding(Gutter), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Muted(stringResource(R.string.gl_page_sync_mode))
            SegmentedControl(listOf(stringResource(R.string.gl_page_sync_auto), stringResource(R.string.gl_page_sync_manual)), if (manual == true) 1 else 0, { i ->
                if (busy == null) { busy = "mode"; scope.launch {
                    runCatching { Phase1b.setPageSyncApproval(listingId, if (i == 1) "MANUAL" else "AUTO") }
                        .onSuccess { manual = it == "MANUAL"; if (!manual!!) rows = emptyList() }.onFailure { vm.toast(msg(it)) }
                    busy = null } } })
            Muted(stringResource(if (manual == true) R.string.gl_page_sync_manual_d else R.string.gl_page_sync_auto_d))
            SectionTitle(stringResource(R.string.gl_page_sync_waiting))
            val list = rows
            when {
                failed -> Muted(stringResource(R.string.gl_page_sync_failed))
                list == null -> com.bucks.app.ui.screens.manage.CenteredLoading()
                list.isEmpty() -> Muted(stringResource(R.string.gl_page_sync_none))
                else -> list.forEach { r ->
                    Row(Modifier.fillMaxWidth().heightIn(min = 60.dp), verticalAlignment = Alignment.CenterVertically) {
                        Avatar(initials(r.name.ifBlank { "?" }), size = 44, photoUrl = r.photoUrl)
                        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) { Text(r.name, style = MaterialTheme.typography.titleMedium); Muted(listOfNotNull(r.area.ifBlank { null }, r.shortCode.ifBlank { null }).joinToString(" · ")) }
                        listOf(true, false).forEach { accept ->
                            SmallButton(stringResource(if (accept) R.string.gl_accept else R.string.gl_decline), Modifier.padding(start = 6.dp), tonal = !accept, enabled = busy == null) {
                                busy = r.profileId; scope.launch {
                                    runCatching { Phase1b.respondPageSync(listingId, r.profileId, accept) }.onSuccess { rows = rows?.filterNot { it.profileId == r.profileId } }.onFailure { vm.toast(msg(it)) }
                                    busy = null } } }
                    }
                }
            }
        }
    }
}
