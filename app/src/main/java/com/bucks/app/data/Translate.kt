package com.bucks.app.data

import android.content.Context
import android.net.ConnectivityManager
import android.util.LruCache
import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.common.model.RemoteModelManager
import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.languageid.LanguageIdentificationOptions
import com.google.mlkit.nl.languageid.LanguageIdentifier
import com.google.mlkit.nl.translate.TranslateRemoteModel
import com.google.mlkit.nl.translate.TranslatorOptions
import kotlinx.coroutines.tasks.await

/*
 * Social wave 2, Translate (docs/SOCIAL_WAVE.md §6). Posts, comments and chat messages are translated on this phone only, with
 * ML Kit: no text is sent to a server, written to disk or logged. Translations and detected languages are kept in memory only.
 * Every language starts off: a native speaker checks 30 real messages before its switch is turned on (docs/SOCIAL_WAVE_CONTRACT.md).
 * The same rules are in ios/Sources/BucksCore/Translate.swift.
 */

/** Which switches, languages and target apply. No Android calls here, so TranslateTest covers all of it. */
object Translate {
    /** The master switch (settings row, value 1 = on; a missing row is off). */
    const val MASTER = "translate_on"
    /** The languages ML Kit translates on the phone that Bucks offers. ML Kit has no Malayalam. */
    val LANGUAGES = listOf("en", "hi", "kn", "ta", "te", "mr", "gu", "bn", "ur")
    /** One switch per language: translate_hi, translate_ta ... */
    fun switchFor(lang: String) = "translate_$lang"
    val SWITCHES = listOf(MASTER) + LANGUAGES.map(::switchFor)
    /** About how big one language's model is, for the download sheet. */
    const val MODEL_MB = 30

    private val NAMES = mapOf("en" to "English", "hi" to "Hindi", "kn" to "Kannada", "ta" to "Tamil", "te" to "Telugu", "mr" to "Marathi",
        "gu" to "Gujarati", "bn" to "Bengali", "ur" to "Urdu")
    /** The language's English name ("Translated from Hindi"; the copy is English only for now). */
    fun name(lang: String) = NAMES[lang] ?: lang

    /** "hi-IN" -> "hi". Latin-letter forms ("hi-Latn"), "und" and blanks -> null: there is no model for them. */
    fun normalize(tag: String?): String? {
        val t = tag?.trim()?.replace('_', '-')?.lowercase().orEmpty()
        if (t.isEmpty() || t == "und" || t.contains("-latn")) return null
        val lang = when (val l = t.substringBefore('-')) { "in" -> "id"; "iw" -> "he"; else -> l }
        return lang.takeIf { it.length in 2..3 && it.all(Char::isLetter) }
    }

    /** A language can be used when the master switch and its own switch are on, and the phone has a model for it. */
    fun usable(lang: String?, on: Set<String>) = lang != null && MASTER in on && lang in LANGUAGES && switchFor(lang) in on

    /** The language to translate into: the one chosen in the app, else the phone's. Null (show nothing) when it is off or unsupported. */
    fun target(appTag: String?, deviceTag: String?, on: Set<String>): String? =
        normalize(appTag?.takeIf { it.isNotBlank() } ?: deviceTag)?.takeIf { usable(it, on) }

    /** Offer Translate only for real text (not a card, a deleted or a call message), from a switched-on language into another one. */
    fun canOffer(text: String?, source: String?, target: String?, on: Set<String>, card: Boolean = false, deleted: Boolean = false, call: Boolean = false): Boolean =
        !text.isNullOrBlank() && !card && !deleted && !call && source != null && target != null && source != target && usable(source, on) && usable(target, on)
}

/** ML Kit, opened when first needed and closed by [close] when the last screen showing translatable text goes away. Main thread only. */
object Translator {
    private var identifier: LanguageIdentifier? = null
    private val clients = mutableMapOf<String, com.google.mlkit.nl.translate.Translator>()
    /** Text -> detected language ("" = none), and "src>tgt\ntext" -> translation. Memory only. */
    private val detected = LruCache<String, String>(500)
    private val done = LruCache<String, String>(200)

    /** The text's language, or null when it is unclear or has no model (Latin-letter Hindi, for one). */
    suspend fun detect(text: String): String? {
        detected.get(text)?.let { return it.ifEmpty { null } }
        val id = identifier ?: LanguageIdentification.getClient(LanguageIdentificationOptions.Builder().setConfidenceThreshold(0.5f).build()).also { identifier = it }
        val lang = Translate.normalize(runCatching { id.identifyLanguage(text.take(1000)).await() }.getOrNull())
        detected.put(text, lang ?: "")
        return lang
    }

    /** The languages of this pair whose model isn't on the phone yet. */
    suspend fun missing(src: String, tgt: String): List<String> {
        val models = RemoteModelManager.getInstance()
        return listOf(src, tgt).filter { !runCatching { models.isModelDownloaded(TranslateRemoteModel.Builder(it).build()).await() }.getOrDefault(false) }
    }

    /** True when the phone is on mobile data (or another metered network), where a download waits unless the person allowed it. */
    fun metered(ctx: Context): Boolean = (ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager)?.isActiveNetworkMetered ?: true

    suspend fun download(src: String, tgt: String, mobileData: Boolean) {
        val conditions = DownloadConditions.Builder().apply { if (!mobileData) requireWifi() }.build()
        client(src, tgt).downloadModelIfNeeded(conditions).await()
    }

    fun cached(src: String, tgt: String, text: String): String? = done.get("$src>$tgt\n$text")

    suspend fun translate(src: String, tgt: String, text: String): String {
        cached(src, tgt, text)?.let { return it }
        val out = client(src, tgt).translate(text).await()
        done.put("$src>$tgt\n$text", out)
        return out
    }

    private fun client(src: String, tgt: String) = clients.getOrPut("$src>$tgt") {
        com.google.mlkit.nl.translate.Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(src).setTargetLanguage(tgt).build())
    }

    /** Frees the models' memory. The in-memory caches stay for the rest of the session. */
    fun close() {
        clients.values.forEach { runCatching { it.close() } }; clients.clear()
        identifier?.let { runCatching { it.close() } }; identifier = null
    }
}
