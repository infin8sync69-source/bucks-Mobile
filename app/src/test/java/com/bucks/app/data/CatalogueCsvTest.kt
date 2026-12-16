package com.bucks.app.data

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Unit tests for RFC-4180 CSV parsing, Native round-trip export, Shopify import, variant grouping, and image URL validation. */
class CatalogueCsvTest {

    private fun shopListing(id: String = "listing-1") = ListingRow(
        id = id, kind = "BUSINESS", ownerId = "owner-1", title = "Asha Kirana",
        category = "Grocery", typeKey = "RETAIL_SHOP", status = "LIVE", online = true,
    )

    private fun serviceListing(id: String = "listing-svc") = ListingRow(
        id = id, kind = "SKILL", ownerId = "owner-1", title = "Ravi Plumbing",
        category = "Plumber", status = "LIVE", online = true,
    )

    @Test fun exportTemplateReParsesWithoutErrorsForBusinessAndSkill() {
        val bizListing = shopListing()
        val bizCsv = CatalogueCsv.exportTemplate(bizListing)
        assertTrue(bizCsv.startsWith("\uFEFF"))
        val bizPlan = CatalogueCsv.parse(bizCsv, bizListing, emptyList())
        assertEquals(CsvDetectedFormat.BUCKS_NATIVE, bizPlan.format)
        assertTrue("Unexpected template errors: ${bizPlan.errors}", bizPlan.errors.isEmpty())
        assertEquals(3, bizPlan.rows.size)
        // Two Mustard Oil rows share the same product_id
        val oils = bizPlan.rows.filter { it.details["product_id"]?.jsonPrimitive?.contentOrNull == "mustard-oil" }
        assertEquals(2, oils.size)

        val svcListing = serviceListing()
        val svcCsv = CatalogueCsv.exportTemplate(svcListing)
        val svcPlan = CatalogueCsv.parse(svcCsv, svcListing, emptyList())
        assertTrue("Unexpected service template errors: ${svcPlan.errors}", svcPlan.errors.isEmpty())
        assertEquals(2, svcPlan.rows.size)
        assertEquals("SERVICE", svcPlan.rows.first().kind)
    }

    @Test fun roundTripExportMatchesIdsReusesHostedPhotosAndMergesUpdates() {
        val listing = shopListing()
        val existingId = "11111111-1111-4111-8111-111111111111"
        val hostedUrl = "https://x.supabase.co/storage/v1/object/public/listing-media/listing-1/rice.jpg"
        val existing = ItemRow(
            id = existingId,
            listingId = listing.id,
            kind = "PRODUCT",
            name = "Sona Masoori Rice",
            price = 62,
            mrp = 75,
            unit = "1 kg",
            group = "Rice",
            photoUrl = hostedUrl,
            inStock = true,
            sort = 0,
            description = "Aged raw rice",
            stock = 20,
            photos = listOf(MediaPhoto(hostedUrl)),
            details = buildJsonObject {
                put("sku", "RICE-1KG")
                put("brand", "Organic Valley")
                put("veg", true)
                put("tags", "rice, organic")
                put("specs", buildJsonObject { put("Origin", "Karnataka") })
            },
        )
        val exported = CatalogueCsv.exportCatalogue(listing, listOf(existing))
        val edited = exported
            .replace(",62,", ",68,")
            .replace(",20,true,", ",0,true,")
        val plan = CatalogueCsv.parse(edited, listing, listOf(existing))
        assertTrue("Errors: ${plan.errors}", plan.errors.isEmpty())
        assertEquals(0, plan.insertCount)
        assertEquals(1, plan.updateCount)
        assertEquals(0, plan.imagesToFetchCount)
        val row = plan.rows.single()
        assertEquals(existingId, row.existingId)
        assertEquals(68, row.price)
        assertEquals(0, row.stock)
        assertFalse(row.inStock)
        assertEquals("Organic Valley", row.details["brand"]?.jsonPrimitive?.contentOrNull)
        assertEquals(true, row.details["veg"]?.jsonPrimitive?.booleanOrNull)
        assertEquals("Karnataka", row.details["specs"]?.jsonObject?.get("Origin")?.jsonPrimitive?.contentOrNull)
    }

    @Test fun nativeVariantGroupingReusesExistingServerProductId() {
        val listing = shopListing()
        val existingShirt = ItemRow(
            id = "shirt-s",
            listingId = listing.id,
            kind = "PRODUCT",
            name = "Cotton Kurti - S",
            price = 499,
            unit = "S",
            group = "Apparel",
            details = buildJsonObject {
                put("sku", "KURTI-S")
                put("product_id", "shopify:cotton-kurti")
                put("product", "Cotton Kurti")
                put("variant", "S")
            },
        )
        val csv = """
            sku,name,product_name,variant,group,price
            KURTI-M,"Cotton Kurti - M",Cotton Kurti,M,Apparel,549
        """.trimIndent()
        val plan = CatalogueCsv.parse(csv, listing, listOf(existingShirt))
        assertTrue(plan.errors.isEmpty())
        val row = plan.rows.single()
        assertEquals(false, row.isUpdate)
        assertEquals("shopify:cotton-kurti", row.details["product_id"]?.jsonPrimitive?.contentOrNull)
        assertEquals("M", row.details["variant"]?.jsonPrimitive?.contentOrNull)
    }

    @Test fun rfc4180QuotesCommasAndMultilineDescriptions() {
        val listing = shopListing()
        val csv = listOf(
            "sku,name,description,price,specs",
            "\"SKU-1\",\"Masala \"\"Special\"\" Mix\",\"Freshly ground,\nstone-milled spice blend\",140,\"Origin: Coorg | Heat: Medium\"",
        ).joinToString("\n")
        val plan = CatalogueCsv.parse(csv, listing, emptyList())
        assertTrue(plan.errors.isEmpty())
        val row = plan.rows.single()
        assertEquals("Masala \"Special\" Mix", row.name)
        assertEquals("Freshly ground,\nstone-milled spice blend", row.description)
        assertEquals("Medium", row.details["specs"]?.jsonObject?.get("Heat")?.jsonPrimitive?.contentOrNull)
    }

    @Test fun shopifyCsvParsesVariantsContinuationImagesHtmlAndGrams() {
        val listing = shopListing()
        val existingL = ItemRow(
            id = "existing-l-id",
            listingId = listing.id,
            kind = "PRODUCT",
            name = "Summer Kurti - L",
            price = 799,
            details = buildJsonObject {
                put("sku", "SK-L-BLU")
                put("product_id", "shopify:summer-kurti")
            },
        )
        val shopifyCsv = listOf(
            "Handle,Title,Body (HTML),Vendor,Product Category,Type,Tags,Published,Option1 Name,Option1 Value,Option2 Name,Option2 Value,Variant SKU,Variant Grams,Variant Inventory Qty,Variant Price,Variant Compare At Price,Image Src,Image Position,Variant Image,Status",
            "summer-kurti,Summer Kurti,\"<p>Breathable cotton.</p><ul><li>Soft wash &amp; care</li></ul>\",Jaipur Loom,Apparel,Ethnic Wear,\"cotton, summer, handmade\",TRUE,Size,M,Color,Rose,SK-M-ROS,350,12,799,999,https://example.com/a.jpg,2,https://example.com/rose.jpg,active",
            "summer-kurti,,,,,,,,,,Color,Blue,SK-L-BLU,350,0,799,999,https://example.com/b.jpg,1,,active",
            "summer-kurti,,,,,,,,,,,,,,,,,https://example.com/c.jpg,3,,",
            "brass-diya,Brass Diya,\"<p>Handcast brass lamp</p>\",Craft House,Home,,festive,FALSE,Title,Default Title,,,DIYA-01,250,5,349,,https://example.com/diya.jpg,1,,draft",
        ).joinToString("\n")

        val plan = CatalogueCsv.parse(shopifyCsv, listing, listOf(existingL))
        assertEquals(CsvDetectedFormat.SHOPIFY, plan.format)
        assertTrue("Shopify parse errors: ${plan.errors}", plan.errors.isEmpty())
        assertEquals(3, plan.rows.size)

        val rose = plan.rows[0]
        assertEquals("Summer Kurti - M / Rose", rose.name)
        assertEquals("M / Rose", rose.details["variant"]?.jsonPrimitive?.contentOrNull)
        assertEquals("shopify:summer-kurti", rose.details["product_id"]?.jsonPrimitive?.contentOrNull)
        assertEquals("Jaipur Loom", rose.details["brand"]?.jsonPrimitive?.contentOrNull)
        assertTrue(rose.description.contains("Breathable cotton."))
        assertTrue(rose.description.contains("Soft wash & care"))
        // Variant image first, then sorted Image Src (b.jpg pos 1, a.jpg pos 2, c.jpg pos 3)
        assertEquals(
            listOf(
                "https://example.com/rose.jpg",
                "https://example.com/b.jpg",
                "https://example.com/a.jpg",
                "https://example.com/c.jpg",
            ),
            rose.imageSources,
        )

        val blue = plan.rows[1]
        assertEquals(true, blue.isUpdate)
        assertEquals("existing-l-id", blue.existingId)
        assertFalse(blue.inStock)

        val diya = plan.rows[2]
        assertEquals("250 g", diya.unit)
        assertFalse(diya.inStock) // draft status
        assertEquals(5, plan.imagesToFetchCount)
    }

    @Test fun rejectsDriveFoldersBase64HttpAndLowMrp() {
        val listing = shopListing()
        val csv = """
            sku,name,price,mrp,image_urls
            S1,Low Mrp Item,100,90,
            S2,Folder Item,100,120,https://drive.google.com/drive/folders/1AbCdEfGh
            S3,Base64 Item,100,120,"data:image/png;base64,iVBORw0KGgo="
            S4,Http Item,100,120,http://example.com/a.jpg
            S5,Good Drive Item,100,120,https://drive.google.com/file/d/1XyZ_99AbC/view?usp=sharing
        """.trimIndent()
        val plan = CatalogueCsv.parse(csv, listing, emptyList())
        assertEquals(3, plan.errors.size)
        assertTrue(plan.errors.any { it.rowNumber == 2 && it.message.contains("MRP", ignoreCase = true) })
        assertTrue(plan.errors.any { it.rowNumber == 3 && it.message.contains("folder", ignoreCase = true) })
        assertTrue(plan.errors.any { it.rowNumber == 4 && it.message.contains("Base64", ignoreCase = true) })
        assertEquals(1, plan.warnings.size)
        assertEquals(2, plan.rows.size)
        assertEquals(listOf("S4", "S5"), plan.rows.map { it.details["sku"]?.jsonPrimitive?.contentOrNull })
        assertEquals(1, plan.imagesToFetchCount)
    }

    @Test fun shortFileUpdatesPricesAndKeepsEverythingElse() {
        val listing = shopListing()
        val hostedUrl = "https://x.supabase.co/storage/v1/object/public/listing-media/listing-1/rice.jpg"
        val existing = ItemRow(
            id = "22222222-2222-4222-8222-222222222222", listingId = listing.id, kind = "PRODUCT", name = "Sona Masoori Rice",
            price = 62, mrp = 75, unit = "1 kg", group = "Rice", photoUrl = hostedUrl, inStock = true, sort = 4,
            description = "Aged raw rice", stock = 20, photos = listOf(MediaPhoto(hostedUrl)),
            details = buildJsonObject { put("sku", "RICE-1KG"); put("brand", "Organic Valley"); put("tags", "rice") },
        )
        // Only sku, name and price: a price update must not wipe photos, description, unit, group, stock, sort or brand.
        val plan = CatalogueCsv.parse("sku,name,price\r\nRICE-1KG,Sona Masoori Rice,70\r\n", listing, listOf(existing))
        assertTrue(plan.errors.toString(), plan.errors.isEmpty())
        val row = plan.rows.single()
        assertEquals(existing.id, row.existingId)
        assertEquals(70, row.price)
        assertEquals(75, row.mrp)
        assertEquals("1 kg", row.unit); assertEquals("Rice", row.group); assertEquals("Aged raw rice", row.description)
        assertEquals(20, row.stock); assertEquals(4, row.sort); assertTrue(row.inStock)
        assertEquals(listOf(hostedUrl), row.imageSources)
        assertEquals(0, plan.imagesToFetchCount)
        assertEquals("Organic Valley", row.details["brand"]?.jsonPrimitive?.contentOrNull)
        assertEquals("RICE-1KG", row.details["sku"]?.jsonPrimitive?.contentOrNull)

        // A new price above the saved MRP clears the MRP (with a warning) instead of failing the row on the server.
        val pricier = CatalogueCsv.parse("sku,name,price\nRICE-1KG,Sona Masoori Rice,90\n", listing, listOf(existing))
        assertEquals(null, pricier.rows.single().mrp)
        assertTrue(pricier.warnings.any { it.message.contains("MRP") })

        // A present column still sets the value, blank included (a full export edited and imported again).
        val cleared = CatalogueCsv.parse("sku,name,price,description,image_urls\nRICE-1KG,Sona Masoori Rice,70,,\n", listing, listOf(existing))
        assertEquals("", cleared.rows.single().description)
        assertEquals(listOf(hostedUrl), cleared.rows.single().imageSources)   // a blank image cell keeps the photos
    }
}
