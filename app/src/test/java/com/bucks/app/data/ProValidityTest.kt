package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.util.Locale

/** The Bucks Pro card's validity bar and status pill (iOS ProValidityTests). */
class ProValidityTest {
    private val en = Locale.ENGLISH

    private fun access(paid: Boolean = false, remaining: Int = 100, limit: Int = 100, required: Boolean = false) =
        ProAccess(isPro = true, paidActive = paid, ordersUsed = limit - remaining, freeOrdersLimit = limit, ordersRemaining = remaining, subscriptionRequired = required)

    @Test
    fun freeOrdersShowRemainingOutOfLimit() {
        val v = proValidity(access(remaining = 60), null, locale = en)
        assertFalse(v.paid)
        assertEquals(0.6f, v.fraction, 0.0001f)
        assertEquals("60 / 100 orders", v.value)

        val full = proValidity(access(remaining = 100), null, locale = en)
        assertEquals(1f, full.fraction, 0.0001f)
        assertEquals("100 / 100 orders", full.value)
    }

    @Test
    fun usedUpFreeOrdersShowAnEmptyBar() {
        val v = proValidity(access(remaining = 0, required = true), null, locale = en)
        assertEquals(0f, v.fraction, 0.0001f)
        assertEquals("0 / 100 orders", v.value)
    }

    @Test
    fun zeroLimitNeverDividesByZero() {
        val v = proValidity(access(remaining = 0, limit = 0), null, locale = en)
        assertEquals(0f, v.fraction, 0.0001f)
    }

    @Test
    fun paidShowsTimeLeftInThePeriod() {
        val st = ProStatus(planCode = "PRO_3M", planLabel = "3 months", validFrom = "2027-01-01T00:00:00Z", validTill = "2027-01-11T00:00:00Z")
        val v = proValidity(access(paid = true), st, now = Instant.parse("2027-01-03T00:00:00Z"), locale = en)
        assertTrue(v.paid)
        assertEquals(0.8f, v.fraction, 0.0001f)
        assertEquals("Till 11 Jan 2027 · 3 months", v.value)
    }

    @Test
    fun paidWithoutValidFromCountsBackThePlanLength() {
        // 6 months before 1 Jul 2027 (India time) is 1 Jan 2027; now is exactly half way by days (181 days total).
        val st = ProStatus(planCode = "PRO_6M", planLabel = "6 months", validTill = "2027-07-01T00:00:00+05:30")
        val start = Instant.parse("2026-12-31T18:30:00Z")
        val end = Instant.parse("2027-06-30T18:30:00Z")
        val mid = Instant.ofEpochMilli((start.toEpochMilli() + end.toEpochMilli()) / 2)
        val v = proValidity(access(paid = true), st, now = mid, locale = en)
        assertEquals(0.5f, v.fraction, 0.001f)
        assertEquals("Till 1 Jul 2027 · 6 months", v.value)
    }

    @Test
    fun paidFractionIsClamped() {
        val st = ProStatus(planCode = "PRO_1M", planLabel = "1 month", validFrom = "2027-01-01T00:00:00Z", validTill = "2027-02-01T00:00:00Z")
        assertEquals(0f, proValidity(access(paid = true), st, now = Instant.parse("2027-03-01T00:00:00Z"), locale = en).fraction, 0f)
        assertEquals(1f, proValidity(access(paid = true), st, now = Instant.parse("2026-12-01T00:00:00Z"), locale = en).fraction, 0f)
    }

    @Test
    fun paidWithoutLabelUsesThePlanLength() {
        val st = ProStatus(planCode = "PRO_12M", validFrom = "2027-01-01 00:00:00+00:00", validTill = "2028-01-01 00:00:00+00:00")
        val v = proValidity(access(paid = true), st, now = Instant.parse("2027-01-01T00:00:00Z"), locale = en)
        assertEquals(1f, v.fraction, 0.0001f)
        assertEquals("Till 1 Jan 2028 · 12 months", v.value)
    }

    @Test
    fun planMonthsReadCodesAndLabels() {
        assertEquals(3, proPlanMonths("PRO_3M", null))
        assertEquals(12, proPlanMonths("PRO_12M", null))
        assertEquals(6, proPlanMonths(null, "6 months"))
        assertEquals(1, proPlanMonths(null, null))
    }

    @Test
    fun statusPillHasNoOrdersLeftCount() {
        assertEquals("Active", proStatusPill(access(remaining = 100), null, null))
        assertEquals("Active", proStatusPill(access(paid = true), "Business", "ACTIVE"))
        assertEquals("Renew", proStatusPill(access(remaining = 0, required = true), null, null))
        assertEquals("Business · Grace", proStatusPill(access(remaining = 40), "Business", "GRACE"))
    }
}
