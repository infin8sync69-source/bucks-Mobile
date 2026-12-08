package com.bucks.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Prefs
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*

/**
 * After sign-up, once (spec v1.1 §6b, board "Phase 1a · Feed empty and sync suggestions"): people and pages to sync with, from
 * suggest_people and suggest_listings, so the Feed isn't empty on day one. Skippable; Skip and Done both go Home and it never shows again.
 * Under-18s see pages only.
 */
@Composable
fun SyncSuggestScreen(vm: BucksViewModel, onDone: () -> Unit) {
    LaunchedEffect(Unit) { Prefs.syncSuggestSeen = true }
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = Gutter).padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Spacer(Modifier.weight(1f))
            TextButton(onClick = onDone) { Text(stringResource(R.string.gl_skip)) }
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
            Column(Modifier.padding(horizontal = Gutter)) {
                Text(stringResource(R.string.gl_sync_suggest_title), style = MaterialTheme.typography.displaySmall.copy(fontWeight = FontWeight.ExtraBold), modifier = Modifier.semantics { heading() })
                Muted(stringResource(R.string.gl_sync_suggest_body), Modifier.padding(top = 6.dp))
            }
            FeedColdStart(vm, onFindPeople = {}, onExplore = null, intro = false)
        }
        PinnedActionBar { PrimaryButton(stringResource(R.string.gl_done), onClick = onDone) }
    }
}
