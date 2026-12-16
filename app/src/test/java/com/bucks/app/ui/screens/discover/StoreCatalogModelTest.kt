package com.bucks.app.ui.screens.discover

import com.bucks.app.data.ItemRow
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Verifies StoreCatalog helper extraction of CSV/Studio metadata (brand, vendor fallback, veg, specs, tags, search blob). */
class StoreCatalogModelTest {

    @Test fun brandOfPrefersBrandAndFallsBackToVendor() {
        val withBrand = ItemRow(
            listingId = "L1", name = "Tea", price = 120,
            details = buildJsonObject { put("brand", "Brook Bond"); put("vendor", "Unilever") },
        )
        val withVendorOnly = ItemRow(
            listingId = "L1", name = "Tea", price = 120,
            details = buildJsonObject { put("vendor", "Jaipur Loom") },
        )
        assertEquals("Brook Bond", brandOf(withBrand))
        assertEquals("Jaipur Loom", brandOf(withVendorOnly))
    }

    @Test fun vegFlagParsesBooleansAndStrings() {
        assertEquals(true, vegFlag(ItemRow(listingId = "L1", name = "Rice", price = 60, details = buildJsonObject { put("veg", true) })))
        assertEquals(false, vegFlag(ItemRow(listingId = "L1", name = "Chicken", price = 250, details = buildJsonObject { put("veg", false) })))
        assertEquals(true, vegFlag(ItemRow(listingId = "L1", name = "Atta", price = 50, details = buildJsonObject { put("veg", "veg") })))
        assertNull(vegFlag(ItemRow(listingId = "L1", name = "Kurti", price = 499)))
    }

    @Test fun specsTagsAndSearchBlobExposeAllCsvAttributes() {
        val item = ItemRow(
            listingId = "L1",
            name = "Mustard Oil",
            price = 180,
            unit = "500 ml",
            details = buildJsonObject {
                put("sku", "OIL-500ML")
                put("brand", "Kachi Ghani Co")
                put("variant", "Glass Bottle")
                put("tags", "cold-pressed, wooden-ghani")
                put("specs", buildJsonObject {
                    put("Extraction", "Wooden Ghani")
                    put("Origin", "Rajasthan")
                })
            },
        )
        assertEquals(listOf("Extraction" to "Wooden Ghani", "Origin" to "Rajasthan"), specsList(item))
        assertEquals(listOf("cold-pressed", "wooden-ghani"), tagsList(item))
        val blob = productSearchBlob(item)
        listOf("Glass Bottle", "500 ml", "OIL-500ML", "Kachi Ghani Co", "cold-pressed", "Extraction", "Wooden Ghani").forEach { token ->
            assertTrue("Expected '$token' inside search blob '$blob'", blob.contains(token))
        }
    }
}
