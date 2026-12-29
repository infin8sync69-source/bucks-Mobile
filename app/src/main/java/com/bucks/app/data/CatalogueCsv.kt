package com.bucks.app.data

import com.bucks.app.ui.PageTypes
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import java.util.Locale
import java.util.UUID
import kotlin.math.roundToInt

/** Row issue surfaced during CSV dry-run validation. */
data class CsvIssue(val rowNumber: Int, val itemName: String, val message: String)

/** Validated row ready for image ingestion and bulk_upsert_items RPC. */
data class CsvPlannedRow(
    val rowNumber: Int,
    val existingId: String?,
    val isUpdate: Boolean,
    val kind: String,
    val name: String,
    val price: Int,
    val mrp: Int?,
    val unit: String,
    val group: String,
    val description: String,
    val stock: Int?,
    val inStock: Boolean,
    val sort: Int,
    val imageSources: List<String>,
    val details: JsonObject,
) {
    fun toRpcJson(resolvedPhotos: List<MediaPhoto>): JsonObject = buildJsonObject {
        existingId?.let { put("id", it) }
        put("kind", kind)
        put("name", name)
        put("price", price)
        mrp?.let { put("mrp", it) }
        put("unit", unit)
        put("group", group)
        put("description", description)
        stock?.let { put("stock", it) }
        put("in_stock", inStock)
        put("sort", sort)
        put("photos", buildJsonArray {
            resolvedPhotos.take(8).forEach { ph ->
                add(buildJsonObject {
                    put("url", ph.url)
                    if (ph.caption.isNotBlank()) put("caption", ph.caption)
                })
            }
        })
        put("details", details)
    }
}

enum class CsvDetectedFormat { BUCKS_NATIVE, SHOPIFY }

data class CsvImportPlan(
    val format: CsvDetectedFormat,
    val rows: List<CsvPlannedRow>,
    val errors: List<CsvIssue>,
    val warnings: List<CsvIssue>,
    val imagesToFetchCount: Int,
) {
    val insertCount get() = rows.count { !it.isUpdate }
    val updateCount get() = rows.count { it.isUpdate }
}

/**
 * Pure RFC-4180 CSV parser/exporter supporting Bucks Native CSV (including full round-trip export edits)
 * and direct Shopify Product CSV exports. Mirrors ios/Sources/BucksCore/CatalogueCsv.swift.
 */
object CatalogueCsv {
    private val NATIVE_HEADERS = listOf(
        "id", "sku", "kind", "name", "product_name", "variant", "product_id",
        "brand", "group", "unit", "description", "price", "mrp", "stock",
        "in_stock", "veg", "tags", "specs", "image_urls", "sort",
    )


    fun allowedKindsFor(listing: ListingRow): List<String> {
        val k = PageTypes.catalogue(listing).kinds
        return k.ifEmpty { listOf("PRODUCT") }
    }

    /** Generates a clean UTF-8 BOM CSV template with 2 illustrative sample rows. */
    fun exportTemplate(listing: ListingRow): String {
        val defaultKind = allowedKindsFor(listing).firstOrNull() ?: "PRODUCT"
        val samples = if (defaultKind == "SERVICE") {
            listOf(
                listOf("", "SVC-001", "SERVICE", "Tap repair", "", "", "", "", "Repairs", "per visit", "Full washer replacement and leak check", "300", "", "", "true", "", "plumbing,repair", "Takes: 45 mins | Pricing: FIXED", "", "0"),
                listOf("", "SVC-002", "SERVICE", "Bathroom deep clean", "", "", "", "", "Cleaning", "per visit", "Floor, tiles, fixtures and glass scrubbing", "899", "", "", "true", "", "cleaning,deep clean", "Takes: 2 hours | Pricing: FIXED", "", "1"),
            )
        } else {
            listOf(
                listOf("", "RICE-1KG", defaultKind, "Sona Masoori Rice", "", "", "", "Organic Valley", "Rice & Grains", "1 kg", "Aged Karnataka raw rice, low starch", "65", "75", "25", "true", "true", "rice,staple,organic", "Origin: Karnataka | Shelf life: 12 months", "https://drive.google.com/file/d/YOUR_FILE_ID/view", "0"),
                listOf("", "OIL-500ML", defaultKind, "Cold-Pressed Mustard Oil - 500 ml", "Cold-Pressed Mustard Oil", "500 ml", "mustard-oil", "Kachi Ghani Co", "Cooking Oils", "500 ml", "Wood-pressed yellow mustard oil in glass bottle", "180", "210", "15", "true", "true", "oil,cold-pressed", "Extraction: Wooden Ghani", "", "1"),
                listOf("", "OIL-1L", defaultKind, "Cold-Pressed Mustard Oil - 1 L", "Cold-Pressed Mustard Oil", "1 L", "mustard-oil", "Kachi Ghani Co", "Cooking Oils", "1 L", "Wood-pressed yellow mustard oil in glass bottle", "340", "395", "10", "true", "true", "oil,cold-pressed", "Extraction: Wooden Ghani", "", "2"),
            )
        }
        return serializeCsv(listOf(NATIVE_HEADERS) + samples)
    }

    /** Exports every live/existing ItemRow of a listing into the editable Native CSV format (with existing listing-media URLs). */
    fun exportCatalogue(listing: ListingRow, items: List<ItemRow>): String {
        if (items.isEmpty()) return exportTemplate(listing)
        val rows = items.sortedWith(compareBy({ it.sort }, { it.name.lowercase() })).mapIndexed { idx, i ->
            val d = i.details
            val brand = (d["brand"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
                ?: (d["vendor"] as? JsonPrimitive)?.contentOrNull.orEmpty()
            val vegStr = when {
                (d["veg"] as? JsonPrimitive)?.booleanOrNull == true -> "true"
                (d["veg"] as? JsonPrimitive)?.booleanOrNull == false -> "false"
                (d["veg"] as? JsonPrimitive)?.contentOrNull?.equals("true", true) == true -> "true"
                (d["veg"] as? JsonPrimitive)?.contentOrNull?.equals("false", true) == true -> "false"
                else -> ""
            }
            val tags = when (val t = d["tags"]) {
                is JsonArray -> t.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.joinToString(", ")
                is JsonPrimitive -> t.contentOrNull.orEmpty()
                else -> ""
            }
            val specs = (d["specs"] as? JsonObject)?.entries?.sortedBy { it.key }?.mapNotNull { (k, v) ->
                val txt = (v as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                "$k: $txt"
            }?.joinToString(" | ").orEmpty()
            val imgs = i.photos.map { it.url }.ifEmpty { listOfNotNull(i.photoUrl?.takeIf { it.isNotBlank() }) }.joinToString(" | ")
            listOf(
                i.id.orEmpty(),
                (d["sku"] as? JsonPrimitive)?.contentOrNull.orEmpty(),
                i.kind,
                i.name,
                (d["product"] as? JsonPrimitive)?.contentOrNull.orEmpty(),
                (d["variant"] as? JsonPrimitive)?.contentOrNull.orEmpty(),
                (d["product_id"] as? JsonPrimitive)?.contentOrNull.orEmpty(),
                brand,
                i.group,
                i.unit,
                i.description,
                i.price.toString(),
                i.mrp?.toString().orEmpty(),
                i.stock?.toString().orEmpty(),
                i.inStock.toString(),
                vegStr,
                tags,
                specs,
                imgs,
                if (i.sort > 0 || idx == 0) i.sort.toString() else idx.toString(),
            )
        }
        return serializeCsv(listOf(NATIVE_HEADERS) + rows)
    }

    /** Parses & validates either Bucks Native CSV or Shopify Product CSV export. */
    fun parse(rawText: String, listing: ListingRow, existingItems: List<ItemRow>): CsvImportPlan {
        val records = parseRfc4180(rawText)
        if (records.size < 2) {
            return CsvImportPlan(
                CsvDetectedFormat.BUCKS_NATIVE,
                emptyList(),
                listOf(CsvIssue(1, "File", "CSV needs a header row and at least one product row.")),
                emptyList(),
                0,
            )
        }
        val headers = records.first().cells.map { normHeader(it) }
        val isShopify = "handle" in headers && "title" in headers && ("variantprice" in headers || "option1value" in headers)
        val allowedKinds = allowedKindsFor(listing)
        val existingById = existingItems.mapNotNull { i -> i.id?.let { it.lowercase() to i } }.toMap()
        val existingBySku = existingItems.groupBy { (it.details["sku"] as? JsonPrimitive)?.contentOrNull?.trim()?.lowercase().orEmpty() }
            .filterKeys { it.isNotEmpty() }

        val plan = if (isShopify) {
            parseShopify(records, listing, allowedKinds, existingById, existingBySku)
        } else {
            parseNative(records, listing, allowedKinds, existingById, existingBySku)
        }
        val toFetch = plan.rows.flatMap { it.imageSources }.distinct()
            .count { !isAlreadyHostedUrl(it, listing.id) }
        return plan.copy(imagesToFetchCount = toFetch)
    }

    private fun parseNative(
        records: List<CsvRecord>,
        listing: ListingRow,
        allowedKinds: List<String>,
        existingById: Map<String, ItemRow>,
        existingBySku: Map<String, List<ItemRow>>,
    ): CsvImportPlan {
        val header = records.first().cells.map { normHeader(it) }
        fun idx(vararg aliases: String): Int = aliases.firstNotNullOfOrNull { a -> header.indexOf(a).takeIf { it >= 0 } } ?: -1

        val cId = idx("id", "itemid")
        val cSku = idx("sku", "variantsku", "itemcode")
        val cKind = idx("kind", "itemkind")
        val cName = idx("name", "itemname", "title", "producttitle")
        val cProductName = idx("productname", "product", "parentname")
        val cVariant = idx("variant", "option", "optionvalue")
        val cProductId = idx("productid", "productkey", "handle")
        val cBrand = idx("brand", "vendor", "manufacturer")
        val cGroup = idx("group", "groupname", "category", "aisle", "collection", "section")
        val cUnit = idx("unit", "packsize", "size")
        val cDesc = idx("description", "about", "bodyhtml")
        val cPrice = idx("price", "sellingprice", "variantprice")
        val cMrp = idx("mrp", "compareatprice", "variantcompareatprice")
        val cStock = idx("stock", "qty", "quantity", "inventoryqty")
        val cInStock = idx("instock", "available")
        val cVeg = idx("veg", "dietary")
        val cTags = idx("tags", "keywords")
        val cSpecs = idx("specs", "specifications", "highlights")
        val cImages = idx("imageurls", "imageurl", "images", "photos", "photourl", "image", "imagesrc")
        val cSort = idx("sort", "order", "position")
        val cPricing = idx("pricing", "servicepricing")
        val cDuration = idx("duration", "takesabout")

        if (cName < 0 || cPrice < 0) {
            return CsvImportPlan(
                CsvDetectedFormat.BUCKS_NATIVE, emptyList(),
                listOf(CsvIssue(1, "Header", "Missing required columns: 'name' and 'price' (or Shopify Handle/Title/Variant Price).")),
                emptyList(), 0,
            )
        }

        val errors = mutableListOf<CsvIssue>()
        val warnings = mutableListOf<CsvIssue>()
        val out = mutableListOf<CsvPlannedRow>()

        // Pass 1: track multi-variant rows referencing a shared product_name without explicit product_id
        val rowData = records.drop(1)
        val groupProductCounts = mutableMapOf<String, Int>()
        rowData.forEach { r ->
            fun v(i: Int) = if (i in r.cells.indices) r.cells[i].trim() else ""
            val pname = v(cProductName)
            val variant = v(cVariant)
            if (pname.isNotEmpty() && variant.isNotEmpty()) {
                val gk = "${v(cGroup).lowercase()}|${pname.lowercase()}"
                groupProductCounts[gk] = (groupProductCounts[gk] ?: 0) + 1
            }
        }

        val seenIds = mutableSetOf<String>()
        val seenSkus = mutableSetOf<String>()
        val existingProductIds = buildMap {
            existingById.values.forEach { item ->
                val pid = (item.details["product_id"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
                val pname = (item.details["product"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
                if (pid.isNotBlank() && pname.isNotBlank()) {
                    put("${item.group.trim().lowercase()}|${pname.lowercase()}", pid)
                }
            }
        }

        rowData.forEachIndexed { offset, rec ->
            fun v(i: Int) = if (i in rec.cells.indices) rec.cells[i].trim() else ""
            val rowNo = rec.lineNumber
            val nameRaw = v(cName)
            val kind = v(cKind).uppercase().ifBlank { allowedKinds.first() }
            if (kind !in allowedKinds) {
                errors += CsvIssue(rowNo, nameRaw.ifBlank { "Row $rowNo" }, "Item kind '$kind' is not allowed on this page (allowed: ${allowedKinds.joinToString()}).")
                return@forEachIndexed
            }
            val name = nameRaw.take(80)
            if (name.isBlank()) {
                errors += CsvIssue(rowNo, "Row $rowNo", "Product name cannot be empty.")
                return@forEachIndexed
            }
            if (nameRaw.length > 80) warnings += CsvIssue(rowNo, name, "Name truncated to 80 characters.")

            val pricing = v(cPricing).uppercase().ifBlank { "FIXED" }
            val priceStr = v(cPrice)
            val price = parseWholeRupees(priceStr)
            val finalPrice = when {
                price != null -> price
                priceStr.isBlank() && ((kind == "PROGRAM" || kind == "EVENT") || (kind == "SERVICE" && pricing == "QUOTE")) -> 0
                else -> {
                    errors += CsvIssue(rowNo, name, "Valid integer price is required (got '${priceStr.ifBlank { "empty" }}').")
                    return@forEachIndexed
                }
            }
            if (priceStr.contains('.')) warnings += CsvIssue(rowNo, name, "Decimal price '$priceStr' rounded to ₹$finalPrice.")

            val mrpStr = v(cMrp)
            val mrp = if (mrpStr.isBlank()) null else parseWholeRupees(mrpStr).also { m ->
                if (m == null) {
                    errors += CsvIssue(rowNo, name, "Invalid MRP '$mrpStr'.")
                    return@forEachIndexed
                }
                if (m < finalPrice) {
                    errors += CsvIssue(rowNo, name, "MRP (₹$m) cannot be less than price (₹$finalPrice).")
                    return@forEachIndexed
                }
            }

            val stockStr = v(cStock)
            val stock = if (stockStr.isBlank()) null else stockStr.toDoubleOrNull()?.roundToInt()?.takeIf { it >= 0 }.also { s ->
                if (s == null) {
                    errors += CsvIssue(rowNo, name, "Stock must be 0 or greater (got '$stockStr').")
                    return@forEachIndexed
                }
            }
            var inStock = parseBool(v(cInStock)) ?: true
            if (stock == 0 && inStock) {
                inStock = false
                warnings += CsvIssue(rowNo, name, "Stock is 0, marked out of stock.")
            }

            val rawId = v(cId)
            val rawSku = v(cSku).take(40)
            var resolvedExisting: ItemRow? = null
            if (rawId.isNotBlank()) {
                val parsedUuid = runCatching { UUID.fromString(rawId).toString().lowercase() }.getOrNull()
                if (parsedUuid == null) {
                    errors += CsvIssue(rowNo, name, "Invalid item UUID '$rawId' in id column.")
                    return@forEachIndexed
                }
                if (!seenIds.add(parsedUuid)) {
                    errors += CsvIssue(rowNo, name, "Duplicate id '$rawId' in CSV.")
                    return@forEachIndexed
                }
                resolvedExisting = existingById[parsedUuid]
                if (resolvedExisting == null) {
                    errors += CsvIssue(rowNo, name, "Item id '$rawId' was not found on this listing.")
                    return@forEachIndexed
                }
            } else if (rawSku.isNotBlank()) {
                val skuKey = rawSku.lowercase()
                if (!seenSkus.add(skuKey)) {
                    errors += CsvIssue(rowNo, name, "Duplicate SKU '$rawSku' inside this CSV.")
                    return@forEachIndexed
                }
                val matches = existingBySku[skuKey].orEmpty()
                if (matches.size > 1) {
                    errors += CsvIssue(rowNo, name, "Multiple existing items share SKU '$rawSku'; fill 'id' to update safely.")
                    return@forEachIndexed
                }
                resolvedExisting = matches.firstOrNull()
            }

            val brand = v(cBrand).take(40)
            val group = v(cGroup).take(40)
            val unit = v(cUnit).take(30)
            val desc = cleanCsvDescription(v(cDesc))
            val productName = v(cProductName).take(80)
            val variant = v(cVariant).take(30)
            var productId = v(cProductId)
            if (productId.isBlank() && productName.isNotBlank() && variant.isNotBlank()) {
                val gk = "${group.lowercase()}|${productName.lowercase()}"
                if ((groupProductCounts[gk] ?: 0) >= 1) {
                    productId = resolvedExisting?.details?.get("product_id")?.let { (it as? JsonPrimitive)?.contentOrNull }
                        ?: existingProductIds[gk]
                        ?: "grp-${UUID.nameUUIDFromBytes(gk.toByteArray()).toString().take(12)}"
                }
            }
            val vegBool = parseBool(v(cVeg))
            val tags = v(cTags).take(160)
            val specsMap = parseSpecsCell(v(cSpecs))
            val duration = v(cDuration).take(40)
            val sort = v(cSort).toIntOrNull() ?: offset

            val rawImgParts = splitImageCell(v(cImages))
            val errBefore = errors.size
            val normalizedImgs = resolveImageCellList(rawImgParts, rowNo, name, errors, warnings)
            if (errors.size > errBefore) return@forEachIndexed

            val details = buildJsonObject {
                if (kind == "PRODUCT") {
                    if (productId.isNotBlank()) {
                        put("product_id", productId)
                        put("product", productName.ifBlank { name })
                    }
                    if (variant.isNotBlank()) put("variant", variant)
                    if (brand.isNotBlank()) put("brand", brand)
                    if (rawSku.isNotBlank()) put("sku", rawSku)
                    if (vegBool != null) put("veg", vegBool)
                    if (tags.isNotBlank()) put("tags", tags)
                    if (specsMap.isNotEmpty()) put("specs", buildJsonObject { specsMap.forEach { (k, vl) -> put(k, vl) } })
                } else if (kind == "SERVICE") {
                    put("pricing", pricing)
                    if (duration.isNotBlank()) put("duration", duration)
                }
            }

            // Updating an existing item: a column the file doesn't have keeps the item's current value, and a blank image cell keeps
            // its photos (photos are removed in the app). So a short file, say sku,name,price, changes prices without wiping photos,
            // descriptions or stock; a full export edited and imported again still sets every column it has.
            val ex = resolvedExisting
            fun has(c: Int) = c >= 0
            val finalKind = if (ex != null && !has(cKind) && ex.kind in allowedKinds) ex.kind else kind
            val finalStock = if (ex != null && !has(cStock)) ex.stock else stock
            val finalInStock = (if (ex != null && !has(cInStock)) ex.inStock else inStock).let { if (finalStock == 0) false else it }
            val finalMrp = if (ex != null && !has(cMrp)) ex.mrp?.takeIf { it >= finalPrice }.also { kept ->
                if (kept == null && ex.mrp != null) warnings += CsvIssue(rowNo, name, "Saved MRP (₹${ex.mrp}) is below the new price, so it was cleared.")
            } else mrp
            val finalImages = if (ex != null && normalizedImgs.isEmpty()) keptPhotoUrls(ex) else normalizedImgs
            val columnKeys = buildSet {
                if (has(cProductId) || has(cProductName)) { add("product_id"); add("product") }
                if (has(cVariant)) add("variant"); if (has(cSku)) add("sku"); if (has(cBrand)) add("brand"); if (has(cVeg)) add("veg")
                if (has(cTags)) add("tags"); if (has(cSpecs)) add("specs"); if (has(cPricing)) add("pricing"); if (has(cDuration)) add("duration")
            }
            val finalDetails = if (ex == null) details
                else JsonObject(ex.details.filterKeys { it !in columnKeys } + (if (finalKind == kind) details.filterKeys { it in columnKeys } else emptyMap()))

            out += CsvPlannedRow(
                rowNumber = rowNo,
                existingId = ex?.id,
                isUpdate = ex != null,
                kind = finalKind,
                name = name,
                price = finalPrice,
                mrp = finalMrp,
                unit = if (ex != null && !has(cUnit)) ex.unit else unit,
                group = if (ex != null && !has(cGroup)) ex.group else group,
                description = if (ex != null && !has(cDesc)) ex.description else desc,
                stock = finalStock,
                inStock = finalInStock,
                sort = if (ex != null && !has(cSort)) ex.sort else sort,
                imageSources = finalImages,
                details = finalDetails,
            )
        }
        return CsvImportPlan(CsvDetectedFormat.BUCKS_NATIVE, out, errors, warnings, 0)
    }

    private fun parseShopify(
        records: List<CsvRecord>,
        listing: ListingRow,
        allowedKinds: List<String>,
        existingById: Map<String, ItemRow>,
        existingBySku: Map<String, List<ItemRow>>,
    ): CsvImportPlan {
        if ("PRODUCT" !in allowedKinds) {
            return CsvImportPlan(
                CsvDetectedFormat.SHOPIFY, emptyList(),
                listOf(CsvIssue(1, "Header", "This listing does not sell products, so a Shopify product CSV cannot be imported.")),
                emptyList(), 0,
            )
        }
        val header = records.first().cells.map { normHeader(it) }
        fun idx(vararg aliases: String): Int = aliases.firstNotNullOfOrNull { a -> header.indexOf(a).takeIf { it >= 0 } } ?: -1

        val cHandle = idx("handle", "urlhandle")
        val cTitle = idx("title")
        val cBody = idx("bodyhtml", "body", "description")
        val cVendor = idx("vendor", "brand")
        val cType = idx("type", "producttype", "productcategory", "category")
        val cTags = idx("tags")
        val cPublished = idx("published")
        val cStatus = idx("status")
        val cOpt1Val = idx("option1value")
        val cOpt2Val = idx("option2value")
        val cOpt3Val = idx("option3value")
        val cSku = idx("variantsku", "sku")
        val cGrams = idx("variantgrams")
        val cQty = idx("variantinventoryqty", "inventoryqty")
        val cTracker = idx("variantinventorytracker")
        val cPrice = idx("variantprice", "price")
        val cCompare = idx("variantcompareatprice", "compareatprice")
        val cImgSrc = idx("imagesrc", "productimageurl")
        val cImgPos = idx("imageposition")
        val cVarImg = idx("variantimage")

        val byHandle = linkedMapOf<String, MutableList<CsvRecord>>()
        val errors = mutableListOf<CsvIssue>()
        val warnings = mutableListOf<CsvIssue>()

        records.drop(1).forEach { rec ->
            val h = if (cHandle in rec.cells.indices) rec.cells[cHandle].trim().lowercase() else ""
            if (h.isBlank()) {
                errors += CsvIssue(rec.lineNumber, "Row ${rec.lineNumber}", "Shopify CSV row is missing Handle.")
                return@forEach
            }
            byHandle.getOrPut(h) { mutableListOf() }.add(rec)
        }

        val out = mutableListOf<CsvPlannedRow>()
        val seenSkus = mutableSetOf<String>()
        var sortCounter = 0

        byHandle.forEach { (handle, groupRows) ->
            fun cell(r: CsvRecord, i: Int) = if (i in r.cells.indices) r.cells[i].trim() else ""
            val head = groupRows.first()
            val title = cell(head, cTitle).take(80)
            if (title.isBlank()) {
                errors += CsvIssue(head.lineNumber, handle, "First row for Shopify handle '$handle' must have Title.")
                return@forEach
            }
            val statusRaw = cell(head, cStatus).lowercase()
            if (statusRaw == "archived") {
                warnings += CsvIssue(head.lineNumber, title, "Skipped archived Shopify product '$title'.")
                return@forEach
            }
            val published = parseBool(cell(head, cPublished))
            val productInStockDefault = when {
                statusRaw == "draft" -> false
                published == false -> false
                else -> true
            }
            val vendor = cell(head, cVendor).take(40)
            val category = cell(head, cType).substringAfterLast('>').trim().take(40)
            val desc = cleanCsvDescription(cell(head, cBody))
            val tags = cell(head, cTags).take(160)

            // Collect gallery images attached to Handle across main & continuation rows, ordered by Image Position
            val sharedGallery = groupRows.mapNotNull { r ->
                val img = cell(r, cImgSrc)
                if (img.isBlank()) null else (cell(r, cImgPos).toIntOrNull() ?: Int.MAX_VALUE) to img
            }.sortedBy { it.first }.map { it.second }.distinct()

            val variantRows = groupRows.filter { r ->
                cell(r, cPrice).isNotBlank() ||
                    listOf(cOpt1Val, cOpt2Val, cOpt3Val).any { cell(r, it).isNotBlank() && !cell(r, it).equals("Default Title", true) }
            }.ifEmpty { listOf(head) }

            val isMulti = variantRows.size > 1
            val productId = "shopify:$handle"

            variantRows.forEach { r ->
                val opts = listOf(cOpt1Val, cOpt2Val, cOpt3Val)
                    .map { cell(r, it) }
                    .filter { it.isNotBlank() && !it.equals("Default Title", true) }
                val variantLabel = opts.joinToString(" / ").take(30)
                val fullName = (if (variantLabel.isNotBlank() && isMulti) "$title - $variantLabel" else title).take(80)

                val pStr = cell(r, cPrice)
                val price = parseWholeRupees(pStr)
                if (price == null) {
                    errors += CsvIssue(r.lineNumber, fullName, "Invalid or empty Variant Price '$pStr'.")
                    return@forEach
                }
                if (pStr.contains('.') && !pStr.endsWith(".00") && !pStr.endsWith(".0")) {
                    warnings += CsvIssue(r.lineNumber, fullName, "Decimal Variant Price '$pStr' rounded to ₹$price.")
                }

                val cStr = cell(r, cCompare)
                val mrp = if (cStr.isBlank()) null else parseWholeRupees(cStr).also { m ->
                    if (m != null && m < price) {
                        errors += CsvIssue(r.lineNumber, fullName, "Variant Compare At Price (₹$m) is below price (₹$price).")
                        return@forEach
                    }
                }

                val sku = cell(r, cSku).take(40)
                var existing: ItemRow? = null
                if (sku.isNotBlank()) {
                    if (!seenSkus.add(sku.lowercase())) {
                        errors += CsvIssue(r.lineNumber, fullName, "Duplicate Variant SKU '$sku' inside CSV.")
                        return@forEach
                    }
                    val matches = existingBySku[sku.lowercase()].orEmpty()
                    if (matches.size > 1) {
                        errors += CsvIssue(r.lineNumber, fullName, "Multiple existing items match SKU '$sku'.")
                        return@forEach
                    }
                    existing = matches.firstOrNull()
                } else if (!isMulti) {
                    existing = existingById.values.firstOrNull { (it.details["product_id"] as? JsonPrimitive)?.contentOrNull == productId }
                }

                val tracker = cell(r, cTracker)
                val qtyStr = cell(r, cQty)
                val stock = if (qtyStr.isNotBlank() && (tracker.isNotBlank() || qtyStr.toDoubleOrNull()?.roundToInt() != null)) {
                    qtyStr.toDoubleOrNull()?.roundToInt()?.coerceAtLeast(0)
                } else null
                var rowInStock = productInStockDefault
                if (stock == 0) rowInStock = false

                val grams = cell(r, cGrams).toDoubleOrNull()?.roundToInt()
                val unit = when {
                    grams != null && grams >= 1000 && grams % 1000 == 0 -> "${grams / 1000} kg"
                    grams != null && grams > 0 -> "$grams g"
                    else -> ""
                }

                val rowImages = buildList {
                    cell(r, cVarImg).takeIf { it.isNotBlank() }?.let(::add)
                    addAll(sharedGallery)
                }.distinct()
                val errBefore = errors.size
                val normalizedImgs = resolveImageCellList(rowImages, r.lineNumber, fullName, errors, warnings)
                if (errors.size > errBefore) return@forEach

                val details = buildJsonObject {
                    put("product_id", productId)
                    put("product", title)
                    if (variantLabel.isNotBlank()) put("variant", variantLabel)
                    if (vendor.isNotBlank()) {
                        put("brand", vendor)
                        put("vendor", vendor)
                    }
                    if (sku.isNotBlank()) put("sku", sku)
                    if (tags.isNotBlank()) put("tags", tags)
                }

                out += CsvPlannedRow(
                    rowNumber = r.lineNumber,
                    existingId = existing?.id,
                    isUpdate = existing != null,
                    kind = "PRODUCT",
                    name = fullName,
                    price = price,
                    mrp = mrp,
                    unit = unit.take(30),
                    group = category,
                    description = desc,
                    stock = stock,
                    inStock = rowInStock,
                    sort = sortCounter++,
                    // A blank image on an existing item keeps its photos, as in the native format.
                    imageSources = if (existing != null && normalizedImgs.isEmpty()) keptPhotoUrls(existing) else normalizedImgs,
                    details = details,
                )
            }
        }
        return CsvImportPlan(CsvDetectedFormat.SHOPIFY, out, errors, warnings, 0)
    }

    /** An existing item's photos, already in this listing's storage, for a row that leaves them unchanged. */
    private fun keptPhotoUrls(item: ItemRow): List<String> =
        item.photos.map { it.url }.ifEmpty { listOfNotNull(item.photoUrl?.takeIf { it.isNotBlank() }) }.take(8)

    /**
     * True when the URL already points into this listing's storage folder, the only place the server accepts item photos from
     * (media_urls_ok). Anything else, Shopify's CDN included, is downloaded and stored there first.
     */
    fun isAlreadyHostedUrl(url: String, listingId: String): Boolean {
        val clean = url.trim()
        return clean.contains("/storage/v1/object/public/listing-media/$listingId/") &&
            !clean.substringAfter("/storage/v1/object/public/listing-media/$listingId/").contains('/')
    }

    /** Resolves Google Drive/Dropbox links and separates valid HTTPS image candidates from malformed URLs. */
    private fun resolveImageCellList(
        rawUrls: List<String>,
        rowNo: Int,
        itemName: String,
        errors: MutableList<CsvIssue>,
        warnings: MutableList<CsvIssue>,
    ): List<String> {
        val out = mutableListOf<String>()
        rawUrls.forEach { raw ->
            val u = raw.trim()
            if (u.isBlank()) return@forEach
            if (u.startsWith("data:image/", ignoreCase = true)) {
                errors += CsvIssue(rowNo, itemName, "Inline Base64 image data is not supported; use an image URL or Google Drive link.")
                return@forEach
            }
            if (u.contains("drive.google.com/drive/folders/", ignoreCase = true)) {
                errors += CsvIssue(rowNo, itemName, "Google Drive folder links cannot be fetched; paste individual image file links.")
                return@forEach
            }
            if (u.startsWith("http://", ignoreCase = true)) {
                warnings += CsvIssue(rowNo, itemName, "Skipped insecure http:// image link '$u' (https:// required).")
                return@forEach
            }
            if (!u.startsWith("https://", ignoreCase = true)) {
                errors += CsvIssue(rowNo, itemName, "Invalid image URL '$u' (must start with https://).")
                return@forEach
            }
            out += u
        }
        if (out.size > 8) {
            warnings += CsvIssue(rowNo, itemName, "More than 8 images provided; keeping the first 8.")
        }
        return out.distinct().take(8)
    }

    internal fun splitImageCell(cell: String): List<String> {
        if (cell.isBlank()) return emptyList()
        // Inline image data contains ';' and ',' itself: keep it whole so it gets one clear error, not two.
        if (cell.trim().startsWith("data:", ignoreCase = true)) return listOf(cell.trim())
        return cell
            .replace(Regex(",(?=https?://)", RegexOption.IGNORE_CASE), "|")
            .split('|', ';', '\n', '\r')
            .map { it.trim() }
            .filter { it.isNotBlank() }
    }

    /** Strips HTML markup from Shopify Body (HTML) into readable multiline text capped at 1000 chars. */
    internal fun cleanCsvDescription(raw: String): String {
        if (raw.isBlank()) return ""
        val withBreaks = raw
            .replace(Regex("(?i)<br\\s*/?>"), "\n")
            .replace(Regex("(?i)</(p|div|h[1-6]|tr)>"), "\n\n")
            .replace(Regex("(?i)<li[^>]*>"), "\n• ")
            .replace(Regex("<[^>]+>"), "")
        val decoded = withBreaks
            .replace("&nbsp;", " ")
            .replace("&amp;", "&")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace("&#39;", "'")
            .replace("&apos;", "'")
            .replace("&#8377;", "₹")
        return decoded
            .replace(Regex("[ \t]+\\n"), "\n")
            .replace(Regex("\\n{3,}"), "\n\n")
            .trim()
            .take(1000)
    }

    internal fun parseSpecsCell(raw: String): Map<String, String> {
        val t = raw.trim()
        if (t.isBlank()) return emptyMap()
        if (t.startsWith("{")) {
            val obj = runCatching { kotlinx.serialization.json.Json.parseToJsonElement(t) as? JsonObject }.getOrNull()
            if (obj != null) {
                return obj.entries.mapNotNull { (k, v) ->
                    val valStr = (v as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                    k.trim().take(40) to valStr.take(120)
                }.toMap()
            }
        }
        val out = linkedMapOf<String, String>()
        t.split('|', ';', '\n', '\r').forEach { part ->
            val colon = part.indexOf(':')
            if (colon > 0) {
                val k = part.substring(0, colon).trim().take(40)
                val v = part.substring(colon + 1).trim().take(120)
                if (k.isNotBlank() && v.isNotBlank()) out[k] = v
            }
        }
        return out
    }

    private fun parseWholeRupees(raw: String): Int? {
        val t = raw.replace("₹", "").replace(",", "").trim()
        if (t.isBlank()) return null
        val d = t.toDoubleOrNull() ?: return null
        val n = d.roundToInt()
        return if (n >= 0) n else null
    }

    private fun parseBool(raw: String): Boolean? = when (raw.trim().lowercase()) {
        "true", "yes", "1", "y", "veg", "active" -> true
        "false", "no", "0", "n", "non-veg", "nonveg", "draft" -> false
        else -> null
    }

    private fun normHeader(raw: String): String =
        raw.trim().lowercase(Locale.US).replace(Regex("[^a-z0-9]"), "")

    internal data class CsvRecord(val lineNumber: Int, val cells: List<String>)

    internal fun parseRfc4180(raw: String): List<CsvRecord> {
        val text = raw.removePrefix("\uFEFF")
        val records = mutableListOf<CsvRecord>()
        val row = mutableListOf<String>()
        val field = StringBuilder()
        var inQuotes = false
        var line = 1
        var rowStartLine = 1
        var i = 0
        while (i < text.length) {
            val ch = text[i]
            if (inQuotes) {
                if (ch == '"') {
                    if (i + 1 < text.length && text[i + 1] == '"') {
                        field.append('"'); i++
                    } else {
                        inQuotes = false
                    }
                } else {
                    if (ch == '\n') line++ else if (ch == '\r' && i + 1 < text.length && text[i + 1] != '\n') line++
                    field.append(ch)
                }
            } else {
                when (ch) {
                    '"' -> inQuotes = true
                    ',' -> {
                        row += field.toString(); field.clear()
                    }
                    '\r', '\n' -> {
                        if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++
                        row += field.toString(); field.clear()
                        if (row.any { it.isNotBlank() }) records += CsvRecord(rowStartLine, row.toList())
                        row.clear()
                        line++
                        rowStartLine = line
                    }
                    else -> field.append(ch)
                }
            }
            i++
        }
        if (field.isNotEmpty() || row.isNotEmpty()) {
            row += field.toString()
            if (row.any { it.isNotBlank() }) records += CsvRecord(rowStartLine, row.toList())
        }
        return records
    }

    /** Pre-built Town #1 starter packs so local shops can go live in ~5 minutes (edit prices/items before uploading). */
    val STARTER_PACKS: List<Pair<String, String>> = listOf(
        "KIRANA" to "Kirana",
        "BAKERY" to "Bakery",
        "HARDWARE" to "Hardware",
        "SALON" to "Salon",
    )

    fun exportStarterPack(pack: String): String {
        val rows = when (pack.uppercase(Locale.ROOT)) {
            "BAKERY" -> listOf(
                listOf("", "BAK-001", "PRODUCT", "Milk Bread", "", "", "", "", "Breads", "400 g", "Fresh daily soft loaf", "45", "50", "20", "true", "true", "bread,fresh", "Shelf life: 3 days", "", "0"),
                listOf("", "BAK-002", "PRODUCT", "Veg Puff", "", "", "", "", "Savories", "1 pc", "Flaky baked vegetable puff", "25", "", "30", "true", "true", "puff,snack", "Served: Warm", "", "1"),
                listOf("", "BAK-003", "PRODUCT", "Butter Croissant", "", "", "", "", "Pastries", "1 pc", "Crisp layered butter pastry", "65", "", "15", "true", "true", "pastry,bakery", "Best: Same day", "", "2"),
                listOf("", "BAK-004", "PRODUCT", "Black Forest Cake - 500 g", "Black Forest Cake", "500 g", "bf-cake", "", "Cakes", "500 g", "Classic chocolate sponge with cream & cherries", "450", "500", "5", "true", "true", "cake,birthday", "Eggless: Available", "", "3"),
                listOf("", "BAK-005", "PRODUCT", "Rusk Packet", "", "", "", "", "Biscuits", "200 g", "Twice-baked tea rusk", "40", "45", "25", "true", "true", "rusk,tea", "Shelf life: 30 days", "", "4"),
            )
            "HARDWARE" -> listOf(
                listOf("", "HW-001", "PRODUCT", "LED Bulb 9W", "", "", "", "", "Electrical", "1 pc", "Warm/Cool white energy-saving bulb", "85", "110", "40", "true", "", "led,bulb,light", "Wattage: 9W | Warranty: 1 yr", "", "0"),
                listOf("", "HW-002", "PRODUCT", "Extension Cord 4-Socket", "", "", "", "", "Electrical", "1 pc", "Surge-protected 2m cord", "320", "399", "12", "true", "", "cord,socket", "Length: 2m", "", "1"),
                listOf("", "HW-003", "PRODUCT", "Teflon Tape", "", "", "", "", "Plumbing", "1 roll", "Leak-seal thread tape", "25", "30", "50", "true", "", "tape,plumbing", "Width: 12mm", "", "2"),
                listOf("", "HW-004", "PRODUCT", "Claw Hammer", "", "", "", "", "Tools", "1 pc", "Forged steel head with grip handle", "260", "310", "10", "true", "", "hammer,tool", "Weight: 500g", "", "3"),
                listOf("", "HW-005", "PRODUCT", "Interior Emulsion Paint - 1 L", "Interior Emulsion Paint", "1 L", "emulsion", "", "Paints", "1 L", "Washable matte interior wall paint", "380", "450", "15", "true", "", "paint,wall", "Finish: Matte", "", "4"),
            )
            "SALON" -> listOf(
                listOf("", "SLN-001", "SERVICE", "Haircut & Styling", "", "", "", "", "Hair", "per visit", "Wash, precision cut and basic styling", "200", "", "", "true", "", "haircut,grooming", "Takes: 30 mins | Pricing: FIXED", "", "0"),
                listOf("", "SLN-002", "SERVICE", "Beard Trim & Shape", "", "", "", "", "Grooming", "per visit", "Clean trim and razor outline", "120", "", "", "true", "", "beard,trim", "Takes: 20 mins | Pricing: FIXED", "", "1"),
                listOf("", "SLN-003", "SERVICE", "Head Massage", "", "", "", "", "Wellness", "per visit", "Relaxing oil scalp massage", "250", "", "", "true", "", "massage,relax", "Takes: 25 mins | Pricing: FIXED", "", "2"),
                listOf("", "SLN-004", "SERVICE", "Basic Cleanup Facial", "", "", "", "", "Skin", "per visit", "Gentle cleansing, scrub and soothing pack", "499", "600", "", "true", "", "facial,skin", "Takes: 45 mins | Pricing: FIXED", "", "3"),
                listOf("", "SLN-005", "SERVICE", "Manicure", "", "", "", "", "Nails", "per visit", "Nail shaping, soak, cuticle care and massage", "350", "", "", "true", "", "manicure,nails", "Takes: 35 mins | Pricing: FIXED", "", "4"),
            )
            else -> listOf(
                listOf("", "KIR-001", "PRODUCT", "Sona Masoori Rice - 1 kg", "Sona Masoori Rice", "1 kg", "rice-sona", "", "Rice & Grains", "1 kg", "Aged daily-use raw rice", "68", "78", "40", "true", "true", "rice,staple", "Packing: Loose/Bag", "", "0"),
                listOf("", "KIR-002", "PRODUCT", "Toor Dal - 1 kg", "Toor Dal", "1 kg", "toor-dal", "", "Pulses", "1 kg", "Unpolished protein-rich split pigeon peas", "165", "185", "25", "true", "true", "dal,pulses", "Shelf life: 6 months", "", "1"),
                listOf("", "KIR-003", "PRODUCT", "Sunflower Oil - 1 L", "Sunflower Oil", "1 L", "sunflower-oil", "", "Cooking Oils", "1 L", "Refined cooking oil pouch", "135", "155", "30", "true", "true", "oil,cooking", "Pack: Pouch", "", "2"),
                listOf("", "KIR-004", "PRODUCT", "Full Cream Milk - 500 ml", "Full Cream Milk", "500 ml", "milk-fc", "", "Dairy", "500 ml", "Fresh pasteurized milk packet", "28", "", "35", "true", "true", "milk,dairy", "Keep: Chilled", "", "3"),
                listOf("", "KIR-005", "PRODUCT", "White Sugar - 1 kg", "White Sugar", "1 kg", "sugar", "", "Staples", "1 kg", "Fine crystal household sugar", "46", "50", "50", "true", "true", "sugar,staple", "Pack: Sealed", "", "4"),
            )
        }
        return serializeCsv(listOf(NATIVE_HEADERS) + rows)
    }

    internal fun serializeCsv(rows: List<List<String>>): String = buildString {
        append('\uFEFF')
        rows.forEachIndexed { rIdx, cols ->
            cols.forEachIndexed { cIdx, cell ->
                if (cIdx > 0) append(',')
                val needsQuotes = cell.any { it == ',' || it == '"' || it == '\n' || it == '\r' } ||
                    (cell.isNotEmpty() && (cell.first() == ' ' || cell.last() == ' '))
                if (needsQuotes) {
                    append('"')
                    append(cell.replace("\"", "\"\""))
                    append('"')
                } else {
                    append(cell)
                }
            }
            if (rIdx + 1 < rows.size) append("\r\n")
        }
    }
}
