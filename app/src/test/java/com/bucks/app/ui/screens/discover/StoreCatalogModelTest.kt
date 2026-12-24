package com.bucks.app.ui.screens.discover

import com.bucks.app.data.ItemRow
import com.bucks.app.data.MediaPhoto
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

    @Test fun photosOfFallsBackAndSizedUrlPreservesFragments() {
        val item = ItemRow(
            listingId = "L1",
            name = "Lamp",
            price = 999,
            photoUrl = "L1/fallback.jpg",
            photos = listOf(MediaPhoto("  "), MediaPhoto("https://cdn.shopify.com/s/files/1/0635/a.jpg?width=1200&v=2#main")),
        )
        assertEquals(
            listOf("https://cdn.shopify.com/s/files/1/0635/a.jpg?width=1200&v=2#main", "L1/fallback.jpg"),
            photosOf(item),
        )
        assertEquals(
            "https://cdn.shopify.com/s/files/1/0635/a.jpg?v=2&width=400#main",
            sizedUrl(photosOf(item).first(), 400, "https://x.supabase.co"),
        )
        assertEquals(
            "https://x.supabase.co/storage/v1/object/public/listing-media/L1/fallback.jpg",
            sizedUrl("L1/fallback.jpg", 400, "https://x.supabase.co"),
        )
    }
}
