package com.bucks.app.data

import io.github.jan.supabase.postgrest.postgrest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import java.security.SecureRandom
import java.util.Base64

/**
 * Call media encryption, phase 1 (docs/E2EE_ARCHITECTURE.md §4, supabase/migrations/call_media_keys.sql). Same rules as iOS's
 * CallEncryption.swift.
 *
 * The caller's phone makes a random 256-bit key for each 1:1 call and offers it through the backend. The callee's new build answers
 * with answer_call_e2ee, which accepts the key in the same step as the answer; an old build answers with answer_call and the key is
 * never used. The caller connects only once the call is answered, and then asks the backend which key, if any, both phones use.
 * So both phones encrypt or neither does. Group rooms are never encrypted in phase 1.
 */
object CallKey {
    const val BYTES = 32

    /** A new key: 32 bytes from the platform's secure random, standard base64 (44 characters). */
    fun generate(random: SecureRandom = SecureRandom()): String {
        val bytes = ByteArray(BYTES).also(random::nextBytes)
        return Base64.getEncoder().encodeToString(bytes)
    }

    /** True for exactly what [generate] makes (and what the backend accepts). */
    fun isValid(key: String?): Boolean {
        if (key == null || key.length != 44 || !KEY_SHAPE.matches(key)) return false
        return runCatching { Base64.getDecoder().decode(key).size == BYTES }.getOrDefault(false)
    }

    private val KEY_SHAPE = Regex("^[A-Za-z0-9+/]{43}=$")
}

/** What the backend said to the caller's offer. */
enum class CallKeyOffer {
    /** Stored: wait for the answer, then ask which key is in use. */
    STORED,
    /** Switch off, call no longer ringing, or a group room: connect without encryption now. */
    DECLINED,
    /** The backend doesn't have call encryption yet: connect without encryption now. */
    UNSUPPORTED,
    /** The offer may or may not have been stored (lost connection): wait for the answer and ask, like STORED. */
    UNKNOWN,
}

/** The pure decisions, kept apart from the network so both apps can test the same cases. */
object CallEncryptionRules {
    /** The caller connects straight away only when it knows for sure no key was stored. */
    fun callerWaitsForAnswer(offer: CallKeyOffer): Boolean = offer == CallKeyOffer.STORED || offer == CallKeyOffer.UNKNOWN

    fun offerOutcome(stored: Boolean?, error: Throwable?): CallKeyOffer = when {
        error != null && error.isMissingFunction() -> CallKeyOffer.UNSUPPORTED
        error != null -> CallKeyOffer.UNKNOWN
        stored == true -> CallKeyOffer.STORED
        else -> CallKeyOffer.DECLINED
    }

    /** The key the room uses, or null for an unencrypted room. A malformed key from the server is a failure, never a silent downgrade. */
    fun mediaKey(fromServer: String?): String? = when {
        fromServer.isNullOrEmpty() -> null
        CallKey.isValid(fromServer) -> fromServer
        else -> error(CALL_KEY_ERROR)
    }

    /** The lock line shows only while the room really is encrypted and the other phone's media is decrypting. */
    fun showLock(encryptedRoom: Boolean, decryptTrouble: Boolean): Boolean = encryptedRoom && !decryptTrouble

    const val CALL_KEY_ERROR = "Could not set up call encryption. Try again."
}

/** One call's encryption state on this phone, kept across reconnects so a retry never offers a second key. */
class CallEncryptionSession(private val callId: String) {
    private var offer: CallKeyOffer? = null

    /**
     * Caller: offers a key (once per call), then, unless the offer was plainly refused, waits with [awaitAnswered] and returns the key
     * both phones use, or null for an unencrypted call. Throws when the answer can't be read (the caller must not guess).
     */
    suspend fun forOutgoing(awaitAnswered: suspend () -> Unit): String? {
        val outcome = offer ?: run {
            val k = CallKey.generate()
            val result = runCatching {
                Backend.client.postgrest.rpc("offer_call_key", buildJsonObject { put("p_call", callId); put("p_key", k) })
                    .decodeAs<JsonObject>()["stored"].bool()
            }
            CallEncryptionRules.offerOutcome(result.getOrNull(), result.exceptionOrNull()).also { offer = it }
        }
        if (!CallEncryptionRules.callerWaitsForAnswer(outcome)) return null
        awaitAnswered()
        return readKey()
    }

    /**
     * Callee: answers the call. A new backend answers and hands over the key in one step; an old one only has answer_call, and the call
     * stays unencrypted. [alreadyAnswered] is true on a reconnect, when only the key is read again.
     */
    suspend fun forIncoming(alreadyAnswered: Boolean): String? {
        if (alreadyAnswered) return readKey()
        val res = runCatching {
            Backend.client.postgrest.rpc("answer_call_e2ee", buildJsonObject { put("p_call", callId) }).decodeAs<JsonObject>()
        }
        res.exceptionOrNull()?.let { e ->
            if (!e.isMissingFunction()) throw e
            Backend.answerCall(callId)
            return null
        }
        return CallEncryptionRules.mediaKey(res.getOrThrow()["media_key"].str())
    }

    private suspend fun readKey(): String? {
        val res = runCatching {
            Backend.client.postgrest.rpc("call_media_key", buildJsonObject { put("p_call", callId) }).decodeAs<JsonObject>()
        }
        res.exceptionOrNull()?.let { e -> if (e.isMissingFunction()) return null else throw e }
        return CallEncryptionRules.mediaKey(res.getOrThrow()["media_key"].str())
    }

    private fun kotlinx.serialization.json.JsonElement?.bool(): Boolean? = (this as? JsonPrimitive)?.booleanOrNull
    private fun kotlinx.serialization.json.JsonElement?.str(): String? = (this as? JsonPrimitive)?.contentOrNull
}
