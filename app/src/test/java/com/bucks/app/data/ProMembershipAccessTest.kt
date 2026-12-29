package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Unit tests for Bucks Pro's "free up to 100 orders, then monthly subscription" access model. */
class ProMembershipAccessTest {

    @Test
    fun missingOrUnmigratedServerStatusDefaultsToFreeStarterTier() {
        val offline = resolveProAccess(null)
        assertTrue(offline.isPro)
        assertFalse(offline.paidActive)
        assertFalse(offline.subscriptionRequired)
        assertEquals(100, offline.freeOrdersLimit)
        assertEquals(100, offline.ordersRemaining)

        // Legacy server row without 100-order columns still grants free access up to 100 orders.
        val legacy = resolveProAccess(ProStatus(isPro = false, isTrial = false, trialEligible = true))
        assertTrue(legacy.isPro)
        assertFalse(legacy.paidActive)
        assertFalse(legacy.subscriptionRequired)
        assertEquals(100, legacy.ordersRemaining)
    }

    @Test
    fun zeroThrough99OrdersRemainFreeOnServer() {
        val start = resolveProAccess(
            ProStatus(
                isPro = true,
                ordersUsed = 0,
                freeOrdersLimit = 100,
                ordersRemaining = 100,
                subscriptionRequired = false,
                paidActive = false,
            )
        )
        assertTrue(start.isPro)
        assertEquals(100, start.ordersRemaining)
        assertFalse(start.subscriptionRequired)

        val ninetyNine = resolveProAccess(
            ProStatus(
                isPro = true,
                ordersUsed = 99,
                freeOrdersLimit = 100,
                ordersRemaining = 1,
                subscriptionRequired = false,
                paidActive = false,
            )
        )
        assertTrue(ninetyNine.isPro)
        assertEquals(99, ninetyNine.ordersUsed)
        assertEquals(1, ninetyNine.ordersRemaining)
        assertFalse(ninetyNine.subscriptionRequired)
    }

    @Test
    fun hundredOrdersWithoutSubscriptionRequiresMonthlyPlan() {
        val blocked = resolveProAccess(
            ProStatus(
                isPro = false,
                ordersUsed = 100,
                freeOrdersLimit = 100,
                ordersRemaining = 0,
                subscriptionRequired = true,
                paidActive = false,
            )
        )
        assertFalse(blocked.isPro)
        assertFalse(blocked.paidActive)
        assertTrue(blocked.subscriptionRequired)
        assertEquals(0, blocked.ordersRemaining)
    }

    @Test
    fun paidSubscriptionUnlocksAccessPastHundredOrders() {
        val paid = resolveProAccess(
            ProStatus(
                isPro = true,
                planCode = "PRO_6M",
                planLabel = "6 months",
                validTill = "2027-06-01T00:00:00Z",
                ordersUsed = 142,
                freeOrdersLimit = 100,
                ordersRemaining = 0,
                subscriptionRequired = false,
                paidActive = true,
            )
        )
        assertTrue(paid.isPro)
        assertTrue(paid.paidActive)
        assertFalse(paid.subscriptionRequired)
        assertEquals(142, paid.ordersUsed)
        assertEquals(0, paid.ordersRemaining)
    }

    @Test
    fun unifiedPlansUseSingleRazorpayLinkStructure() {
        assertEquals(listOf("PRO_1M", "PRO_3M", "PRO_6M", "PRO_12M"), DEFAULT_PRO_PLANS.map { it.code })
        assertEquals(
            listOf(
                "https://razorpay.me/@buckstech/199",
                "https://razorpay.me/@buckstech/499",
                "https://razorpay.me/@buckstech/699",
                "https://razorpay.me/@buckstech/1299",
            ),
            DEFAULT_PRO_PLANS.map { it.paymentLinkUrl },
        )
    }
}
