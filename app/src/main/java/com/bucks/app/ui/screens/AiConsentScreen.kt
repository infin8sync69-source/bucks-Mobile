package com.bucks.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*

/**
 * Cloud AI notice and consent (DPDP): what is sent, to whom, for what, how long it is kept, adults only, how to withdraw. Shown the first
 * time the assistant wants the cloud, and from Settings › Voice and assistant. Withdrawal is one tap here. iOS: CloudAiConsentView.
 * The server enforces all of it again (supabase/migrations/ai_cloud.sql: ai_consent_give refuses minors and old notice versions).
 */
@Composable
fun AiConsentScreen(vm: BucksViewModel, onBack: () -> Unit) {
    val s by vm.state.collectAsState()
    LaunchedEffect(Unit) { vm.refreshCloud() }
    val q = s.cloud
    var busy by remember { mutableStateOf(false) }
    ContentColumn(Modifier.fillMaxHeight()) { BucksTopBar(stringResource(R.string.ai_cloud_title), onBack = onBack)
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(Gutter), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.ai_consent_lead), style = MaterialTheme.typography.bodyLarge)
            if (q != null && q.consented) BucksCard(tint = true) {
                Text(if (q.remaining > 0) stringResource(R.string.ai_chip_left, q.remaining, q.limit) else stringResource(R.string.ai_chip_none, q.limit), style = MaterialTheme.typography.titleSmall)
                Muted(if (q.pro) stringResource(R.string.ai_quota_pro, q.limit) else stringResource(R.string.ai_quota_free, q.limit, 50))
            }
            for ((title, body) in listOf(R.string.ai_consent_what_t to R.string.ai_consent_what, R.string.ai_consent_never_t to R.string.ai_consent_never,
                                         R.string.ai_consent_who_t to R.string.ai_consent_who, R.string.ai_consent_keep_t to R.string.ai_consent_keep,
                                         R.string.ai_consent_free_t to R.string.ai_consent_free, R.string.ai_consent_rights_t to R.string.ai_consent_rights))
                BucksCard { Text(stringResource(title), style = MaterialTheme.typography.titleSmall); Muted(stringResource(body), Modifier.padding(top = 4.dp)) }
            Muted(stringResource(R.string.ai_consent_adults))
        }
        Column(Modifier.padding(Gutter), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when {
                q == null -> Muted(stringResource(R.string.ai_consent_offline))
                !q.adult -> Muted(stringResource(R.string.ai_consent_minor))
                q.consented -> SecondaryButton(stringResource(R.string.ai_turn_off), Modifier.fillMaxWidth(), enabled = !busy) { busy = true; vm.withdrawCloudConsent(); busy = false }
                else -> { DarkButton(stringResource(R.string.ai_agree), Modifier.fillMaxWidth(), enabled = !busy) { busy = true; vm.giveCloudConsent { ok -> busy = false; if (ok) onBack() } }
                          SecondaryButton(stringResource(R.string.ai_not_now), Modifier.fillMaxWidth()) { onBack() } }
            }
        }
    }
}
