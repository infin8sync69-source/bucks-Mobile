package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.SecureRandom
import java.util.Base64

/** Call encryption's pure rules. Same cases as iOS's CallEncryptionTests. */
class CallEncryptionTest {
    private val fixed = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="

    @Test fun aNewKeyIs32RandomBytesInStandardBase64() {
        val k = CallKey.generate()
        assertEquals(44, k.length)
        assertEquals(32, Base64.getDecoder().decode(k).size)
        assertTrue(CallKey.isValid(k))
        assertNotEquals(k, CallKey.generate())
    }

    @Test fun theKeyEncodesTheRandomBytesExactly() {
        val seeded = object : SecureRandom() {
            override fun nextBytes(bytes: ByteArray) { for (i in bytes.indices) bytes[i] = i.toByte() }
        }
        assertEquals(fixed, CallKey.generate(seeded))
    }

    @Test fun onlyWellFormedKeysAreValid() {
        assertTrue(CallKey.isValid(fixed))
        assertFalse(CallKey.isValid(null))
        assertFalse(CallKey.isValid(""))
        assertFalse(CallKey.isValid(fixed.dropLast(1)))
        assertFalse(CallKey.isValid(fixed.replace('A', '-')))
        assertFalse(CallKey.isValid(Base64.getEncoder().encodeToString(ByteArray(16))))
    }

    @Test fun theCallerWaitsForTheAnswerUnlessTheOfferWasPlainlyRefused() {
        assertTrue(CallEncryptionRules.callerWaitsForAnswer(CallKeyOffer.STORED))
        assertTrue(CallEncryptionRules.callerWaitsForAnswer(CallKeyOffer.UNKNOWN))
        assertFalse(CallEncryptionRules.callerWaitsForAnswer(CallKeyOffer.DECLINED))
        assertFalse(CallEncryptionRules.callerWaitsForAnswer(CallKeyOffer.UNSUPPORTED))
    }

    @Test fun theOfferOutcomeFollowsTheServer() {
        assertEquals(CallKeyOffer.STORED, CallEncryptionRules.offerOutcome(true, null))
        assertEquals(CallKeyOffer.DECLINED, CallEncryptionRules.offerOutcome(false, null))
        assertEquals(CallKeyOffer.DECLINED, CallEncryptionRules.offerOutcome(null, null))
        assertEquals(CallKeyOffer.UNSUPPORTED, CallEncryptionRules.offerOutcome(null, RuntimeException("PGRST202 Could not find the function public.offer_call_key")))
        assertEquals(CallKeyOffer.UNKNOWN, CallEncryptionRules.offerOutcome(null, RuntimeException("timeout")))
    }

    @Test fun aKeyFromTheServerIsUsedOnlyWhenWellFormed() {
        assertEquals(fixed, CallEncryptionRules.mediaKey(fixed))
        assertNull(CallEncryptionRules.mediaKey(null))
        assertNull(CallEncryptionRules.mediaKey(""))
        assertThrows(IllegalStateException::class.java) { CallEncryptionRules.mediaKey("garbage") }
    }

    @Test fun theLockShowsOnlyForAWorkingEncryptedCall() {
        assertTrue(CallEncryptionRules.showLock(encryptedRoom = true, decryptTrouble = false))
        assertFalse(CallEncryptionRules.showLock(encryptedRoom = true, decryptTrouble = true))
        assertFalse(CallEncryptionRules.showLock(encryptedRoom = false, decryptTrouble = false))
    }
}
