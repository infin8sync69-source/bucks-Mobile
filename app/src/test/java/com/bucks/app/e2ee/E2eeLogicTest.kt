package com.bucks.app.e2ee

import com.bucks.app.data.CardRef
import com.bucks.app.data.e2ee.*
import org.junit.Assert.*
import org.junit.Test

/** Encrypted chats (docs/E2EE_ARCHITECTURE.md §3.4): the rules with no network, keystore or native code. The iOS tests check the same. */
class E2eeLogicTest {
    @Test fun envelopeRoundTrip() {
        val mls = ByteArray(300) { (it * 7).toByte() }
        val body = E2eeEnvelope.wrap(mls)
        assertTrue(body.startsWith("mls1:"))
        assertTrue(E2eeEnvelope.isEnvelope(body))
        assertArrayEquals(mls, E2eeEnvelope.unwrap(body))
    }

    @Test fun onlyWholeEnvelopesCount() {
        assertFalse(E2eeEnvelope.isEnvelope("hello"))
        assertFalse(E2eeEnvelope.isEnvelope("mls1:"))
        assertFalse(E2eeEnvelope.isEnvelope("mls1:abc def"))
        assertFalse(E2eeEnvelope.isEnvelope("see mls1:AAAA"))
        assertFalse(E2eeEnvelope.isEnvelope(null))
        assertNull(E2eeEnvelope.unwrap("hi there"))
    }

    @Test fun payloadRoundTripWithCardAndFile() {
        val p = E2eePayload(text = "नमस्ते, look", card = CardRef("listing", "0190a1b2-0000-7000-8000-00000000000a"),
            file = E2eeFile("conv/x.bin", "photo.jpg", "image/jpeg", 1234, 640, 480, key = "a2V5", nonce = "bm9uY2U="))
        val back = E2eePayloads.decode(E2eePayloads.encode(p))
        assertEquals(p, back)
    }

    @Test fun payloadIgnoresUnknownKeysAndRefusesOtherVersions() {
        assertEquals("hi", E2eePayloads.decode("""{"v":1,"text":"hi","later":true}""".toByteArray())?.text)
        assertNull(E2eePayloads.decode("""{"v":2,"text":"hi"}""".toByteArray()))
        assertNull(E2eePayloads.decode("not json".toByteArray()))
    }

    @Test fun payloadLimit() {
        assertTrue(E2eePayloads.fits("a".repeat(7000)))
        assertFalse(E2eePayloads.fits("a".repeat(8000)))
        // Indian scripts take three bytes a character.
        assertFalse(E2eePayloads.fits("क".repeat(2700)))
        assertThrows(PayloadTooLong::class.java) { E2eePayloads.encode(E2eePayload(text = "x".repeat(9000))) }
    }

    @Test fun startOnlyForDirectChatsWhenEveryoneHasAPhone() {
        assertTrue(E2eePolicy.canStart("DIRECT", true, true, true, 1, 1))
        assertFalse(E2eePolicy.canStart("GROUP", true, true, true, 3, 3))
        assertFalse(E2eePolicy.canStart("LISTING", true, true, true, 1, 1))
        assertFalse(E2eePolicy.canStart("DIRECT", false, true, true, 1, 1))
        assertFalse(E2eePolicy.canStart("DIRECT", true, false, true, 1, 1))
        assertFalse(E2eePolicy.canStart("DIRECT", true, true, false, 1, 1))
        assertFalse("the other person is on an old build", E2eePolicy.canStart("DIRECT", true, true, true, 0, 1))
    }

    @Test fun switchOffSendsReadableText() {
        assertTrue(E2eePolicy.encryptOutgoing(chatEncrypted = true, switchOn = true))
        assertFalse(E2eePolicy.encryptOutgoing(chatEncrypted = true, switchOn = false))
        assertFalse(E2eePolicy.encryptOutgoing(chatEncrypted = false, switchOn = true))
    }

    @Test fun fallbackAndPreviewText() {
        assertEquals(E2eeFallback.UPDATE, E2eeText.fallback(nativeAvailable = false))
        assertEquals(E2eeFallback.CANT_READ, E2eeText.fallback(nativeAvailable = true))
        assertTrue(E2eeText.isHidden("mls1:AAAA"))
        assertFalse(E2eeText.isHidden("New encrypted message"))
        assertFalse(E2eeText.isHidden(null))
    }

    @Test fun safetyNumberGroupsAndQr() {
        val d = (0 until 60).joinToString("") { (it % 10).toString() }
        val g = SafetyNumbers.groups(d)
        assertEquals(12, g.size); assertTrue(g.all { it.length == 5 }); assertEquals(d, g.joinToString(""))
        assertEquals("bucks-sn:1:$d", SafetyNumbers.qr(d))
        assertEquals(d, SafetyNumbers.parseQr(" bucks-sn:1:$d "))
        assertEquals(true, SafetyNumbers.matches(d, SafetyNumbers.qr(d)))
        assertEquals(false, SafetyNumbers.matches(d, SafetyNumbers.qr(d.reversed())))
        assertNull(SafetyNumbers.matches(d, "bucks:id:ABCDEFGH"))
        assertNull(SafetyNumbers.parseQr("bucks-sn:1:123"))
        assertTrue(SafetyNumbers.groups("12345").isEmpty())
    }

    @Test fun attachmentCipherRoundTripAndTamper() {
        val plain = ByteArray(5000) { it.toByte() }
        val s = E2eeFileCrypto.encrypt(plain)
        assertEquals(32, s.key.size); assertEquals(12, s.nonce.size)
        assertEquals(plain.size + 16, s.bytes.size)
        assertArrayEquals(plain, E2eeFileCrypto.decrypt(s.bytes, s.key, s.nonce))
        val bad = s.bytes.copyOf().also { it[10] = (it[10].toInt() xor 1).toByte() }
        assertThrows(Exception::class.java) { E2eeFileCrypto.decrypt(bad, s.key, s.nonce) }
        assertThrows(Exception::class.java) { E2eeFileCrypto.decrypt(s.bytes, ByteArray(32), s.nonce) }
        assertFalse("a fresh key every file", s.key.contentEquals(E2eeFileCrypto.encrypt(plain).key))
    }
}
