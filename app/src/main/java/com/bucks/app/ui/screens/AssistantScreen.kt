package com.bucks.app.ui.screens

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.AgentAction
import com.bucks.app.data.AgentMessage
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.Speaker
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.rememberVoiceInput

/**
 * The assistant's chat panel (Home's AI slot and its mic): the session's conversation, replies streaming in from the cloud, a badge
 * on each reply saying who answered (this phone, Gemini or Claude), result cards that open listings, the "N of 5 left today" counter,
 * and offline / quota-out notes. Every line goes through [BucksViewModel.submitQuery] (rules → on-device model → cloud), so a proposed
 * ride or order still opens the app's confirmation sheet (ConfirmationSheet, with biometrics). Spoken questions are answered aloud.
 * Neutral colours from the theme only (no brand colour). iOS: AskAiSheet.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun AssistantScreen(vm: BucksViewModel, startListening: Boolean, onBack: () -> Unit, onProvider: (String, String) -> Unit, onRequest: (String) -> Unit) {
    val s by vm.state.collectAsState(); val ctx = LocalContext.current
    var input by remember { mutableStateOf("") }
    val online = rememberOnline()
    val listState = rememberLazyListState()
    val speaker = remember { Speaker(ctx) }
    DisposableEffect(Unit) { onDispose { speaker.shutdown() } }
    LaunchedEffect(s.speak) { s.speak?.let { speaker.say(it, s.voiceLang); vm.spoken() } }
    LaunchedEffect(Unit) { vm.refreshCloud() }
    val (voice, listen) = rememberVoiceInput(s.voiceLang, onResult = { heard -> input = ""; vm.submitQuery(heard, spoken = true, panel = true) }, onError = { vm.toast(it) })
    LaunchedEffect(startListening) { if (startListening) listen() }
    val lines = s.agent.filter { it.text.isNotBlank() || it.cards.isNotEmpty() }
    LaunchedEffect(lines.size, s.streaming) { val n = lines.size + (if (s.streaming != null) 1 else 0); if (n > 0) listState.animateScrollToItem(n - 1) }
    fun send(q: String) { if (q.isNotBlank()) { vm.submitQuery(q, panel = true); input = "" } }

    Column(Modifier.fillMaxSize().imePadding()) {
        BucksTopBar(stringResource(R.string.ai_panel_title), onBack = onBack) {
            if (lines.size > 1) TextButton(onClick = { vm.clearAgent() }) { Text(stringResource(R.string.ai_clear)) }
        }
        // Who can answer right now, and how many Claude questions are left today.
        Row(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (vm.modelReady) Chip(stringResource(R.string.g5_ondevice_ai_on), selected = true) {}
            s.cloud?.takeIf { it.enabled && it.adult }?.let { c ->
                Chip(if (!c.consented) stringResource(R.string.ai_chip_off) else if (c.remaining > 0) stringResource(R.string.ai_chip_left, c.remaining, c.limit) else stringResource(R.string.ai_chip_none, c.limit),
                    selected = c.consented && c.remaining > 0) { vm.open(Routes.AI_CONSENT) }
            }
        }
        if (!online) Note(stringResource(R.string.ai_panel_offline))
        else s.cloud?.takeIf { it.usable && it.remaining <= 0 && !it.gemini }?.let { Note(stringResource(R.string.ai_panel_quota_out)) }
        if (s.thinking && s.streaming == null) LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal = Gutter))
        LazyColumn(Modifier.weight(1f), state = listState, contentPadding = PaddingValues(vertical = 8.dp)) {
            if (lines.size <= 1) item { Column(Modifier.padding(Gutter), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Muted(stringResource(R.string.ai_panel_intro))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    STARTERS.forEach { q -> Chip(q, selected = false) { send(q) } } }
            } }
            items(lines) { m -> Column {
                if (!m.mine && m.tier.isNotBlank()) TierBadge(m.tier)
                AgentBubble(m, onAction = { send(it) }, onCard = { c -> when (val a = c.action) {
                    is AgentAction.OpenProvider -> onProvider(a.id, a.tab ?: ""); is AgentAction.Request -> onRequest(a.providerId); is AgentAction.Open -> vm.open(a.route) } })
            } }
            s.streaming?.let { t -> item { Column { TierBadge("claude"); AgentBubble(AgentMessage(false, t), onAction = {}, onCard = {}) } } }
        }
        // Composer: text, the mic (the phone's own speech recogniser, in the voice language; no audio leaves the phone), send.
        Row(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 10.dp).clip(RoundedCornerShape(28.dp)).background(MaterialTheme.colorScheme.surfaceContainer).padding(start = 16.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            BasicTextField(input, { input = it }, Modifier.weight(1f).padding(vertical = 14.dp), singleLine = false, maxLines = 4,
                textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface), cursorBrush = SolidColor(MaterialTheme.colorScheme.onSurface),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send), keyboardActions = KeyboardActions(onSend = { send(input) }),
                decorationBox = { inner -> Box { if (input.isEmpty()) Text(if (voice.listening) voice.partial.ifBlank { stringResource(R.string.g5_listening) } else stringResource(R.string.ai_panel_hint),
                    style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant); inner() } })
            IconButton(onClick = listen) { Icon(if (voice.listening) Icons.Rounded.GraphicEq else Icons.Rounded.Mic, stringResource(if (voice.listening) R.string.ai_stop_listening else R.string.ai_speak),
                tint = if (voice.listening) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant) }
            IconButton(onClick = { send(input) }, enabled = input.isNotBlank()) { Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.ai_send)) }
        }
    }
}

@Composable private fun TierBadge(tier: String) {
    val (label, icon) = when (tier) { "claude" -> stringResource(R.string.ai_tier_claude) to Icons.Rounded.Cloud; "gemini" -> stringResource(R.string.ai_tier_gemini) to Icons.Rounded.Cloud
        else -> stringResource(R.string.ai_tier_phone) to Icons.Rounded.PhoneAndroid }
    Row(Modifier.padding(start = Gutter + 4.dp, top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(12.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant); Spacer(Modifier.width(4.dp))
        Text(label, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable private fun Note(text: String) =
    Text(text, Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 4.dp).clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceVariant).padding(12.dp),
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

private val STARTERS = listOf("Auto to MG Road", "Veg biryani under ₹200 nearby?", "ನನಗೆ ಪ್ಲಂಬರ್ ಬೇಕು", "Show my orders")

/** Whether the phone has a validated internet connection right now (updates as it changes). */
@Composable private fun rememberOnline(): Boolean {
    val ctx = LocalContext.current
    val cm = remember { ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager }
    fun now() = cm.getNetworkCapabilities(cm.activeNetwork)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
    var online by remember { mutableStateOf(now()) }
    DisposableEffect(cm) {
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(n: Network) { online = now() }
            override fun onLost(n: Network) { online = now() }
            override fun onCapabilitiesChanged(n: Network, c: NetworkCapabilities) { online = now() }
        }
        runCatching { cm.registerDefaultNetworkCallback(cb) }
        onDispose { runCatching { cm.unregisterNetworkCallback(cb) } }
    }
    return online
}
