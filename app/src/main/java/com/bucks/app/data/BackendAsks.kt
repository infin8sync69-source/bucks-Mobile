package com.bucks.app.data

import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/*
 * Social wave 1, Brief 2: Ask my Syncs (docs/SOCIAL_WAVE.md; contract docs/SOCIAL_WAVE_CONTRACT.md "Ask my Syncs"; social_wave.sql).
 * An ask is a post with is_ask = true; an answer is a comment with an optional card. Behind the switch social_asks_on (SocialWave.ASKS).
 * The server ranks answers and decides what each viewer may see (blocks, minors, personal ranking off); the app keeps its order.
 */

private val adb get() = Backend.client.postgrest

/** ask_state: only the asks among the ids come back. */
@Serializable data class AskState(@SerialName("post_id") val postId: String, @SerialName("solved_comment_id") val solvedCommentId: String? = null, val answers: Int = 0) {
    val solved get() = !solvedCommentId.isNullOrBlank()
}

/** ask_answers: best first (the solved one, then how many of my Syncs ↑ what the card points at, then public ↑). */
@Serializable data class AskAnswer(@SerialName("comment_id") val commentId: String, @SerialName("author_id") val authorId: String,
    @SerialName("author_name") val authorName: String? = null, @SerialName("author_photo") val authorPhoto: String? = null, val body: String = "",
    val card: JsonObject? = null, @SerialName("created_at") val createdAt: String, @SerialName("syncs_up") val syncsUp: Int = 0, val up: Int = 0,
    val solved: Boolean = false) {
    val cardRef get() = CardRef.of(card)
    /** The note alone, without the fallback line older builds show. */
    val note get() = cardRef?.let { CardText.note(body, it) } ?: body.trim()
}

/** ask_suggestions: pages at least 2 of my Syncs ↑ for the question (a count only). */
@Serializable data class AskSuggestion(@SerialName("listing_id") val listingId: String, val title: String, val category: String = "",
    @SerialName("photo_url") val photoUrl: String? = null, val area: String = "", @SerialName("distance_m") val distanceM: Double? = null,
    @SerialName("syncs_up") val syncsUp: Int = 0)

/** The pure rules of Ask my Syncs, shared word for word with iOS (Asks in BackendAsks.swift). */
object Asks {
    /** A count of my Syncs is shown only from 2 people up, so it never points at one person's vote (locked rule, audit §6). */
    const val MIN_COUNT = 2
    fun syncsShown(n: Int): Int? = n.takeIf { it >= MIN_COUNT }

    /** The kinds an answer's card may be (never a plan). */
    val ANSWER_KINDS = setOf("listing", "item", "job", "post")

    private val link = Regex("""(?i)(?:https?://)?(?:www\.)?bucks\.app/(post|listing|item|job|plan)/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})""")
    /** The card a pasted bucks.app link points at (a page, product, job or post), or null for anything else. */
    fun cardFromLink(text: String?): CardRef? {
        val m = link.find(text?.trim() ?: return null) ?: return null
        val (kind, id) = m.destructured
        return if (kind.lowercase() in ANSWER_KINDS) CardRef(kind.lowercase(), id.lowercase()) else null
    }

    /** The answer's text: the note alone, or with a card the note plus the fallback line (the server needs its link). */
    fun answerBody(note: String, card: CardRef?, cardTitle: String): String = if (card == null) note.trim() else CardText.body(note, cardTitle, card)
    fun canSend(note: String, card: CardRef?) = note.isNotBlank() || card != null

    /** What "Tell me when one joins" waits for: the question's words, short enough for want_notify. */
    fun notifyQuery(question: String): String = question.replace(Regex("[?!.,;:]+"), " ").replace(Regex("\\s+"), " ").trim().take(60).trim()

    /** Ask alerts are opt-in: an unset key means off (the server reads coalesce(notify.asks, false)). */
    fun alertsOn(notify: JsonObject): Boolean = notify["asks"]?.jsonPrimitive?.booleanOrNull ?: false

    /** Which ids to ask ask_state about: the ones never asked, or asked longer than [ttlMs] ago. At most 200 (the server's cap). */
    fun due(ids: Collection<String>, askedAt: Map<String, Long>, now: Long, ttlMs: Long): List<String> =
        ids.asSequence().distinct().filter { id -> askedAt[id]?.let { now - it > ttlMs } ?: true }.take(200).toList()
}

// ---------- calls ----------

suspend fun Backend.askState(ids: List<String>): List<AskState> {
    if (ids.isEmpty()) return emptyList()
    return adb.rpc("ask_state", buildJsonObject { put("p_posts", buildJsonArray { ids.take(200).forEach { add(kotlinx.serialization.json.JsonPrimitive(it)) } }) }).decodeList()
}

suspend fun Backend.askAnswers(postId: String): List<AskAnswer> = adb.rpc("ask_answers", buildJsonObject { put("p_post", postId) }).decodeList()

suspend fun Backend.askSuggestions(q: String, at: LatLng): List<AskSuggestion> =
    adb.rpc("ask_suggestions", buildJsonObject { put("q", q.trim().take(200)); put("lat", at.lat); put("lng", at.lng) }).decodeList()

/** The asker marks [commentId] as the answer, or clears it with null. */
suspend fun Backend.markSolved(postId: String, commentId: String?) {
    adb.rpc("mark_solved", buildJsonObject { put("p_post", postId); if (commentId != null) put("p_comment", commentId) else put("p_comment", JsonNull) })
}

/** An answer: a comment with an optional card; [body] comes from [Asks.answerBody]. */
suspend fun Backend.answerAsk(postId: String, me: String, body: String, card: CardRef?) {
    adb.from("post_comments").insert(buildJsonObject {
        put("post_id", postId); put("author_id", me); put("body", body); card?.let { put("card", it.json()) }
    })
}
