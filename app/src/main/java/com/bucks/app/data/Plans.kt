package com.bucks.app.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.realtime.PostgresAction
import io.github.jan.supabase.realtime.RealtimeChannel
import io.github.jan.supabase.realtime.channel
import io.github.jan.supabase.realtime.postgresChangeFlow
import io.github.jan.supabase.postgrest.query.filter.FilterOperator
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.flow.onStart
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/*
 * Social wave 1, Brief 3: Plans (docs/SOCIAL_WAVE.md; backend contract "Plans (Brief 3)" in docs/SOCIAL_WAVE_CONTRACT.md).
 * A plan is a title and one to three options (a place and a time still to come) in a direct or group chat. create_plan writes the
 * chat message itself; members pick an option or "Can't"; the creator can cancel. Behind the switch chat_plans_on ([SocialWave.PLANS]).
 * Same rules and words as iOS's BucksCore/Plans.swift.
 */

private val pdb get() = Backend.client.postgrest

/** One option: a place to meet (typed, or a Bucks page with that page's own stored position) and a time. Never a person's position. */
@Serializable data class PlanOption(val place: String, val at: String, @SerialName("listing_id") val listingId: String? = null,
    val lat: Double? = null, val lng: Double? = null) {
    val instant: Instant? get() = PlanRules.parseInstant(at)
    fun json() = buildJsonObject {
        put("place", place.trim()); put("at", at)
        listingId?.let { put("listing_id", it) }
        if (lat != null && lng != null) { put("lat", lat); put("lng", lng) }
    }
}

@Serializable data class PlanReply(@SerialName("profile_id") val profileId: String, val name: String? = null, val choice: Int)

/** plan_view: the plan, everyone's replies, and mine (null: not answered; -1: "Can't"). */
@Serializable data class PlanView(val id: String, @SerialName("conversation_id") val conversationId: String, @SerialName("created_by") val createdBy: String,
    val title: String, val options: List<PlanOption> = emptyList(), @SerialName("cancelled_at") val cancelledAt: String? = null,
    @SerialName("created_at") val createdAt: String? = null, @SerialName("my_choice") val myChoice: Int? = null, val replies: List<PlanReply> = emptyList()) {
    val cancelled get() = cancelledAt != null
    /** How many picked each option. Counts only, never who: the card doesn't name anyone. */
    val counts: List<Int> get() = options.indices.map { i -> replies.count { it.choice == i } }
}

/** What is wrong with a plan before it is sent, in the order the sheet shows them. */
enum class PlanProblem { TITLE, OPTION_COUNT, PLACE, TIME }

/** A draft option in the sheet: [at] null until a date and time are picked. */
data class PlanDraftOption(val place: String = "", val at: Instant? = null, val listingId: String? = null, val listingTitle: String? = null,
    val lat: Double? = null, val lng: Double? = null) {
    fun toOption() = PlanOption(place.trim(), (at ?: Instant.EPOCH).toString(), listingId, lat, lng)
}

/** The pure rules of a plan, shared word for word with iOS (PlanRules in BucksCore/Plans.swift) and covered by PlansTest. */
object PlanRules {
    const val TITLE_MAX = 80
    const val PLACE_MAX = 120
    const val MAX_OPTIONS = 3
    /** The reminder comes this long before the option's time. */
    const val REMINDER_LEAD_SECONDS = 3_600L
    private const val YEAR_SECONDS = 365L * 86_400L

    /** Plans are for chats with people: direct and group chats, never a page's inbox. */
    fun canPlan(kind: String?) = kind == "DIRECT" || kind == "GROUP"

    /** The first problem with a draft, or null when it can be sent (the server checks the same again). */
    fun problem(title: String, options: List<PlanDraftOption>, now: Instant): PlanProblem? {
        if (title.trim().length !in 1..TITLE_MAX) return PlanProblem.TITLE
        if (options.size !in 1..MAX_OPTIONS) return PlanProblem.OPTION_COUNT
        if (options.any { it.place.trim().length !in 1..PLACE_MAX }) return PlanProblem.PLACE
        if (options.any { val at = it.at; at == null || !at.isAfter(now) || at.isAfter(now.plusSeconds(YEAR_SECONDS)) }) return PlanProblem.TIME
        return null
    }

    private val clock = DateTimeFormatter.ofPattern("EEE d MMM, h:mm a", Locale.ENGLISH)
    private val hour = DateTimeFormatter.ofPattern("h:mm a", Locale.ENGLISH)
    /** An option's time as the card and the fallback text show it: "Sat 2 Jan, 7:30 PM". */
    fun whenText(at: Instant, zone: ZoneId): String = clock.format(at.atZone(zone))
    fun clockText(at: Instant, zone: ZoneId): String = hour.format(at.atZone(zone))

    /** "GMT+5:30", "GMT-4", "GMT": the zone the fallback's times are in. */
    fun offsetText(at: Instant, zone: ZoneId): String {
        val secs = zone.rules.getOffset(at).totalSeconds
        if (secs == 0) return "GMT"
        val sign = if (secs > 0) "+" else "-"; val abs = Math.abs(secs); val h = abs / 3600; val m = (abs % 3600) / 60
        return "GMT$sign$h" + (if (m != 0) ":" + m.toString().padStart(2, '0') else "")
    }

    /**
     * The text after the server's first line (which carries the title, places and link) for older builds and push previews: each
     * option with its time in the person's own time zone, then which zone that is. The server keeps at most 300 characters.
     */
    fun fallback(options: List<PlanOption>, zone: ZoneId): String {
        val times = options.mapNotNull { it.instant }
        if (times.isEmpty()) return ""
        val lines = options.mapIndexedNotNull { i, o -> o.instant?.let { "${i + 1}. ${o.place.trim().take(60)} · ${whenText(it, zone)}" } }
        return (lines + "Times are ${offsetText(times.first(), zone)}.").joinToString("\n").take(300)
    }

    /** When the reminder for [at] should ring: an hour before, or null when that moment has passed. */
    fun reminderAt(at: Instant, now: Instant): Instant? = at.minusSeconds(REMINDER_LEAD_SECONDS).takeIf { it.isAfter(now) }

    /** The reminder this person should have for a plan: the option they picked and when, or null (none, "Can't", cancelled, passed). */
    fun reminderFor(plan: PlanView, now: Instant): Pair<Int, Instant>? {
        if (plan.cancelled) return null
        val choice = plan.myChoice ?: return null
        val at = plan.options.getOrNull(choice)?.instant ?: return null
        return reminderAt(at, now)?.let { choice to it }
    }

    fun parseInstant(s: String?): Instant? {
        val t = s?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        return runCatching { Instant.parse(t) }.getOrNull() ?: runCatching { OffsetDateTime.parse(t).toInstant() }.getOrNull()
            ?: runCatching { OffsetDateTime.parse(t.replace(' ', 'T').let { if (Regex("[+-]\\d\\d$").containsMatchIn(it)) "$it:00" else it }).toInstant() }.getOrNull()
    }
}

/** bucks.app/plan/<id> links, and the chat route resolve_cards gives a plan card (chat/<conversation>?plan=<id>). */
object PlanLink {
    private val web = Regex("""(?i)^(?:https?://)?(?:www\.)?bucks\.app/plan/([0-9a-f-]{36})(?:[/?#].*)?$""")
    private val chat = Regex("""(?i)^chat/([^?/]+)\?(?:.*&)?plan=([0-9a-f-]{36})""")
    fun url(planId: String) = "https://bucks.app/plan/${planId.lowercase()}"
    /** The plan id in a Bucks plan link, or null. */
    fun id(url: String?): String? = web.find(url?.trim() ?: return null)?.groupValues?.get(1)?.lowercase()
    /** The in-app route a plan link opens: "plan/<id>" (that screen finds the plan's chat). */
    fun route(url: String?): String? = id(url)?.let { "plan/$it" }
    /** (conversation, plan) from "chat/<conversation>?plan=<id>", or null. */
    fun fromCardRoute(route: String?): Pair<String, String>? = chat.find(route?.trim() ?: return null)?.let { it.groupValues[1] to it.groupValues[2].lowercase() }
}

/**
 * Which plan a chat should bring into view when it opens: set by a plan link or a reminder, taken by that chat once. The chat screen
 * reads [pending] as state, so a chat already open under the link's loading screen still scrolls to the plan when it shows again.
 */
object PlanFocus {
    var pending by mutableStateOf<Pair<String, String>?>(null)
    fun take(conversationId: String): String? { val p = pending ?: return null; if (p.first != conversationId) return null; pending = null; return p.second }
}

// ---------- calls ----------

/** Makes a plan and posts its card into the chat; the server writes the message. Returns the plan id. */
suspend fun Backend.createPlan(conversationId: String, title: String, options: List<PlanOption>, fallback: String): String =
    pdb.rpc("create_plan", buildJsonObject {
        put("p_conv", conversationId); put("p_title", title.trim())
        put("p_options", buildJsonArray { options.forEach { add(it.json()) } }); put("p_fallback", fallback)
    }).data.trim().trim('"')

/** 0–2 picks an option, -1 is "Can't". */
suspend fun Backend.replyPlan(planId: String, choice: Int) { pdb.rpc("reply_plan", buildJsonObject { put("p_plan", planId); put("p_choice", choice) }) }

/** The creator only. */
suspend fun Backend.cancelPlan(planId: String) { pdb.rpc("cancel_plan", buildJsonObject { put("p_plan", planId) }) }

/** The plan, or null when I can't see it (not in its chat any more, its message removed, a block in a direct chat). */
suspend fun Backend.planView(planId: String): PlanView? =
    pdb.rpc("plan_view", buildJsonObject { put("p_plan", planId) }).decodeList<PlanView>().firstOrNull()

/**
 * Plan ids that changed, as they happen: this chat's plans (created, cancelled) and replies to any plan I can see (the caller keeps
 * the ones in this chat). A DELETE carries only ids and skips row-level security, so it is just a nudge to load the plan again.
 */
fun Backend.livePlans(conversationId: String): Pair<List<RealtimeChannel>, Flow<String>> {
    val stamp = System.nanoTime()
    val plans = client.channel("plans-$conversationId-$stamp")
    val replies = client.channel("plan-replies-$conversationId-$stamp")
    fun idOf(a: PostgresAction, key: String): String? = when (a) {
        is PostgresAction.Insert -> a.record[key]; is PostgresAction.Update -> a.record[key]; is PostgresAction.Delete -> a.oldRecord[key]; else -> null
    }?.let { runCatching { it.jsonPrimitive.content }.getOrNull() }
    val a = plans.postgresChangeFlow<PostgresAction>(schema = "public") { table = "chat_plans"; filter("conversation_id", FilterOperator.EQ, conversationId) }
        .map { idOf(it, "id") ?: "" }.onStart { plans.subscribe() }
    val b = replies.postgresChangeFlow<PostgresAction>(schema = "public") { table = "chat_plan_replies" }
        .map { idOf(it, "plan_id") ?: "" }.onStart { replies.subscribe() }
    return listOf(plans, replies) to merge(a, b)
}
