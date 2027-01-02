package com.bucks.app.ui.social

import android.content.Context
import androidx.appcompat.app.AppCompatDelegate
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.os.LocaleListCompat
import com.bucks.app.R
import com.bucks.app.data.Features
import com.bucks.app.data.Str
import com.bucks.app.data.Translate
import com.bucks.app.data.Translator
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/*
 * Social wave 2, Translate: "Translate" on posts, comments and chat messages, with "Show original" one tap away. Everything runs on
 * this phone (data/Translate.kt), only when tapped, and only for switched-on languages. Same screens and copy as iOS
 * (ios/Sources/BucksUI/Screens/Social/Translate.swift).
 */

/** What one post, comment or message shows. */
internal sealed interface TrState {
    data class Working(val msg: Int) : TrState
    data class Shown(val text: String, val from: String) : TrState
    data class Failed(val msg: Int) : TrState
}

/** Shared by every translatable text on screen. Cleared, and ML Kit closed, when the last of them goes away. */
object TranslateUi {
    internal data class Ask(val key: String, val text: String, val src: String, val tgt: String, val missing: List<String>)
    internal val states = mutableStateMapOf<String, TrState>()
    /** key -> detected source language, only for texts Translate can be offered on. */
    private val sources = mutableStateMapOf<String, String>()
    internal var asking by mutableStateOf<Ask?>(null)
    private var users = 0
    private var scope: CoroutineScope? = null
    private fun scope() = scope ?: CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate).also { scope = it }

    /** One key per text, so an edited post or message is detected and translated again. */
    fun key(id: String, text: String) = "$id:${text.hashCode()}"

    internal fun attach() { users++ }
    internal fun detach() {
        if (--users > 0) return
        users = 0; scope?.cancel(); scope = null; states.clear(); sources.clear(); asking = null; Translator.close()
    }

    /** The language chosen in the app, else the phone's; null when that one is switched off. */
    fun target(): String? = Translate.target(AppCompatDelegate.getApplicationLocales().get(0)?.toLanguageTag(),
        LocaleListCompat.getAdjustedDefault().get(0)?.toLanguageTag(), Features.on)

    /** The text to show: the translation while it is on, else [text]. */
    fun shown(id: String, text: String): String = (states[key(id, text)] as? TrState.Shown)?.text ?: text
    fun canOffer(id: String, text: String) = key(id, text) in sources
    fun isShown(id: String, text: String) = states[key(id, text)] is TrState.Shown
    fun showOriginal(id: String, text: String) { states.remove(key(id, text)) }

    internal suspend fun detect(key: String, text: String, eligible: Boolean) {
        val on = Features.on; val tgt = if (eligible) target() else null
        val src = if (tgt != null) Translator.detect(text) else null
        if (Translate.canOffer(text, src, tgt, on)) sources[key] = src!! else sources.remove(key)
    }

    /** Tapped Translate: asks to download the models first when they aren't on the phone, else translates. */
    fun translate(id: String, text: String) {
        val key = key(id, text); val src = sources[key] ?: return; val tgt = target() ?: return
        Translator.cached(src, tgt, text)?.let { states[key] = TrState.Shown(it, src); return }
        states[key] = TrState.Working(R.string.tr_translating)
        scope().launch {
            val missing = Translator.missing(src, tgt)
            if (missing.isEmpty()) run(key, text, src, tgt) else { states.remove(key); asking = Ask(key, text, src, tgt, missing) }
        }
    }

    internal fun download(ctx: Context, a: Ask, mobileData: Boolean) {
        asking = null
        if (!mobileData && Translator.metered(ctx)) { states[a.key] = TrState.Failed(R.string.tr_need_wifi); return }
        states[a.key] = TrState.Working(R.string.tr_downloading)
        scope().launch {
            if (runCatching { Translator.download(a.src, a.tgt, mobileData) }.isFailure) states[a.key] = TrState.Failed(R.string.tr_download_failed)
            else { states[a.key] = TrState.Working(R.string.tr_translating); run(a.key, a.text, a.src, a.tgt) }
        }
    }

    private suspend fun run(key: String, text: String, src: String, tgt: String) {
        states[key] = runCatching { Translator.translate(src, tgt, text) }.fold({ TrState.Shown(it, src) }, { TrState.Failed(R.string.tr_failed) })
    }
}

/** For a chat message's long-press sheet: "Translate" or "Show original" and what it does, or null when neither applies. */
fun translateAction(id: String, text: String): Pair<Int, () -> Unit>? = when {
    TranslateUi.isShown(id, text) -> R.string.tr_show_original to { TranslateUi.showOriginal(id, text) }
    TranslateUi.canOffer(id, text) -> R.string.tr_translate to { TranslateUi.translate(id, text) }
    else -> null
}

/** Detects the text's language while Translate is switched on, and keeps ML Kit open while this is on screen. */
@Composable
private fun TranslateWatch(key: String, text: String, eligible: Boolean) {
    DisposableEffect(Unit) { TranslateUi.attach(); onDispose { TranslateUi.detach() } }
    val on = Features.on
    LaunchedEffect(key, eligible, on) { if (Translate.MASTER in on) TranslateUi.detect(key, text, eligible) }
}

/** A post's or comment's text with a small "Translate" link under it, when it can be translated. */
@Composable
fun TranslatableText(id: String, text: String, content: @Composable (String) -> Unit) {
    val key = TranslateUi.key(id, text)
    TranslateWatch(key, text, eligible = true)
    content(TranslateUi.shown(id, text))
    TranslateLine(id, text, offer = true, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

/** Under a chat bubble: "Translated from Hindi · Show original", progress or an error. Translate itself is in the long-press sheet. */
@Composable
fun TranslateNote(id: String, text: String, eligible: Boolean, mine: Boolean, indent: Boolean = false) {
    TranslateWatch(TranslateUi.key(id, text), text, eligible)
    Row(Modifier.fillMaxWidth().padding(start = if (indent && !mine) 34.dp else 4.dp, end = 4.dp), horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start) {
        TranslateLine(id, text, offer = false, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun TranslateLine(id: String, text: String, offer: Boolean, color: Color) {
    val key = TranslateUi.key(id, text); val link = MaterialTheme.colorScheme.primary; val style = MaterialTheme.typography.labelMedium
    val pad = Modifier.padding(top = 4.dp, bottom = 2.dp)
    when (val s = TranslateUi.states[key]) {
        is TrState.Shown -> Row(pad, verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.tr_translated_from, Translate.name(s.from)) + "  ·  ", style = style, color = color)
            Text(stringResource(R.string.tr_show_original), style = style, color = link, modifier = Modifier.clickable { TranslateUi.showOriginal(id, text) })
        }
        is TrState.Working -> Text(stringResource(s.msg), style = style, color = color, modifier = pad)
        is TrState.Failed -> Row(pad) {
            Text(stringResource(s.msg) + "  ", style = style, color = MaterialTheme.colorScheme.error)
            Text(stringResource(R.string.tr_translate), style = style, color = link, modifier = Modifier.clickable { TranslateUi.translate(id, text) })
        }
        null -> if (offer && TranslateUi.canOffer(id, text))
            Text(stringResource(R.string.tr_translate), style = style, color = link, modifier = pad.clickable { TranslateUi.translate(id, text) })
    }
    TranslateUi.asking?.takeIf { it.key == key }?.let { DownloadSheet(it) }
}

/** Asked before any model is downloaded: what, how big, and Wi-Fi only unless mobile data is allowed. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DownloadSheet(a: TranslateUi.Ask) {
    val ctx = LocalContext.current; var mobileData by remember { mutableStateOf(false) }
    val names = a.missing.map(Translate::name).let { if (it.size == 2) Str.get(R.string.tr_and, it[0], it[1]) else it.joinToString() }
    ModalBottomSheet(onDismissRequest = { TranslateUi.asking = null }) {
        Column(Modifier.padding(horizontal = 24.dp).padding(bottom = 28.dp)) {
            Text(stringResource(R.string.tr_download_title), style = MaterialTheme.typography.titleLarge)
            Text(stringResource(R.string.tr_download_body, names, Translate.MODEL_MB * a.missing.size), style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 8.dp))
            Row(Modifier.fillMaxWidth().padding(top = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(stringResource(R.string.tr_mobile_data), style = MaterialTheme.typography.titleSmall)
                    Text(stringResource(R.string.tr_wifi_only), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Switch(mobileData, { mobileData = it })
            }
            Row(Modifier.fillMaxWidth().padding(top = 20.dp), horizontalArrangement = Arrangement.End) {
                TextButton({ TranslateUi.asking = null }) { Text(stringResource(R.string.tr_not_now)) }
                Spacer(Modifier.width(8.dp))
                Button({ TranslateUi.download(ctx, a, mobileData) }) { Text(stringResource(R.string.tr_download)) }
            }
        }
    }
}
