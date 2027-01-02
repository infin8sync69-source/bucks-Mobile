package com.bucks.app.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/*
 * Nudity reports and chat media bans (migration nudity_flags.sql, contract docs/SOCIAL_WAVE_CONTRACT.md). Only people flag: a recipient
 * taps "Report nudity" on a photo or video. Android has no built-in nudity detector, so photos and videos from people I don't Sync with
 * are blurred ("Tap to view") in direct and group chats; nothing about the blur leaves the phone. Everything here is hidden while the
 * nudity_flags_on switch is 0.
 */

/** The rules, with no Android in them (unit-tested in NudityRulesTest). */
object NudityRules {
    const val SWITCH = "nudity_flags_on"
    /** Kinds of chat where reports and bans apply. Shop, order and delivery (LISTING) chats never do. */
    val CHAT_KINDS = setOf("DIRECT", "GROUP")
    private val VOICE_ENDINGS = Regex("\\.(m4a|aac|ogg|opus|mp3|wav|3gp|amr)$", RegexOption.IGNORE_CASE)

    fun isPhotoOrVideo(mime: String?) = mime.orEmpty().lowercase().let { it.startsWith("image/") || it.startsWith("video/") }
    /** What a ban blocks: any file but a voice note (the server's chat_media_kind). */
    fun isBlockedFile(mime: String?, name: String?) = !(mime.orEmpty().lowercase().startsWith("audio/") && VOICE_ENDINGS.containsMatchIn(name.orEmpty()))

    /** Blur an incoming photo or video until tapped: on, not mine, a direct or group chat, from someone I don't Sync with. */
    fun blur(on: Boolean, mine: Boolean, chatKind: String, mime: String?, senderSynced: Boolean) =
        on && !mine && chatKind in CHAT_KINDS && isPhotoOrVideo(mime) && !senderSynced
    /** Offer "Report nudity": on, not mine, not deleted, a photo or video in a direct or group chat. */
    fun canReport(on: Boolean, mine: Boolean, deleted: Boolean, chatKind: String, mime: String?) =
        on && !mine && !deleted && chatKind in CHAT_KINDS && isPhotoOrVideo(mime)
    /** While a ban runs (and the switch is on), photos, videos and files can't go into direct or group chats. */
    fun mediaBlocked(on: Boolean, banUntil: Instant?, chatKind: String, now: Instant = Instant.now()) =
        on && banUntil != null && banUntil.isAfter(now) && chatKind in CHAT_KINDS

    /** my_chat_media_ban's answer: a JSON timestamp, or null. */
    fun parseUntil(raw: String?): Instant? {
        val t = raw?.trim()?.trim('"').orEmpty()
        if (t.isEmpty() || t == "null") return null
        return runCatching { java.time.OffsetDateTime.parse(t.replace(' ', 'T').let { if (Regex("[+-]\\d{2}$").containsMatchIn(it)) "$it:00" else it }).toInstant() }.getOrNull()
    }
    /** "9 Jan 2027", the same as the server's refusal and the iOS app. */
    fun dateText(until: Instant, zone: ZoneId = ZoneId.systemDefault()): String = DateTimeFormatter.ofPattern("d MMM yyyy", Locale.ENGLISH).withZone(zone).format(until)
}

/** The switch and my ban, as the app knows them now. */
object NudityFlags {
    private val db get() = Backend.client.postgrest
    val on get() = Features.has(NudityRules.SWITCH)
    var banUntil by mutableStateOf<Instant?>(null); private set

    suspend fun refresh() { banUntil = if (!on) null else runCatching { NudityRules.parseUntil(db.rpc("my_chat_media_ban").data) }.getOrDefault(banUntil) }
    fun blocked(chatKind: String) = NudityRules.mediaBlocked(on, banUntil, chatKind)
    /** A file that would be refused in [chatKind] right now. Voice notes always go. */
    fun refuses(chatKind: String?, mime: String?, name: String?) = chatKind != null && blocked(chatKind) && NudityRules.isBlockedFile(mime, name)

    /** The recipient's report. [mediaPath]: the file as this phone showed it, so the report still works once chats are encrypted. */
    suspend fun report(messageId: String, mediaPath: String) {
        db.rpc("report_nudity", buildJsonObject { put("p_message", messageId); put("p_media_path", mediaPath) })
    }
    fun signedOut() { banUntil = null }
}
