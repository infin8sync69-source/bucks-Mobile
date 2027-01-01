package com.bucks.app.data

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Scam Shield: every case in testdata/scam_shield_vectors.json, the same file iOS's ScamShieldTests runs. */
class ScamShieldTest {
    private fun vectors(): File {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "testdata/scam_shield_vectors.json")
            if (f.isFile) return f
            dir = dir.parentFile
        }
        error("testdata/scam_shield_vectors.json not found above ${System.getProperty("user.dir")}")
    }

    @Test fun sharedVectors() {
        val cases = Json.parseToJsonElement(vectors().readText()).jsonObject["cases"]!!.jsonArray
        assertTrue("at least 60 cases", cases.size >= 60)
        val failures = cases.mapNotNull { c ->
            val o = c.jsonObject
            val text = o["text"]!!.jsonPrimitive.content
            val flagged = o["flagged"]!!.jsonPrimitive.boolean
            val reason = o["reason"]?.jsonPrimitive?.content
            val got = ScamShield.check(text)?.code
            val ok = if (flagged) got != null && (reason == null || reason == got) else got == null
            if (ok) null else "[${o["lang"]?.jsonPrimitive?.content}] \"$text\": expected ${if (flagged) reason ?: "flagged" else "not flagged"}, got ${got ?: "not flagged"}"
        }
        assertEquals(failures.joinToString("\n"), 0, failures.size)
    }

    @Test fun emptyAndDigits() {
        assertNull(ScamShield.check(null)); assertNull(ScamShield.check("   "))
        assertEquals("otp 4821", ScamShield.normalize("OTP ४८२१"))
        assertEquals(1, ScamShield.osa("phonpe", "phonepe")); assertEquals(1, ScamShield.osa("flipkrat", "flipkart"))
    }
}
