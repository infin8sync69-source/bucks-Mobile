package com.bucks.app.ui

import org.junit.Assert.*
import org.junit.Test

class SearchGapTest {
    @Test fun sanitizeRejectsPhoneEmailUrlsAndNoise() {
        assertNull(SearchGapClassifier.sanitizeQuery(""))
        assertNull(SearchGapClassifier.sanitizeQuery("a"))
        assertNull(SearchGapClassifier.sanitizeQuery("9876543210"))
        assertNull(SearchGapClassifier.sanitizeQuery("user@example.com"))
        assertNull(SearchGapClassifier.sanitizeQuery("https://example.com"))
        assertNull(SearchGapClassifier.sanitizeQuery("aaaaa"))
        assertEquals("paneer", SearchGapClassifier.sanitizeQuery("  paneer  "))
        assertEquals("ac", SearchGapClassifier.sanitizeQuery("ac"))
        assertEquals("plumber", SearchGapClassifier.sanitizeQuery("plumber"))
    }

    @Test fun autoOfflineVsNoLocalSupplyAreHonest() {
        val absent = SearchGapClassifier.classify(
            surface = "RIDE",
            kindFilter = "AUTO",
            readinessState = "NO_LOCAL_SUPPLY",
            registeredCount = 0,
            area = "Madikeri, Kodagu",
        )
        assertEquals(SearchGapKind.AUTO_DRIVER, absent.kind)
        assertEquals("Invite an auto driver", absent.ctaLabel)
        assertTrue(absent.headline.contains("No autos in Madikeri yet"))
        assertFalse(absent.canNotify)

        val offline = SearchGapClassifier.classify(
            surface = "RIDE",
            kindFilter = "AUTO",
            readinessState = "OFFLINE_NOW",
            registeredCount = 3,
            area = "Madikeri",
        )
        assertEquals("Invite more autos", offline.ctaLabel)
        assertTrue(offline.headline.contains("3 autos registered nearby"))
    }

    @Test fun peopleExploreAndContactsNeverEchoSearchedName() {
        for (surface in listOf("PEOPLE", "EXPLORE", "CONTACTS")) {
            val gap = SearchGapClassifier.classify(query = "Ravi Kumar", surface = surface, area = "Madikeri")
            val draft = SearchGapClassifier.buildDraft(gap, shortCode = "ABCD1234")
            assertFalse(gap.canNotify)
            assertNull(gap.sanitizedQuery)
            assertFalse(draft.contains("Ravi", ignoreCase = true))
        }
    }

    @Test fun shopDraftIncludesQueryAndHidesUuidUnlessOptedIn() {
        val gap = SearchGapClassifier.classify(query = "paneer", surface = "SEARCH", area = "Madikeri")
        assertEquals(SearchGapKind.SHOP, gap.kind)
        assertTrue(gap.canNotify)
        val uuid = "12345678-1234-1234-1234-1234567890ab"
        val withoutUuid = SearchGapClassifier.buildDraft(gap, shortCode = "ABCD1234", uuid = uuid, includeUuid = false)
        assertTrue(withoutUuid.contains("paneer"))
        assertTrue(withoutUuid.contains("play.google.com/store/apps/details?id=com.bucks.app&pcampaignid=web_share"))
        assertTrue(withoutUuid.contains("referrer=ref%3DABCD1234%26role%3DBUSINESS%26area%3DMadikeri"))
        assertFalse(withoutUuid.contains(uuid))

        val withUuid = SearchGapClassifier.buildDraft(gap, shortCode = "ABCD1234", uuid = uuid, includeUuid = true)
        assertTrue(withUuid.contains("referrer=ref%3D$uuid%26role%3DBUSINESS"))
        assertTrue(withUuid.contains("UUID: $uuid"))
    }

    @Test fun jobsAndServicesClassifyCorrectly() {
        val job = SearchGapClassifier.classify(surface = "JOBS", jobTypeLabel = "Part-time", area = "Mysuru")
        assertEquals(SearchGapKind.JOB_EMPLOYER, job.kind)
        assertTrue(job.headline.contains("part-time jobs in Mysuru"))

        val pro = SearchGapClassifier.classify(query = "plumber", surface = "SEARCH", area = "Mysuru")
        assertEquals(SearchGapKind.SERVICE_PRO, pro.kind)
        assertEquals("Invite a plumber", pro.ctaLabel)
        assertTrue(pro.canNotify)
    }
}
