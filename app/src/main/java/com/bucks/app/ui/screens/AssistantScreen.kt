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
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.animation.core.animateFloat
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.horizontalScroll
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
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
    val typing = s.thinking && s.streaming == null
    // Follow the conversation as it grows, including while a reply streams in (QA BUG-047).
    LaunchedEffect(lines.size, s.streaming?.length, typing) { val n = lines.size + (if (s.streaming != null || typing) 1 else 0); if (n > 0) listState.animateScrollToItem(n - 1) }
    val clipboard = androidx.compose.ui.platform.LocalClipboardManager.current; val copied = stringResource(R.string.ai_copied)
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
        LazyColumn(Modifier.weight(1f), state = listState, contentPadding = PaddingValues(vertical = 8.dp)) {
            if (lines.size <= 1) item { Column(Modifier.padding(Gutter), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Muted(stringResource(R.string.ai_panel_intro))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    STARTERS.forEach { q -> Chip(q, selected = false) { send(q) } } }
            } }
            items(lines) { m -> Column(Modifier.animateItem()) {
                if (!m.mine && m.tier.isNotBlank()) TierBadge(m.tier)
                AgentBubble(m, onAction = { send(it) }, onCard = { c -> when (val a = c.action) {
                    is AgentAction.OpenProvider -> onProvider(a.id, a.tab ?: ""); is AgentAction.Request -> onRequest(a.providerId); is AgentAction.Open -> vm.open(a.route) } })
                // Every reply can be copied or read aloud (QA BUG-047).
                if (!m.mine && m.text.isNotBlank()) Row(Modifier.padding(start = Gutter), verticalAlignment = Alignment.CenterVertically) {
                    ReplyAction(Icons.Rounded.ContentCopy, stringResource(R.string.ai_copy)) { clipboard.setText(androidx.compose.ui.text.AnnotatedString(m.text)); vm.toast(copied) }
                    ReplyAction(Icons.AutoMirrored.Rounded.VolumeUp, stringResource(R.string.ai_read_aloud)) { speaker.say(m.text, s.voiceLang) }
                }
            } }
            s.streaming?.let { t -> item { Column { if (s.streamingTier.isNotBlank()) TierBadge(s.streamingTier); AgentBubble(AgentMessage(false, t), onAction = {}, onCard = {}) } } }
            if (typing) item { TypingBubble() }
        }
        // Reading a reply aloud: say so, with Stop (QA BUG-046).
        if (speaker.speaking) Row(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 4.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainer).padding(start = 14.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.AutoMirrored.Rounded.VolumeUp, null, Modifier.size(18.dp)); Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.ai_speaking), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
            TextButton(onClick = { speaker.stop() }) { Text(stringResource(R.string.ai_stop)) }
        }
        // Listening: a large voice panel in place of the composer, with what is heard so far (QA BUG-046).
        if (voice.listening) { VoicePanel(voice, s.voiceLang); return@Column }
        // Quick asks above the composer once a conversation has started (QA BUG-047).
        if (lines.size > 1 && !s.thinking) Row(Modifier.fillMaxWidth().horizontalScroll(androidx.compose.foundation.rememberScrollState()).padding(horizontal = Gutter, vertical = 2.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            STARTERS.forEach { q -> Chip(q, selected = false) { send(q) } } }
        // Composer: text, the mic (the phone's own speech recogniser, in the voice language; no audio leaves the phone), send.
        Row(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 10.dp).clip(RoundedCornerShape(28.dp)).background(MaterialTheme.colorScheme.surfaceContainer).padding(start = 16.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            BasicTextField(input, { input = it }, Modifier.weight(1f).padding(vertical = 14.dp), singleLine = false, maxLines = 4,
                textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface), cursorBrush = SolidColor(MaterialTheme.colorScheme.onSurface),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send), keyboardActions = KeyboardActions(onSend = { send(input) }),
                decorationBox = { inner -> Box { if (input.isEmpty()) Text(if (voice.listening) voice.partial.ifBlank { stringResource(R.string.g5_listening) } else stringResource(R.string.ai_panel_hint),
                    style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant); inner() } })
            IconButton(onClick = listen) { if (voice.listening) com.bucks.app.ui.components.ListeningIcon(stringResource(R.string.ai_stop_listening))
                else Icon(Icons.Rounded.Mic, stringResource(R.string.ai_speak), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
            IconButton(onClick = { send(input) }, enabled = input.isNotBlank()) { Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.ai_send)) }
        }
    }
}

@Composable private fun ReplyAction(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, onClick: () -> Unit) =
    IconButton(onClick = onClick) { Icon(icon, label, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant) }

/** Three dots that rise in turn while the assistant works on a reply (QA BUG-047). */
@Composable private fun TypingBubble() {
    val t = androidx.compose.animation.core.rememberInfiniteTransition(label = "typing")
    val p by t.animateFloat(0f, 3f, androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween(1100, easing = androidx.compose.animation.core.LinearEasing)), label = "dots")
    val desc = stringResource(R.string.ai_thinking)
    Row(Modifier.padding(horizontal = Gutter, vertical = 6.dp).clip(MaterialTheme.shapes.large).background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 16.dp, vertical = 14.dp)
        .androidx_semantics(desc), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        repeat(3) { i -> val d = (p - i).let { if (it < 0) it + 3 else it }; val lift = if (d < 1f) kotlin.math.sin(d * Math.PI).toFloat() else 0f
            Box(Modifier.offset(y = (-5 * lift).dp).size(8.dp).clip(CircleShape).background(MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.45f + 0.55f * lift))) }
    }
}
private fun Modifier.androidx_semantics(desc: String) = this.then(Modifier.semantics(mergeDescendants = true) { contentDescription = desc })

/** While listening: an orb that grows with the voice, the words heard so far in large type, the language, Done and Cancel (QA BUG-046). */
@Composable private fun VoicePanel(voice: com.bucks.app.ui.VoiceState, lang: String) {
    val level by androidx.compose.animation.core.animateFloatAsState(voice.level, androidx.compose.animation.core.tween(120), label = "level")
    val t = androidx.compose.animation.core.rememberInfiniteTransition(label = "orb")
    val breathe by t.animateFloat(0f, 1f, androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween(1400), androidx.compose.animation.core.RepeatMode.Reverse), label = "breathe")
    val ink = MaterialTheme.colorScheme.onSurface
    Column(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 10.dp).clip(RoundedCornerShape(28.dp)).background(MaterialTheme.colorScheme.surfaceContainer).padding(20.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(120.dp), contentAlignment = Alignment.Center) {
            Box(Modifier.size(120.dp).graphicsLayer { val k = 0.7f + 0.3f * maxOf(level, breathe * 0.4f); scaleX = k; scaleY = k }.clip(CircleShape).background(ink.copy(alpha = 0.08f)))
            Box(Modifier.size(88.dp).graphicsLayer { val k = 0.8f + 0.2f * level; scaleX = k; scaleY = k }.clip(CircleShape).background(ink.copy(alpha = 0.14f)))
            Box(Modifier.size(64.dp).clip(CircleShape).background(ink), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Mic, null, Modifier.size(30.dp), tint = MaterialTheme.colorScheme.surface) }
        }
        Text(voice.partial.ifBlank { stringResource(R.string.g5_listening) }, style = MaterialTheme.typography.headlineSmall, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            color = if (voice.partial.isBlank()) MaterialTheme.colorScheme.onSurfaceVariant else ink, modifier = Modifier.padding(top = 14.dp).semantics { liveRegion = androidx.compose.ui.semantics.LiveRegionMode.Polite })
        Muted(stringResource(R.string.ai_voice_hint, java.util.Locale.forLanguageTag(lang).getDisplayName(java.util.Locale.forLanguageTag(lang)).replaceFirstChar { it.titlecase() }), Modifier.padding(top = 6.dp))
        Row(Modifier.padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedButton(onClick = voice.cancel, Modifier.heightIn(min = 48.dp)) { Text(stringResource(R.string.g1_action_cancel)) }
            Button(onClick = voice.stop, Modifier.heightIn(min = 48.dp)) { Text(stringResource(R.string.ai_voice_done)) }
        }
    }
}

@Composable private fun TierBadge(tier: String) {
    val (label, icon) = when (tier) {
        "claude", "anthropic" -> stringResource(R.string.ai_tier_claude) to Icons.Rounded.Cloud
        "gemini" -> stringResource(R.string.ai_tier_gemini) to Icons.Rounded.Cloud
        else -> stringResource(R.string.ai_tier_phone) to Icons.Rounded.PhoneAndroid
    }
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
