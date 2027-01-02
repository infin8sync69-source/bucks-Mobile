package com.bucks.app.data.e2ee

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Keys at rest (docs/E2EE_ARCHITECTURE.md §3.2). A non-exportable AES-256 key in the Android Keystore wraps everything this phone
 * keeps for encrypted chats: the MLS state the Rust core exports (the signing key and group secrets) and the plaintext of messages it
 * has shown. The key has no user-authentication requirement, so chats open without a fingerprint and background work can read them.
 * Files are in noBackupFilesDir/e2ee/<profile>/, never in a backup. Each sealed file is bound to its name (GCM associated data), so a
 * file can't be swapped for another.
 */
object E2eeVault {
    private const val ALIAS = "bucks_e2ee_wrap_v1"
    private const val VERSION: Byte = 1

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).setRandomizedEncryptionRequired(true).setUserAuthenticationRequired(false).build())
        return gen.generateKey()
    }

    /** [1 version][12 IV][ciphertext + tag]; the Keystore picks the IV. */
    fun seal(plain: ByteArray, label: String): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.ENCRYPT_MODE, key()); c.updateAAD(label.toByteArray())
        val ct = c.doFinal(plain)
        return byteArrayOf(VERSION) + c.iv + ct
    }

    fun open(sealed: ByteArray, label: String): ByteArray {
        require(sealed.size > 13 && sealed[0] == VERSION) { "not sealed" }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, sealed, 1, 12)); c.updateAAD(label.toByteArray())
        return c.doFinal(sealed, 13, sealed.size - 13)
    }

    fun dir(ctx: Context, profile: String): File = File(File(ctx.noBackupFilesDir, "e2ee"), profile.replace(Regex("[^A-Za-z0-9-]"), "_")).apply { mkdirs() }

    /** Writes sealed bytes so a crash never leaves half a file: a temporary file, then a rename. */
    fun write(f: File, plain: ByteArray) {
        f.parentFile?.mkdirs()
        val tmp = File(f.parentFile, f.name + ".tmp")
        tmp.writeBytes(seal(plain, f.name)); if (!tmp.renameTo(f)) { f.delete(); tmp.renameTo(f) }
    }

    fun read(f: File): ByteArray? = if (f.exists()) runCatching { open(f.readBytes(), f.name) }.getOrNull() else null
}

/** Attachments: AES-256-GCM with a fresh random key and nonce per file (javax.crypto; the key travels inside the MLS message). */
object E2eeFileCrypto {
    class Sealed(val bytes: ByteArray, val key: ByteArray, val nonce: ByteArray)
    private val rng = SecureRandom()

    fun encrypt(plain: ByteArray): Sealed {
        val key = ByteArray(32).also(rng::nextBytes); val nonce = ByteArray(12).also(rng::nextBytes)
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        return Sealed(c.doFinal(plain), key, nonce)
    }

    /** Throws when the file was changed or the key is wrong (the GCM tag fails). */
    fun decrypt(ct: ByteArray, key: ByteArray, nonce: ByteArray): ByteArray {
        require(key.size == 32 && nonce.size == 12) { "bad key" }
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        return c.doFinal(ct)
    }
}
