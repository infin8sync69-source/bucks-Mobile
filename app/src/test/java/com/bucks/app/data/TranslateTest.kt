package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Social wave 2, Translate: switches, target and when to offer it. iOS runs the same cases in TranslateTests.swift. */
class TranslateTest {
    private val hiEn = setOf("translate_on", "translate_hi", "translate_en")

    @Test fun switchNames() {
        assertEquals("translate_on", Translate.MASTER)
        assertEquals("translate_hi", Translate.switchFor("hi"))
        assertEquals(listOf("translate_on", "translate_en", "translate_hi", "translate_kn", "translate_ta", "translate_te", "translate_mr",
            "translate_gu", "translate_bn", "translate_ur"), Translate.SWITCHES)
        assertFalse("ML Kit has no Malayalam", "ml" in Translate.LANGUAGES)
        assertTrue(Translate.SWITCHES.all { it in Features.ALL })
    }

    @Test fun normalize() {
        assertEquals("hi", Translate.normalize("hi-IN"))
        assertEquals("en", Translate.normalize("en_GB"))
        assertEquals("ta", Translate.normalize("TA"))
        assertNull(Translate.normalize("hi-Latn"))
        assertNull(Translate.normalize("und"))
        assertNull(Translate.normalize(""))
        assertNull(Translate.normalize(null))
    }

    @Test fun languageNeedsMasterAndItsOwnSwitch() {
        assertTrue(Translate.usable("hi", hiEn))
        assertFalse(Translate.usable("hi", setOf("translate_hi", "translate_en")))
        assertFalse(Translate.usable("ta", hiEn))
        assertFalse(Translate.usable("ml", hiEn + "translate_ml"))
        assertFalse(Translate.usable("hi", emptySet()))
    }

    @Test fun targetIsAppLanguageElsePhone() {
        assertEquals("en", Translate.target("en", "hi-IN", hiEn))
        assertEquals("hi", Translate.target(null, "hi-IN", hiEn))
        assertEquals("hi", Translate.target("", "hi-IN", hiEn))
        assertNull("the app's language is off: nothing", Translate.target("ta", "hi-IN", hiEn))
        assertNull("unsupported", Translate.target(null, "ml-IN", hiEn + "translate_ml"))
        assertNull(Translate.target("en", "en", setOf("translate_en", "translate_hi")))
    }

    @Test fun whenToOffer() {
        assertTrue(Translate.canOffer("नमस्ते", "hi", "en", hiEn))
        assertFalse("same language", Translate.canOffer("hello", "en", "en", hiEn))
        assertFalse("source off", Translate.canOffer("வணக்கம்", "ta", "en", hiEn))
        assertFalse("master off", Translate.canOffer("नमस्ते", "hi", "en", setOf("translate_hi", "translate_en")))
        assertFalse("not detected", Translate.canOffer("ok", null, "en", hiEn))
        assertFalse("no target", Translate.canOffer("नमस्ते", "hi", null, hiEn))
        assertFalse("empty", Translate.canOffer("  ", "hi", "en", hiEn))
        assertFalse("card", Translate.canOffer("नमस्ते", "hi", "en", hiEn, card = true))
        assertFalse("deleted", Translate.canOffer("नमस्ते", "hi", "en", hiEn, deleted = true))
        assertFalse("call", Translate.canOffer("नमस्ते", "hi", "en", hiEn, call = true))
    }

    @Test fun names() {
        assertEquals("Hindi", Translate.name("hi"))
        assertEquals("Urdu", Translate.name("ur"))
    }
}
