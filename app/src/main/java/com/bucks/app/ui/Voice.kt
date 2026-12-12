package com.bucks.app.ui

import com.bucks.app.data.Str
import com.bucks.app.R
import android.Manifest
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat
import java.util.Locale

/** Languages offered in the voice picker. Offline packs depend on the device; Bhashini/IndicConformer can replace this later. */
val VOICE_LANGS = listOf("en-IN" to "English", "hi-IN" to "हिन्दी", "kn-IN" to "ಕನ್ನಡ", "ta-IN" to "தமிழ்", "te-IN" to "తెలుగు", "ml-IN" to "മലയാളം")

/** The voice language that matches the app language (Settings › Language), English otherwise. */
fun voiceLangForApp(): String = runCatching { val t = com.bucks.app.data.AppLanguages.current().tag.substringBefore('-').lowercase()
    VOICE_LANGS.firstOrNull { it.first.startsWith("$t-") }?.first }.getOrNull() ?: "en-IN"

class VoiceState {
    var listening by mutableStateOf(false); var partial by mutableStateOf("")
    /** How loud the voice is right now, 0..1 (the recogniser's level), for the listening orb (QA BUG-046). */
    var level by mutableStateOf(0f)
    /** Stop listening and use what was heard so far; [cancel] drops it. Set while a recogniser exists. */
    var stop: () -> Unit = {}; var cancel: () -> Unit = {}
}

/** Push-to-talk speech recognition using the platform recogniser (free, on-device where a language pack exists). */
@Composable
fun rememberVoiceInput(lang: String, onResult: (String) -> Unit, onError: (String) -> Unit): Pair<VoiceState, () -> Unit> {
    val ctx = LocalContext.current
    val state = remember { VoiceState() }
    val recognizer = remember { if (SpeechRecognizer.isRecognitionAvailable(ctx)) SpeechRecognizer.createSpeechRecognizer(ctx) else null }
    DisposableEffect(recognizer) { onDispose { recognizer?.destroy() } }
    fun start() {
        val r = recognizer ?: return onError(Str.get(R.string.g5_voice_unavailable))
        r.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(p: Bundle?) { state.listening = true; state.partial = "" }
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(v: Float) { state.level = ((v + 2f) / 12f).coerceIn(0f, 1f) }
            override fun onBufferReceived(b: ByteArray?) {}
            override fun onEndOfSpeech() { state.listening = false; state.level = 0f }
            override fun onError(e: Int) { state.listening = false; onError(when (e) { SpeechRecognizer.ERROR_NO_MATCH -> Str.get(R.string.g5_voice_no_match); SpeechRecognizer.ERROR_NETWORK -> Str.get(R.string.g5_voice_no_network); SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> Str.get(R.string.g5_voice_mic_needed); else -> Str.get(R.string.g5_voice_cant_hear) }) }
            override fun onResults(b: Bundle?) { state.listening = false; b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.let(onResult) }
            override fun onPartialResults(b: Bundle?) { b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.let { state.partial = it } }
            override fun onEvent(t: Int, p: Bundle?) {}
        })
        r.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM); putExtra(RecognizerIntent.EXTRA_LANGUAGE, lang)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true); putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, false) })
    }
    state.stop = { recognizer?.stopListening(); state.listening = false; state.level = 0f }
    state.cancel = { recognizer?.cancel(); state.listening = false; state.level = 0f; state.partial = "" }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted -> if (granted) start() else onError(Str.get(R.string.g5_voice_mic_denied)) }
    // A tap while listening stops and uses what was heard; otherwise it starts.
    val trigger: () -> Unit = { if (state.listening) state.stop() else if (ContextCompat.checkSelfPermission(ctx, Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED) start() else permission.launch(Manifest.permission.RECORD_AUDIO) }
    return state to trigger
}

/** Reads confirmations aloud so a voice-first booking can be done hands-free. */
class Speaker(ctx: Context) {
    private var ready = false
    private var queued: Pair<String, String>? = null
    /** True while a reply is being read aloud, so the panel can offer Stop (QA BUG-046). */
    var speaking by mutableStateOf(false); private set
    private val tts: TextToSpeech = TextToSpeech(ctx) { if (it == TextToSpeech.SUCCESS) { ready = true; listen(); queued?.let { (t, l) -> queued = null; say(t, l) } } }
    private fun listen() { tts.setOnUtteranceProgressListener(object : android.speech.tts.UtteranceProgressListener() {
        override fun onStart(id: String?) { speaking = true }
        override fun onDone(id: String?) { speaking = false }
        @Deprecated("Deprecated in Java") override fun onError(id: String?) { speaking = false }
        override fun onStop(id: String?, interrupted: Boolean) { speaking = false }
    }) }
    fun say(text: String, lang: String = "en-IN") { if (!ready) { queued = text to lang; return }; tts.language = Locale.forLanguageTag(lang); speaking = true; tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "bucks") }
    fun stop() { tts.stop(); speaking = false }
    fun shutdown() = tts.shutdown()
}
