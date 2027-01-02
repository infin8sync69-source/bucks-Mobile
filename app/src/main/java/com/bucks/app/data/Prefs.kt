package com.bucks.app.data

import android.content.Context
import android.content.SharedPreferences
import androidx.annotation.StringRes
import com.bucks.app.R
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray

/**
 * Appearance and data preferences. These stay on the phone (they describe this device, not the
 * person), so they work signed out and in demo mode. Privacy and notification settings live in
 * Supabase (user_settings) because the server enforces them.
 */
object Prefs {
    enum class Theme(@StringRes private val labelRes: Int) { SYSTEM(R.string.g1_theme_system), LIGHT(R.string.g1_theme_light), DARK(R.string.g1_theme_dark); val label: String get() = Str.get(labelRes) }
    enum class TextSize(@StringRes private val labelRes: Int, val scale: Float) { SMALL(R.string.g1_text_small, 0.9f), NORMAL(R.string.g1_text_normal, 1f), LARGE(R.string.g1_text_large, 1.15f), HUGE(R.string.g1_text_huge, 1.3f); val label: String get() = Str.get(labelRes) }
    enum class MediaDownload(@StringRes private val labelRes: Int) { WIFI(R.string.g1_media_wifi), ALWAYS(R.string.g1_media_always), NEVER(R.string.g1_media_ask); val label: String get() = Str.get(labelRes) }

    private lateinit var sp: SharedPreferences
    fun init(ctx: Context) {
        sp = ctx.getSharedPreferences("bucks_prefs", Context.MODE_PRIVATE)
        // Light unless the person picked a theme (System included) in Settings.
        theme = runCatching { Theme.valueOf(sp.getString("theme", null) ?: "") }.getOrDefault(Theme.LIGHT)
        accent = runCatching { com.bucks.app.ui.theme.Accent.valueOf(sp.getString("accent", null) ?: "") }.getOrDefault(com.bucks.app.ui.theme.Accent.DEFAULT)
        textSize = runCatching { TextSize.valueOf(sp.getString("text", null) ?: "") }.getOrDefault(TextSize.NORMAL)
        mediaDownload = runCatching { MediaDownload.valueOf(sp.getString("media", null) ?: "") }.getOrDefault(MediaDownload.WIFI)
        reduceMotion = sp.getBoolean("reduceMotion", false)
        dataSaver = sp.getBoolean("dataSaver", false)
        language = sp.getString("language", "en") ?: "en"
        askedLocationFlag = sp.getBoolean("askedLocation", false)
        shareUsage = sp.getBoolean("shareUsage", true)
        recentSearches = loadSearches()
        sp.getString("country", null)?.let { Money.country = Countries.of(it) }
    }

    /** People put away with Not now in Explore's "People you may know" row (ExplorePeople), per signed-in person, on this phone only. */
    private const val MAX_DISMISSED_PEOPLE = 200
    fun dismissedPeople(me: String): Set<String> = if (!::sp.isInitialized) emptySet() else sp.getStringSet("dismissed_people_$me", emptySet()).orEmpty().toSet()
    fun dismissPerson(me: String, id: String) {
        if (!::sp.isInitialized) return
        val next = (dismissedPeople(me) + id).toList().takeLast(MAX_DISMISSED_PEOPLE).toSet()
        sp.edit().putStringSet("dismissed_people_$me", next).apply()
    }

    private const val MAX_SEARCH_HISTORY = 8
    private const val MAX_SEARCH_LEN = 40
    var recentSearches by mutableStateOf<List<String>>(emptyList()); private set

    private fun loadSearches(): List<String> = runCatching {
        val raw = sp.getString("recent_searches", null) ?: return emptyList()
        val arr = JSONArray(raw)
        buildList {
            for (i in 0 until arr.length()) {
                val s = arr.optString(i).trim()
                if (s.length >= 2) add(s)
            }
        }.take(MAX_SEARCH_HISTORY)
    }.getOrDefault(emptyList())

    private fun saveSearches(list: List<String>) {
        recentSearches = list
        if (!::sp.isInitialized) return
        val arr = JSONArray()
        list.forEach { arr.put(it) }
        sp.edit().putString("recent_searches", arr.toString()).apply()
    }

    /** Records an intentionally submitted search keyword (on-device only, MRU deduplicated, max 8). */
    fun recordSearch(raw: String) {
        val clean = raw.trim().replace(Regex("\\s+"), " ").take(MAX_SEARCH_LEN)
        if (clean.length < 2) return
        val next = buildList {
            add(clean)
            recentSearches.forEach { if (!it.equals(clean, ignoreCase = true)) add(it) }
        }.take(MAX_SEARCH_HISTORY)
        saveSearches(next)
    }

    fun removeSearch(keyword: String) {
        saveSearches(recentSearches.filterNot { it.equals(keyword, ignoreCase = true) })
    }

    fun clearSearches() {
        saveSearches(emptyList())
    }

    var theme by mutableStateOf(Theme.LIGHT); private set
    /** The theme: Glass (GRAPHITE) for new installs and anyone who never picked one; a saved choice is kept. */
    var accent by mutableStateOf(com.bucks.app.ui.theme.Accent.DEFAULT); private set
    var textSize by mutableStateOf(TextSize.NORMAL); private set
    var mediaDownload by mutableStateOf(MediaDownload.WIFI); private set
    var reduceMotion by mutableStateOf(false); private set
    var dataSaver by mutableStateOf(false); private set
    var language by mutableStateOf("en"); private set

    /** How I last had a shop's order delivered (MARKETPLACE, STORE_RIDER, PICKUP, SHIP) and paid (UPI, COD): preselected next time. */
    fun checkoutMode(listingId: String): String? = if (::sp.isInitialized) sp.getString("mode_$listingId", null) else null
    fun checkoutPayment(listingId: String): String? = if (::sp.isInitialized) sp.getString("pay_$listingId", null) else null
    fun rememberCheckout(listingId: String, mode: String, payment: String) { if (::sp.isInitialized) sp.edit().putString("mode_$listingId", mode).putString("pay_$listingId", payment).apply() }
    /** The cart, kept across app restarts (JSON; prices are checked again by the server when the order is placed). */
    var cartJson: String?
        get() = if (::sp.isInitialized) sp.getString("cart", null) else null
        set(v) { if (::sp.isInitialized) sp.edit().apply { if (v == null) remove("cart") else putString("cart", v) }.apply() }
    /** The store rider a shop last sent, preselected the next time it chooses one (per listing, on this phone). */
    fun lastRider(listingId: String): String? = if (::sp.isInitialized) sp.getString("rider_$listingId", null) else null
    /** The one-time "counts show after you vote" hint was seen (dismissed, or the person voted). */
    /** The after-sign-up sync suggestions were shown (they show at most once). */
    var syncSuggestSeen: Boolean
        get() = if (::sp.isInitialized) sp.getBoolean("sync_suggest_seen", false) else true
        set(v) { if (::sp.isInitialized) sp.edit().putBoolean("sync_suggest_seen", v).apply() }
    /** The glass UI switch as last read from the server (GlassUi); kept cached for diagnostics. */
    var glassUi: Boolean
        get() = if (::sp.isInitialized) sp.getBoolean("glass_ui", true) else true
        set(v) { if (::sp.isInitialized) sp.edit().putBoolean("glass_ui", v).apply() }
    /** Test builds only (Settings > App versions): show the glass UI on this phone whatever the server says. */
    var glassUiForced: Boolean
        get() = if (::sp.isInitialized) sp.getBoolean("glass_ui_forced", false) else false
        set(v) { if (::sp.isInitialized) sp.edit().putBoolean("glass_ui_forced", v).apply() }
    var voteHintSeen: Boolean
        get() = if (::sp.isInitialized) sp.getBoolean("vote_hint_seen", false) else true
        set(v) { if (::sp.isInitialized) sp.edit().putBoolean("vote_hint_seen", v).apply() }
    fun rememberRider(listingId: String, riderId: String) { if (::sp.isInitialized) sp.edit().putString("rider_$listingId", riderId).apply() }
    fun chooseTheme(t: Theme) { theme = t; sp.edit().putString("theme", t.name).apply() }
    fun chooseAccent(a: com.bucks.app.ui.theme.Accent) { accent = a; sp.edit().putString("accent", a.name).apply() }
    fun chooseTextSize(t: TextSize) { textSize = t; sp.edit().putString("text", t.name).apply() }
    fun chooseMediaDownload(m: MediaDownload) { mediaDownload = m; sp.edit().putString("media", m.name).apply() }
    fun enableReduceMotion(v: Boolean) { reduceMotion = v; sp.edit().putBoolean("reduceMotion", v).apply() }
    fun enableDataSaver(v: Boolean) { dataSaver = v; sp.edit().putBoolean("dataSaver", v).apply() }
    /** The location explainer was shown once (Continue or Not now); after that the system prompt or Settings decides. */
    private var askedLocationFlag = false
    var askedLocation: Boolean get() = askedLocationFlag; set(v) { askedLocationFlag = v; sp.edit().putBoolean("askedLocation", v).apply() }
    /** Adults can turn off usage analytics (Settings → Appearance and data). Under-18s are never tracked, whatever this says. */
    var shareUsage by mutableStateOf(true); private set
    fun enableShareUsage(v: Boolean) { shareUsage = v; sp.edit().putBoolean("shareUsage", v).apply(); if (!v) SearchLog.forgetMe() }
    /** App language: applied through AppCompat (see data/Locales.kt); kept here too so the server profile can be told. */
    fun chooseLanguage(tag: String) { language = tag; languageChosen = true; sp.edit().putString("language", tag).putBoolean("languageChosen", true).apply(); AppLanguages.apply(tag) }
    /** Onboarding: the language screen shows until a language is picked once. */
    var languageChosen: Boolean get() = ::sp.isInitialized && sp.getBoolean("languageChosen", false); private set(v) { sp.edit().putBoolean("languageChosen", v).apply() }
    /** The country picked at sign-in (ISO code), or null before that; drives the dial code, currency and UPI. */
    var countryIso: String? get() = if (::sp.isInitialized) sp.getString("country", null) else null; set(v) { sp.edit().putString("country", v).apply(); v?.let { Money.country = Countries.of(it) } }
    /** The terms version accepted on the phone screen (sent to the server after sign-in), or null. */
    var acceptedTerms: String? get() = if (::sp.isInitialized) sp.getString("acceptedTerms", null) else null; set(v) { sp.edit().putString("acceptedTerms", v).apply() }
    /** Set when a date of birth under 18 was entered: sign-up stays closed on this phone (no back-button retry). */
    var ageBlocked: Boolean get() = ::sp.isInitialized && sp.getBoolean("ageBlocked", false); set(v) { sp.edit().putBoolean("ageBlocked", v).apply() }
    /** Launches since install: the notification prompt waits for the second visit instead of greeting a new person. */
    val launches: Int get() = if (::sp.isInitialized) sp.getInt("launches", 0) else 0
    fun countLaunch() { if (::sp.isInitialized) sp.edit().putInt("launches", launches + 1).apply() }

    // ---------- first-run guidance (FirstRun.kt) ----------
    /** The three intro cards before sign-in were seen (finished or skipped). */
    var introCardsSeen: Boolean get() = !::sp.isInitialized || sp.getBoolean("introCardsSeen", false); set(v) { if (::sp.isInitialized) sp.edit().putBoolean("introCardsSeen", v).apply() }
    /** The Home tour was seen (finished or skipped); Help → "Show the app tour" clears it. */
    var tourSeen: Boolean get() = !::sp.isInitialized || sp.getBoolean("tourSeen", false); set(v) { if (::sp.isInitialized) sp.edit().putBoolean("tourSeen", v).apply() }
    /** When the location explainer last showed on launch (ms), so it comes back at most every 3 days. */
    var locationAskedAt: Long get() = if (::sp.isInitialized) sp.getLong("locationAskedAt", 0L) else Long.MAX_VALUE; set(v) { if (::sp.isInitialized) sp.edit().putLong("locationAskedAt", v).apply() }
    /** The launch-time notification request was made once; other reasons to ask (going online as a driver) still ask. */
    var notifAskedOnLaunch: Boolean get() = !::sp.isInitialized || sp.getBoolean("notifAskedOnLaunch", false); set(v) { if (::sp.isInitialized) sp.edit().putBoolean("notifAskedOnLaunch", v).apply() }
    /** The "open a page or add a vehicle" card: when it last showed (ms) and how often it was dismissed. */
    var nudgeShownAt: Long get() = if (::sp.isInitialized) sp.getLong("nudgeShownAt", 0L) else Long.MAX_VALUE; set(v) { if (::sp.isInitialized) sp.edit().putLong("nudgeShownAt", v).apply() }
    var nudgeDismissals: Int get() = if (::sp.isInitialized) sp.getInt("nudgeDismissals", 0) else Int.MAX_VALUE; set(v) { if (::sp.isInitialized) sp.edit().putInt("nudgeDismissals", v).apply() }
}
