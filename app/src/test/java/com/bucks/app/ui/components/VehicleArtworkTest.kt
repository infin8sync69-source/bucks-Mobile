package com.bucks.app.ui.components

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Studio raster asset resolution and fallback behavior for vehicle kinds. */
class VehicleArtworkTest {
    @Test fun bikeAliasesResolveToBikeAsset() {
        listOf("BIKE", "bike", " scooter ", "MOTO", "TWO_WHEELER").forEach { kind ->
            assertEquals("vehicle_bike", vehicleDrawableName(kind))
        }
    }

    @Test fun autoAliasesResolveToAutoAsset() {
        listOf("AUTO", "auto", "rickshaw", "TUK_TUK", "autorickshaw").forEach { kind ->
            assertEquals("vehicle_auto", vehicleDrawableName(kind))
        }
    }

    @Test fun cabAndCarAliasesResolveToCabAsset() {
        listOf("CAB", "car", "Sedan", "HATCHBACK", "TAXI").forEach { kind ->
            assertEquals("vehicle_cab", vehicleDrawableName(kind))
        }
    }

    @Test fun heavyOrUnknownKindsUseVectorFallback() {
        listOf("TRUCK", "CRANE", "BUS", "OTHER", "").forEach { kind ->
            assertNull(vehicleDrawableName(kind))
        }
    }
}
