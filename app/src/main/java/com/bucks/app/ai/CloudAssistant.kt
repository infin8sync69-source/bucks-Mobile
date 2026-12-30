package com.bucks.app.ai

import com.bucks.app.BuildConfig
import com.bucks.app.data.Backend
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Tier 2 of the intent cascade: Claude in the cloud, through the `assistant` Supabase Edge Function (supabase/functions/assistant,
 * supabase/migrations/ai_cloud.sql). No AI key is in the app: the function holds it and checks the switch, consent (adults only) and
 * the daily quota (5 free, 50 with an active provider licence, reset at midnight IST). Only questions that reach Claude count.
 *
 * Claude only answers in text (with result cards the server fills from the database) or proposes one of [Tools]; the app validates
 * that proposal like any model answer ([IntentRouter.accept]) and runs it through its own confirmation sheet. iOS: BucksCore/CloudAssistant.swift.
 */
data class CloudQuota(
    val enabled: Boolean, val adult: Boolean, val consented: Boolean, val consentVersion: Int,
    val pro: Boolean, val limit: Int, val remaining: Int,
    /** Gemini (the free lite route) is switched on: it takes single commands and stands in for Claude once the quota is used up. */
    val gemini: Boolean = false,
) {
    /** Switched on, an adult, agreed: the assistant may ask the cloud. */
    val usable get() = enabled && adult && consented
    /** Whether a question on [route] can be asked now. */
    fun canAsk(route: CloudRoute) = usable && when (route) { CloudRoute.REASON -> remaining > 0 || gemini; CloudRoute.LITE -> gemini }
}

/** Which cloud model a line needs. The server may still move a REASON question to Gemini (vernacular switch, quota used up). */
enum class CloudRoute(val wire: String) {
    /** Claude: questions, several steps, price or time limits. Counted. */
    REASON("reason"),
    /** Gemini: one command or a short help line the phone could not place, most often in an Indian language. Free. */
    LITE("lite"),
}

data class CloudCard(val id: String, val kind: String, val title: String, val detail: String)

data class CloudReply(
    /** ok | off | consent | minor | quota | busy | slow | blocked | unavailable | unauthorized */
    val status: String,
    /** reason (Claude) or lite (Gemini): who answered; [quotaOut] = asked for Claude, answered by Gemini because today's questions are used up. */
    val route: String = "", val quotaOut: Boolean = false,
    val text: String = "", val action: ParsedIntent? = null, val cards: List<CloudCard> = emptyList(),
    val remaining: Int? = null, val limit: Int? = null, val pro: Boolean? = null,
    val needsClarification: Boolean = false, val choices: List<String> = emptyList(),
    val provider: String = "",
)

object CloudAssistant {
    const val SOURCE = "cloud"
    private val base get() = BuildConfig.SUPABASE_URL.trimEnd('/')
    val available get() = Backend.enabled && base.isNotBlank()

    /** Today's quota and consent; null when signed out or offline. */
    suspend fun quota(): CloudQuota? = rpc("ai_quota", JSONObject())?.let(::quotaOf)
    suspend fun giveConsent(version: Int): CloudQuota? = rpc("ai_consent_give", JSONObject().put("p_version", version))?.let(::quotaOf)
    suspend fun withdrawConsent(): CloudQuota? = rpc("ai_consent_withdraw", JSONObject())?.let(::quotaOf)

    /**
     * One question. [area] is the person's area label (never their phone number); [lat]/[lng] are used by the server for the search
     * only and are not sent to the model. Null when offline or the function could not be reached: the caller stays on the local tiers.
     */
    suspend fun ask(text: String, route: CloudRoute, voice: Boolean, area: String?, lat: Double?, lng: Double?, pending: String?, lang: String,
                    extraContext: Map<String, String> = emptyMap(),
                    onDelta: ((String) -> Unit)? = null,
                    onMeta: ((provider: String, route: String) -> Unit)? = null): CloudReply? {
        val ctx = JSONObject().put("area", area.orEmpty()).put("pending", pending.orEmpty()).put("lang", lang).put("voice_lang", lang)
        extraContext.forEach { (k, v) -> if (v.isNotBlank()) ctx.put(k, v) }
        if (lat != null && lng != null) ctx.put("lat", lat).put("lng", lng)
        val body = JSONObject().put("text", text).put("route", route.wire).put("voice", voice).put("context", ctx).put("stream", onDelta != null)
        val eventHandler: ((String, JSONObject) -> Unit)? = if (onDelta != null || onMeta != null) {
            { ev: String, data: JSONObject ->
                when (ev) {
                    "meta" -> onMeta?.invoke(
                        data.optString("provider").takeIf { it != "null" }.orEmpty(),
                        data.optString("route").takeIf { it != "null" }.orEmpty(),
                    )
                    "delta" -> onDelta?.invoke(data.optString("text"))
                }
            }
        } else null
        val j = post("$base/functions/v1/assistant", body, readTimeoutMs = 60_000, onEvent = eventHandler) ?: return null
        val action = j.optJSONObject("action")?.let { a ->
            val args = a.optJSONObject("args")?.let { o -> o.keys().asSequence().associateWith { o.optString(it) } } ?: emptyMap()
            ParsedIntent(a.optString("tool"), args, confidence = 1f, source = SOURCE)
        }
        val cards = j.optJSONArray("cards")?.let { arr -> (0 until arr.length()).mapNotNull { arr.optJSONObject(it) }.map {
            CloudCard(it.optString("id"), it.optString("kind"), it.optString("title"), it.optString("detail")) } } ?: emptyList()
        val choices = j.optJSONArray("choices")?.let { arr -> (0 until arr.length()).mapNotNull { arr.optString(it).takeIf(String::isNotBlank) } } ?: emptyList()
        val provider = j.optString("provider").takeIf { it != "null" }.orEmpty()
        return CloudReply(j.optString("status", "unavailable"), j.optString("route"), j.optBoolean("quota_out"), j.optString("text"), action, cards,
            j.optInt("remaining", -1).takeIf { it >= 0 }, j.optInt("limit", -1).takeIf { it >= 0 }, if (j.has("pro")) j.optBoolean("pro") else null,
            j.optBoolean("needs_clarification"), choices, provider = provider)
    }

    private fun quotaOf(j: JSONObject) = CloudQuota(
        enabled = j.optBoolean("enabled"), adult = j.optBoolean("adult", true), consented = j.optBoolean("consented"),
        consentVersion = j.optInt("consent_version", 1), pro = j.optBoolean("pro"), limit = j.optInt("limit", 5), remaining = j.optInt("remaining", 0),
        gemini = j.optBoolean("gemini"))

    private suspend fun rpc(name: String, body: JSONObject): JSONObject? = post("$base/rest/v1/rpc/$name", body, readTimeoutMs = 15_000)

    /**
     * POST with the signed-in token. With [onEvent] the function answers as Server-Sent Events ("meta", "delta", ... "done"):
     * each event but "done" goes to [onEvent] as it arrives, and "done" is the result.
     */
    private suspend fun post(url: String, body: JSONObject, readTimeoutMs: Int, onEvent: ((String, JSONObject) -> Unit)? = null): JSONObject? {
        if (!available) return null
        val token = Backend.currentAccessToken() ?: return null
        return withContext(Dispatchers.IO) {
            runCatching {
                val c = URL(url).openConnection() as HttpURLConnection
                try {
                    c.requestMethod = "POST"; c.doOutput = true; c.connectTimeout = 10_000; c.readTimeout = readTimeoutMs
                    c.setRequestProperty("apikey", BuildConfig.SUPABASE_ANON_KEY)
                    c.setRequestProperty("Authorization", "Bearer $token")
                    c.setRequestProperty("Content-Type", "application/json")
                    c.outputStream.use { it.write(body.toString().toByteArray()) }
                    if (c.responseCode !in 200..299) null
                    else if (onEvent == null || c.contentType?.startsWith("text/event-stream") != true) JSONObject(c.inputStream.bufferedReader().readText())
                    else {
                        var event = "message"; var done: JSONObject? = null
                        c.inputStream.bufferedReader().useLines { lines -> for (line in lines) {
                            when {
                                line.startsWith("event:") -> event = line.removePrefix("event:").trim()
                                line.startsWith("data:") -> { val d = JSONObject(line.removePrefix("data:").trim()); if (event == "done") done = d else onEvent(event, d) }
                            }
                            if (done != null) break
                        } }
                        done
                    }
                } finally { c.disconnect() }
            }.getOrNull()
        }
    }
}

/**
 * Which tier answers a line (docs/ai/README.md "Status"). Commands the rules or the on-device model understood ("auto to MG Road",
 * "my orders", "yes") stay on the phone. Claude (REASON) takes questions, several steps and price or time limits ("veg biryani under
 * ₹200 in 30 min"). Gemini (LITE) takes lines the phone could not place; Indian-language lines come first here: a short line in
 * Kannada or Hinglish that the phone couldn't place goes to Gemini instead of falling through to the English results list.
 * Same rules on iOS (CloudGate in BucksCore/CloudAssistant.swift).
 */
object CloudGate {
    private val QUESTION = Regex("\\?|^(what|which|where|when|how|why|who|whom|is|are|can|could|should|would|does|do|will)\\b|\\b(kya|kaise|kahan|kaha|kaun|kitna|kitne|kitni|kab|kyun|kyon|enna|yenu|yaava|ela|evaru|entha)\\b")
    private val DATA = Regex("₹\\s?\\d|\\b(rs\\.?|inr|rupees?)\\s?\\d|\\d+\\s?(rs|rupees?|/-)\\b|\\b(under|below|less than|within|max|upto|up to)\\s+₹?\\d|\\bin\\s+\\d+\\s?(min|mins|minutes|hrs?|hours?)\\b|\\b(open now|open late|delivers? (by|before|in))\\b")
    private val MULTI = Regex("\\b(and then|then|after that|afterwards|also|aur phir|phir|uske baad)\\b")
    /** Romanised Hindi, Kannada, Tamil and Telugu words people type in Latin letters. */
    private val ROMANISED = Regex("\\b(kya|hai|hain|nahi|chahiye|kahan|kaise|kitna|mujhe|mera|meri|aur|wala|wali|bhai|jaldi|sasta|beku|beda|illa|ide|yenu|venum|vendam|enna|irukka|kavali|ledu|undi|cheppu)\\b")

    /** An Indian-language line: Indic or Arabic script, romanised Hindi/Kannada/Tamil/Telugu, or an Indian voice language picked. */
    fun isVernacular(text: String, lang: String = "en-IN"): Boolean =
        text.any { it.isLetter() && Character.UnicodeScript.of(it.code) != Character.UnicodeScript.LATIN } ||
            !lang.lowercase().startsWith("en") || ROMANISED.containsMatchIn(text.lowercase())

    /** Null: answer on the phone. */
    fun route(text: String, local: ParsedIntent, classicSearch: Boolean, lang: String = "en-IN"): CloudRoute? {
        val l = text.lowercase().trim()
        if (local.tool == Tools.CONFIRM || local.tool == Tools.CANCEL) return null
        val data = DATA.containsMatchIn(l); val multi = MULTI.containsMatchIn(l)
        // Understood on the phone (rules at >= 0.9, or the on-device model's checked answer): only data or several steps go further.
        val understood = local.tool != Tools.HELP && !classicSearch && (local.source != "rules" || local.confidence >= 0.9f)
        if (understood) return if (data || multi) CloudRoute.REASON else null
        if (data || multi || QUESTION.containsMatchIn(l)) return CloudRoute.REASON
        val words = l.split(Regex("\\s+")).count { w -> w.any { it.isLetter() } }
        return when {
            local.tool == Tools.HELP -> CloudRoute.LITE
            classicSearch && (words >= 5 || isVernacular(text, lang)) -> CloudRoute.LITE
            else -> null
        }
    }
}
