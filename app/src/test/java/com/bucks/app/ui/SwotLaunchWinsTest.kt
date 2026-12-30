package com.bucks.app.ui

import com.bucks.app.data.CatalogueCsv
import com.bucks.app.data.ListingRow
import org.junit.Assert.*
import org.junit.Test

class SwotLaunchWinsTest {
    @Test fun pendingReferralParsesWebAndCustomSchemeLinks() {
        val web = PendingReferral.parse("https://bucks.app/join?ref=ABCD1234&role=DRIVER&area=Madikeri+Town")
        assertNotNull(web)
        assertEquals("ABCD1234", web?.ref)
        assertEquals("DRIVER", web?.role)
        assertEquals("Madikeri Town", web?.area)
        assertEquals("vehicles", web?.targetHint)

        val custom = PendingReferral.parse("bucks://join?ref=12345678-1234-1234-1234-1234567890ab&role=BUSINESS")
        assertNotNull(custom)
        assertEquals("BUSINESS", custom?.role)
        assertEquals("listings", custom?.targetHint)

        val unknownRole = PendingReferral.parse("https://bucks.app/join?ref=ABCD1234&role=WEIRD")
        assertEquals("GENERAL", unknownRole?.role)
        assertEquals("referrals", unknownRole?.targetHint)

        assertNull(PendingReferral.parse("https://evil.example/join?ref=ABCD1234"))
        assertNull(PendingReferral.parse("https://bucks.app/join?ref=ab"))
        assertNull(PendingReferral.parse("https://bucks.app/other?ref=ABCD1234"))
    }

    @Test fun starterPacksAreValidNativeCsvs() {
        assertEquals(4, CatalogueCsv.STARTER_PACKS.size)
        for ((key, _) in CatalogueCsv.STARTER_PACKS) {
            val csv = CatalogueCsv.exportStarterPack(key)
            val kind = if (key == "SALON") "SKILL" else "BUSINESS"
            val listing = ListingRow(
                id = "l-test", kind = kind, ownerId = "u-1", title = "Test $key",
                category = key, typeKey = if (kind == "BUSINESS") "RETAIL_SHOP" else null, status = "LIVE", online = true,
            )
            val plan = CatalogueCsv.parse(csv, listing, emptyList())
            assertTrue("Pack $key had errors: ${plan.errors}", plan.errors.isEmpty())
            assertEquals("Pack $key row count", 5, plan.rows.size)
        }
    }

    @Test fun vernacularInviteDraftsIncludeNativeCopyAndLink() {
        val gap = SearchGapClassifier.classify(surface = "RIDE", kindFilter = "AUTO", area = "Madikeri")
        for (lang in InviteLang.entries) {
            val draft = SearchGapClassifier.buildDraft(gap, shortCode = "ABCD1234", lang = lang)
            assertTrue("Missing area in $lang", draft.contains("Madikeri"))
            assertTrue("Missing ref link in $lang", draft.contains("referrer=ref%3DABCD1234%26role%3DDRIVER"))
        }
        assertTrue(SearchGapClassifier.buildDraft(gap, shortCode = "ABCD1234", lang = InviteLang.KN).contains("ಆಟೋ"))
        assertTrue(SearchGapClassifier.buildDraft(gap, shortCode = "ABCD1234", lang = InviteLang.HI).contains("ऑटो"))
    }
}
