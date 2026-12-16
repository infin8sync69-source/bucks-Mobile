package com.bucks.app.ui.screens

import com.bucks.app.data.ListingRow
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.screens.booking.formatBookingScheduledAt
import com.bucks.app.ui.screens.booking.parseOfferParts
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Home FAB gating, unified activity filters, and Phase 2 booking formatters. */
class HomePresenceAndActivityTest {
    private fun listing(kind: String, status: String = "LIVE", online: Boolean = false) =
        ListingRow(id = "l-$kind-$status-$online", kind = kind, ownerId = "owner-1", title = "Test", status = status, online = online)

    @Test fun providerOnlineFollowsActiveDriverOrLiveServiceListing() {
        assertFalse(BucksViewModel.isProviderOnline(false, false, emptyList()))
        assertFalse(BucksViewModel.isProviderOnline(false, false, listOf(listing("BUSINESS", "PENDING", true))))
        assertFalse(BucksViewModel.isProviderOnline(false, false, listOf(listing("BUSINESS", "LIVE", false))))
        assertFalse(BucksViewModel.isProviderOnline(false, false, listOf(listing("DRIVER", "LIVE", true))))

        assertTrue(BucksViewModel.isProviderOnline(true, false, emptyList()))
        assertTrue(BucksViewModel.isProviderOnline(false, true, emptyList()))
        assertTrue(BucksViewModel.isProviderOnline(false, false, listOf(listing("BUSINESS", "LIVE", true))))
        assertTrue(BucksViewModel.isProviderOnline(false, false, listOf(listing("SKILL", "LIVE", true))))
    }

    @Test fun canGoOnlineRequiresOfflineAndEligibleAsset() {
        assertFalse(BucksViewModel.canProviderGoOnline(providerOnline = true, hasCheckedVehicle = true, listings = emptyList(), hasDemoListings = true))
        assertFalse(BucksViewModel.canProviderGoOnline(providerOnline = false, hasCheckedVehicle = false, listings = listOf(listing("BUSINESS", "PENDING", false)), hasDemoListings = false))

        assertTrue(BucksViewModel.canProviderGoOnline(providerOnline = false, hasCheckedVehicle = true, listings = emptyList(), hasDemoListings = false))
        assertTrue(BucksViewModel.canProviderGoOnline(providerOnline = false, hasCheckedVehicle = false, listings = listOf(listing("SKILL", "LIVE", false)), hasDemoListings = false))
        assertTrue(BucksViewModel.canProviderGoOnline(providerOnline = false, hasCheckedVehicle = false, listings = emptyList(), hasDemoListings = true))
    }

    @Test fun buyerOrderWaitingFiltersOutExpiredPlacedAndClosedOrders() {
        val now = 1_750_000_000_000L
        assertTrue(isOrderStillWaiting("PLACED", "2026-12-31T23:59:59Z", now))
        assertFalse(isOrderStillWaiting("PLACED", "2020-01-01T00:00:00Z", now))
        assertTrue(isOrderStillWaiting("PLACED", "", now))

        assertTrue(isOrderStillWaiting("ACCEPTED", "2020-01-01T00:00:00Z", now))
        assertTrue(isOrderStillWaiting("READY", "", now))
        assertTrue(isOrderStillWaiting("PICKED_UP", "", now))
        assertTrue(isOrderStillWaiting("SHIPPED", "", now))

        listOf("DELIVERED", "REJECTED", "CANCELLED").forEach { closed ->
            assertFalse(isOrderStillWaiting(closed, "2026-12-31T23:59:59Z", now))
        }
    }

    @Test fun bookingAndVehicleJobActiveStatesMatchLifecycle() {
        listOf("OPEN", "OFFERED", "BOOKED", "IN_PROGRESS").forEach { assertTrue(isBookingActive(it)) }
        listOf("COMPLETED", "CANCELLED", "EXPIRED").forEach { assertFalse(isBookingActive(it)) }

        listOf("OFFERED", "BOOKED", "IN_PROGRESS").forEach { assertTrue(isVehicleJobActive(it)) }
        listOf("OPEN", "COMPLETED", "CANCELLED", "EXPIRED").forEach { assertFalse(isVehicleJobActive(it)) }
    }

    @Test fun scheduledTimestampAndOfferPartsFormatCleanly() {
        assertEquals("2025-06-15T12:00:00Z", formatBookingScheduledAt(1_749_988_800_000L))

        val json = Json.parseToJsonElement("""{"base":100,"distance":240,"night":50,"min_fare_applied":true,"tolls":"INCLUDED"}""")
        val line = parseOfferParts(
            parts = json,
            currency = "INR",
            baseLabel = { "Base $it" },
            distanceLabel = { "Distance $it" },
            nightLabel = { "Night $it" },
            minFareLabel = "Minimum fare",
            tollsExtraLabel = "Tolls extra",
            tollsIncludedLabel = "Tolls included",
        )
        assertNotNull(line)
        assertTrue(line!!.contains("Base "))
        assertTrue(line.contains("Distance "))
        assertTrue(line.contains("Night "))
        assertTrue(line.contains("Minimum fare"))
        assertTrue(line.contains("Tolls included"))

        assertNull(
            parseOfferParts(
                parts = null,
                currency = "INR",
                baseLabel = { it },
                distanceLabel = { it },
                nightLabel = { it },
                minFareLabel = "Minimum fare",
                tollsExtraLabel = "Tolls extra",
                tollsIncludedLabel = "Tolls included",
            ),
        )
    }
}
