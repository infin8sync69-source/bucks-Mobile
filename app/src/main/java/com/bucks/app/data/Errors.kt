package com.bucks.app.data

import io.github.jan.supabase.exceptions.RestException
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.SerializationException
import com.bucks.app.R

/** Statuses that say nothing about the request itself: an expired or withheld token (401), a timeout (408), rate limiting (429). Retry them like a lost connection. */
private val TRANSIENT_STATUS = setOf(401, 408, 429)

/** True when the server answered and said no (its message is ours to show); false for a lost connection, a timeout, a gateway or server error (5xx), an expired token or a bad reply. */
fun isServerRefusal(e: Throwable) = e is RestException && e.statusCode in 400..499 && e.statusCode !in TRANSIENT_STATUS

/** True when no usable answer came back: no signal, a timeout, a 5xx/401/429 or a dropped connection. The action may or may not have reached the server. */
fun isTransportError(e: Throwable) = !isServerRefusal(e) && e !is SerializationException && e !is CancellationException

/**
 * The stable code a server function attached to its refusal (`raise exception ... using detail = 'BK_...'`), or null. Decide on this,
 * never on the sentence: the sentence is for people and may be reworded or translated.
 */
fun errorCode(e: Throwable): String? = Regex("\\bBK_[A-Z_]+\\b").find(listOfNotNull((e as? RestException)?.description, e.message).joinToString("\n"))?.value

/** Database wording that was never meant for people (a constraint, a policy, a missing function), by what it means to them. */
enum class RawDbText { DUPLICATE, NOT_ALLOWED, UNAVAILABLE, TOO_LONG, INTERNAL }

/** What kind of raw database text [msg] is, or null when it is a sentence we wrote ourselves (`raise exception '...'`). */
fun rawDbText(msg: String): RawDbText? {
    val m = msg.trim().lowercase()
    return when {
        m.isEmpty() -> null
        "duplicate key" in m -> RawDbText.DUPLICATE
        "row-level security" in m || "permission denied for" in m || "insufficient_privilege" in m -> RawDbText.NOT_ALLOWED
        "could not find the" in m || "schema cache" in m || (m.contains(Regex("^(function|relation|column) .* does not exist"))) -> RawDbText.UNAVAILABLE
        "value too long for type" in m -> RawDbText.TOO_LONG
        m.startsWith("{") || m.startsWith("<") || "violates check constraint" in m || "violates foreign key" in m || "violates not-null" in m ||
            "null value in column" in m || "invalid input syntax" in m || "out of range" in m || "jwt" in m || "syntax error" in m || m.startsWith("pgrst") -> RawDbText.INTERNAL
        else -> null
    }
}

/** The sentence the server sent with its refusal (PostgREST's "message"), unescaped, or null. */
fun serverSentence(e: Throwable): String? {
    val m = e.message ?: return null
    val quoted = Regex("\"message\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"").find(m)?.groupValues?.get(1)?.replace("\\\"", "\"")?.replace("\\\\", "\\")
    return (quoted ?: m.substringAfter("message: ", m).substringBefore("\n").take(140)).trim().takeIf { it.isNotBlank() }
}

/**
 * Our own database errors come back wrapped; show just the sentence we wrote. Connection problems get one plain sentence instead of
 * an exception name, and raw database text (a constraint, a policy) gets a plain sentence too. [fallback]: when there is nothing to say.
 */
fun friendlyError(e: Throwable, fallback: String = Str.get(R.string.g6_err_generic)): String {
    if (e is CancellationException || e is SerializationException) return fallback
    if (isTransportError(e)) return Str.get(R.string.g6_err_offline)
    if (errorCode(e) == "BK_E2EE_REQUIRED") return Str.get(R.string.e2ee_send_update)
    val text = serverSentence(e) ?: return fallback
    return when (rawDbText(text)) {
        RawDbText.DUPLICATE -> Str.get(R.string.err_duplicate)
        RawDbText.NOT_ALLOWED -> Str.get(R.string.err_not_allowed)
        RawDbText.UNAVAILABLE -> Str.get(R.string.err_unavailable)
        RawDbText.TOO_LONG -> Str.get(R.string.err_too_long)
        RawDbText.INTERNAL -> fallback
        null -> text.replaceFirstChar { it.uppercase() }
    }
}
