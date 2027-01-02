package com.bucks.app.data.e2ee

/**
 * Whether this build carries the encrypted-chat core (crypto/, libbucks_crypto.so through the UniFFI bindings in com.bucks.crypto).
 * A build made without scripts/crypto/build-android.sh has no .so: it can't read or start encrypted chats and shows
 * "Encrypted message, update Bucks to read it" for them. Checked once; a load failure is never retried in the same run.
 */
object E2eeNative {
    val available: Boolean by lazy { runCatching { com.bucks.crypto.cryptoVersion().isNotEmpty() }.getOrDefault(false) }
    val version: String? get() = if (available) runCatching { com.bucks.crypto.cryptoVersion() }.getOrNull() else null
}
