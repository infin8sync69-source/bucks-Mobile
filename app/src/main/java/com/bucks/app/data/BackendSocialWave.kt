package com.bucks.app.data

import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.filter.FilterOperator
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/*
 * Social wave 1, Brief 1 (docs/SOCIAL_WAVE.md, backend contract docs/SOCIAL_WAVE_CONTRACT.md, migration social_wave.sql):
 * cards in chat, Save, and Share to Moment. Each part has its own switch in the `settings` table, read with [Features];
 * while a switch is 0 the app hides that part and the server refuses it (detail BK_FEATURE_OFF).
 */

private val wdb get() = Backend.client.postgrest

/** The switches of this wave (settings rows, value 1 = on). */
object SocialWave {
    const val CARDS = "social_cards_on"
    const val SAVES = "post_saves_on"
    const val MOMENT = "share_to_moment_on"
    /** Brief 2, Ask my Syncs (BackendAsks.kt). */
    const val ASKS = "social_asks_on"
    /** Brief 3: making plans in chats (data/Plans.kt). A plan card still shows while it is 0. */
    const val PLANS = "chat_plans_on"
    val ALL = listOf(CARDS, SAVES, MOMENT, ASKS, PLANS)
    val cards get() = Features.has(CARDS)
    val saves get() = Features.has(SAVES)
    val moment get() = Features.has(MOMENT)
    val asks get() = Features.has(ASKS)
    val plans get() = Features.has(PLANS)
}

/** A shared thing, as a message's `card` holds it: exactly {kind, id}. The server resolves everything else when it is shown. */
@Serializable data class CardRef(val kind: String, val id: String) {
    fun json() = buildJsonObject { put("kind", kind); put("id", id.lowercase()) }
    /** The web address older builds and push previews open (the fallback line of the message's text). */
    val link: String get() = "https://bucks.app/$kind/${id.lowercase()}"
    companion object {
        val KINDS = setOf("listing", "item", "job", "post", "plan")
        fun of(o: JsonObject?): CardRef? {
            val k = o?.get("kind")?.jsonPrimitive?.content ?: return null
            val id = o["id"]?.jsonPrimitive?.content ?: return null
            return if (k in KINDS && id.isNotBlank()) CardRef(k, id.lowercase()) else null
        }
    }
}

/** resolve_cards: one row per card. state OK, SOLD_OUT, CLOSED or UNAVAILABLE (then every other field is null). */
@Serializable data class ResolvedCard(val kind: String, val id: String, val state: String, val title: String? = null, val subtitle: String? = null,
    val thumb: String? = null, val price: Int? = null, val currency: String? = null, val route: String? = null, val up: Int? = null,
    @SerialName("my_vote") val myVote: Int? = null) {
    val ref get() = CardRef(kind, id.lowercase())
    val available get() = state != "UNAVAILABLE"
}

/** Builds and reads the text a card message carries for older builds: the note (if any), then "<title> · <link>" on the last line. */
object CardText {
    fun body(note: String, title: String, ref: CardRef): String {
        val line = listOf(title.trim().take(80).ifBlank { null }, ref.link).filterNotNull().joinToString(" · ")
        return if (note.isBlank()) line else note.trim() + "\n" + line
    }
    /** The note alone: the text without its fallback line, when that line is this card's link. */
    fun note(body: String, ref: CardRef): String {
        // A plan's text is all the server's and the plan card's (title, places, times): nothing of it is a note.
        if (ref.kind == "plan") return ""
        val lines = body.trimEnd().lines()
        val last = lines.lastOrNull() ?: return body
        return if (last.contains("bucks.app/${ref.kind}/", ignoreCase = true)) lines.dropLast(1).joinToString("\n").trim() else body.trim()
    }
    private val web = Regex("""(?i)^https?://(?:www\.)?bucks\.app/(post|listing|item|job)/([0-9a-f-]{36})(?:[/?#].*)?$""")
    /** The in-app route for a Bucks web address (https://bucks.app/post/<id> ...), or null for any other address. */
    fun routeFor(url: String?): String? {
        PlanLink.route(url)?.let { return it }
        val m = web.find(url?.trim() ?: return null) ?: return null
        val (kind, id) = m.destructured
        return when (kind) { "post" -> "post/$id"; "job" -> "job/$id"; "listing" -> "listing/$id"; else -> null }
    }
}

// ---------- calls ----------

/** Up to 100 cards in one call; anything malformed is skipped by the server. */
suspend fun Backend.resolveCards(refs: Collection<CardRef>): List<ResolvedCard> {
    if (refs.isEmpty()) return emptyList()
    return wdb.rpc("resolve_cards", buildJsonObject { put("p_cards", buildJsonArray { refs.distinct().take(100).forEach { add(it.json()) } }) }).decodeList()
}

/** Sends a card into a chat: [body] is the fallback text from [CardText.body]. */
suspend fun Backend.sendCard(conversationId: String, me: String, ref: CardRef, body: String): MessageRow =
    wdb.from("messages").insert(buildJsonObject {
        put("conversation_id", conversationId); put("sender_id", me); put("body", body); put("card", ref.json())
    }) { select() }.decodeSingle()

/** Saves or unsaves a post; true when it is saved now. */
suspend fun Backend.savePost(postId: String, on: Boolean): Boolean =
    wdb.rpc("save_post", buildJsonObject { put("p_post", postId); put("p_on", on) }).data.trim() == "true"

@Serializable data class SavedPost(@SerialName("post_id") val postId: String, @SerialName("saved_at") val savedAt: String)
suspend fun Backend.savedPosts(limit: Int = 30, beforeIso: String? = null): List<SavedPost> =
    wdb.rpc("my_saved_posts", buildJsonObject { put("lim", limit); beforeIso?.let { put("before", it) } }).decodeList()

/** The posts behind saved ids, in the order given (row-level security drops any I can no longer see). */
suspend fun Backend.postsByIds(ids: List<String>): List<PostRow> {
    if (ids.isEmpty()) return emptyList()
    val rows = wdb.from("posts").select { filter { isIn("id", ids); filter("deleted_at", FilterOperator.IS, "null") } }.decodeList<PostRow>().associateBy { it.id }
    return ids.mapNotNull { rows[it] }
}

/** Which of my saved posts are among [ids] (to show the Save button filled). */
suspend fun Backend.savedAmong(me: String, ids: List<String>): Set<String> {
    if (ids.isEmpty()) return emptySet()
    @Serializable data class Row(@SerialName("post_id") val postId: String)
    return wdb.from("post_saves").select { filter { eq("profile_id", me); isIn("post_id", ids) } }.decodeList<Row>().map { it.postId }.toSet()
}

/** A Moment made from a PUBLIC post: the phone drew the sticker card into [mediaPath]; [postId] lets new builds link back to it. */
suspend fun Backend.postMomentFromPost(me: String, mediaPath: String, caption: String, audience: String, postId: String) {
    wdb.from("moments").insert(buildJsonObject {
        put("author_id", me); put("media_path", mediaPath); put("media_type", "IMAGE"); put("caption", caption); put("audience", audience); put("post_id", postId)
    })
}

/** True when a refusal was a switch that is off (the server's detail BK_FEATURE_OFF). */
fun Throwable.isFeatureOff(): Boolean = (message ?: "").contains("BK_FEATURE_OFF")

