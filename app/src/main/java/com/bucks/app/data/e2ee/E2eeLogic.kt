package com.bucks.app.data.e2ee

import com.bucks.app.data.CardRef
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/*
 * Encrypted direct chats, Phase E1 (docs/E2EE_ARCHITECTURE.md §3.4): the parts with no Android, network or native code in them, so
 * the JVM unit tests cover them. The iOS app has the same rules (BucksCore/E2ee).
 */

/** `messages.body` of an encrypted message: "mls1:" and the MLS message in standard base64, nothing else. */
object E2eeEnvelope {
    const val PREFIX = "mls1:"
    private val shape = Regex("^mls1:[A-Za-z0-9+/]+={0,2}$")
    fun isEnvelope(body: String?): Boolean = body != null && shape.matches(body)
    fun wrap(mls: ByteArray): String = PREFIX + b64(mls)
    fun unwrap(body: String?): ByteArray? = if (isEnvelope(body)) runCatching { unb64(body!!.substring(PREFIX.length)) }.getOrNull() else null
}

fun b64(b: ByteArray): String = java.util.Base64.getEncoder().encodeToString(b)
fun unb64(s: String): ByteArray = java.util.Base64.getDecoder().decode(s.trim())

/** An encrypted attachment: where its ciphertext is in the chat-e2ee bucket, what it is, and its AES-256-GCM key and nonce. */
@Serializable data class E2eeFile(val path: String, val name: String = "file", val mime: String = "application/octet-stream", val size: Long = 0,
                                  val width: Int? = null, val height: Int? = null, val key: String, val nonce: String) {
    /** The shape the chat screen reads from `MessageRow.attachment`, plus key and nonce so it knows to decrypt. */
    fun json(): JsonObject = buildJsonObject {
        put("path", path); put("name", name); put("mime", mime); put("size", size)
        width?.let { put("width", it) }; height?.let { put("height", it) }
        put("key", key); put("nonce", nonce); put("bucket", E2eePayloads.BUCKET)
    }
}

/** What an encrypted message holds, as UTF-8 JSON: the same keys on both apps. Unknown keys are ignored. */
@Serializable data class E2eePayload(val v: Int = 1, val text: String = "", val card: CardRef? = null, val file: E2eeFile? = null)

class PayloadTooLong : IllegalArgumentException("message too long")

object E2eePayloads {
    /** The most a message's plaintext may be, so its envelope stays under the server's 16000 characters. */
    const val MAX_BYTES = 8000
    /** Encrypted attachments live here, as opaque bytes. */
    const val BUCKET = "chat-e2ee"
    private val json = Json { ignoreUnknownKeys = true; explicitNulls = false; encodeDefaults = true }

    fun encode(p: E2eePayload): ByteArray {
        val b = json.encodeToString(p).toByteArray(Charsets.UTF_8)
        if (b.size > MAX_BYTES) throw PayloadTooLong()
        return b
    }
    /** Null for anything that isn't a payload this build understands (a newer version, garbage). */
    fun decode(b: ByteArray): E2eePayload? = runCatching { json.decodeFromString<E2eePayload>(b.toString(Charsets.UTF_8)) }.getOrNull()?.takeIf { it.v == 1 }
    fun fits(text: String): Boolean = runCatching { encode(E2eePayload(text = text)) }.isSuccess
}

/** Whether a chat gets encrypted on this phone. */
object E2eePolicy {
    /** A new group may be started: a direct chat, the switch on, this build carries the core, and both people have a registered phone. */
    fun canStart(kind: String, switchOn: Boolean, nativeAvailable: Boolean, iHaveDevice: Boolean, othersWithDevice: Int, others: Int): Boolean =
        kind == "DIRECT" && switchOn && nativeAvailable && iHaveDevice && others > 0 && othersWithDevice == others
    /** Outgoing messages are encrypted: the chat has a group, the switch is on (0 is the kill switch: readable text as before). */
    fun encryptOutgoing(chatEncrypted: Boolean, switchOn: Boolean): Boolean = chatEncrypted && switchOn
}

/** What a message shows when this phone can't decrypt it. */
enum class E2eeFallback {
    /** This build has no encryption core: "Encrypted message, update Bucks to read it". */
    UPDATE,
    /** The core is here but there's no key for it (history from before this phone joined, a lost key): "Encrypted message this phone can't read". */
    CANT_READ,
}

object E2eeText {
    fun fallback(nativeAvailable: Boolean): E2eeFallback = if (nativeAvailable) E2eeFallback.CANT_READ else E2eeFallback.UPDATE
    /** The inbox preview and push text are never the envelope itself. */
    fun isHidden(body: String?): Boolean = body != null && body.startsWith(E2eeEnvelope.PREFIX)
}

/** The 60-digit safety number: shown in 12 groups of 5, and as a QR code "bucks-sn:1:<digits>". */
object SafetyNumbers {
    private const val QR_PREFIX = "bucks-sn:1:"
    fun groups(digits: String): List<String> = if (valid(digits)) digits.chunked(5) else emptyList()
    fun valid(digits: String) = digits.length == 60 && digits.all { it in '0'..'9' }
    fun qr(digits: String) = QR_PREFIX + digits
    /** The digits in a scanned code, or null when it isn't a Bucks safety-number code. */
    fun parseQr(raw: String): String? = raw.trim().takeIf { it.startsWith(QR_PREFIX, ignoreCase = true) }?.substring(QR_PREFIX.length)?.takeIf { valid(it) }
    /** True or false for a safety-number code, null for any other code. */
    fun matches(mine: String, scanned: String): Boolean? = parseQr(scanned)?.let { it == mine }
}
