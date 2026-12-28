import Foundation
import CryptoKit

/// Row validation issue surfaced during CSV dry-run preview.
public struct CsvIssue: Hashable, Sendable, Identifiable {
    public var id: String { "\(rowNumber)|\(itemName)|\(message)" }
    public var rowNumber: Int
    public var itemName: String
    public var message: String
    public init(rowNumber: Int, itemName: String, message: String) {
        self.rowNumber = rowNumber; self.itemName = itemName; self.message = message
    }
}

public enum CsvDetectedFormat: String, Sendable {
    case bucksNative = "BUCKS_NATIVE"
    case shopify = "SHOPIFY"
}

public struct CsvPlannedRow: Hashable, Sendable {
    public var rowNumber: Int
    public var existingId: String?
    public var isUpdate: Bool
    public var kind: String
    public var name: String
    public var price: Int
    public var mrp: Int?
    public var unit: String
    public var group: String
    public var description: String
    public var stock: Int?
    public var inStock: Bool
    public var sort: Int
    public var imageSources: [String]
    public var details: JSONValue

    public func rpcDictionary(resolvedPhotos: [MediaPhoto]) -> [String: Any?] {
        var row: [String: Any?] = [
            "kind": kind,
            "name": name,
            "price": price,
            "unit": unit,
            "group": group,
            "description": description,
            "in_stock": inStock,
            "sort": sort,
            "photos": Backend.mediaJSON(Array(resolvedPhotos.prefix(8))),
            "details": details.any,
        ]
        if let existingId { row["id"] = existingId }
        if let mrp { row["mrp"] = mrp }
        if let stock { row["stock"] = stock }
        return row
    }
}

public struct CsvImportPlan: Sendable {
    public var format: CsvDetectedFormat
    public var rows: [CsvPlannedRow]
    public var errors: [CsvIssue]
    public var warnings: [CsvIssue]
    public var imagesToFetchCount: Int
    public var insertCount: Int { rows.filter { !$0.isUpdate }.count }
    public var updateCount: Int { rows.filter(\.isUpdate).count }
}

/// Pure Foundation RFC-4180 CSV parser/exporter supporting Bucks Native CSV (including round-trip catalogue edits)
/// and direct Shopify Product CSV exports. Mirrors `CatalogueCsv.kt`.
public enum CatalogueCsv {
    private static let nativeHeaders = [
        "id", "sku", "kind", "name", "product_name", "variant", "product_id",
        "brand", "group", "unit", "description", "price", "mrp", "stock",
        "in_stock", "veg", "tags", "specs", "image_urls", "sort",
    ]

    public static func allowedKinds(for listing: ListingRow) -> [String] {
        if let arr = listing.details["catalogue_kinds"]?.array {
            let valid = arr.compactMap(\.string).filter { PageTypes.itemKinds.contains($0) }
            if !valid.isEmpty { return valid }
        }
        if let tk = listing.typeKey, let pt = PageTypes.all.first(where: { $0.key == tk }), !pt.itemKinds.isEmpty {
            return pt.itemKinds
        }
        return listing.kind == "SKILL" ? ["SERVICE"] : ["PRODUCT"]
    }

    public static func exportTemplate(listing: ListingRow) -> String {
        let defaultKind = allowedKinds(for: listing).first ?? "PRODUCT"
        let samples: [[String]] = defaultKind == "SERVICE"
            ? [
                ["", "SVC-001", "SERVICE", "Tap repair", "", "", "", "", "Repairs", "per visit", "Full washer replacement and leak check", "300", "", "", "true", "", "plumbing,repair", "Takes: 45 mins | Pricing: FIXED", "", "0"],
                ["", "SVC-002", "SERVICE", "Bathroom deep clean", "", "", "", "", "Cleaning", "per visit", "Floor, tiles, fixtures and glass scrubbing", "899", "", "", "true", "", "cleaning,deep clean", "Takes: 2 hours | Pricing: FIXED", "", "1"],
            ]
            : [
                ["", "RICE-1KG", defaultKind, "Sona Masoori Rice", "", "", "", "Organic Valley", "Rice & Grains", "1 kg", "Aged Karnataka raw rice, low starch", "65", "75", "25", "true", "true", "rice,staple,organic", "Origin: Karnataka | Shelf life: 12 months", "https://drive.google.com/file/d/YOUR_FILE_ID/view", "0"],
                ["", "OIL-500ML", defaultKind, "Cold-Pressed Mustard Oil - 500 ml", "Cold-Pressed Mustard Oil", "500 ml", "mustard-oil", "Kachi Ghani Co", "Cooking Oils", "500 ml", "Wood-pressed yellow mustard oil in glass bottle", "180", "210", "15", "true", "true", "oil,cold-pressed", "Extraction: Wooden Ghani", "", "1"],
                ["", "OIL-1L", defaultKind, "Cold-Pressed Mustard Oil - 1 L", "Cold-Pressed Mustard Oil", "1 L", "mustard-oil", "Kachi Ghani Co", "Cooking Oils", "1 L", "Wood-pressed yellow mustard oil in glass bottle", "340", "395", "10", "true", "true", "oil,cold-pressed", "Extraction: Wooden Ghani", "", "2"],
            ]
        return serializeCsv([nativeHeaders] + samples)
    }

    public static func exportCatalogue(listing: ListingRow, items: [ItemRow]) -> String {
        if items.isEmpty { return exportTemplate(listing: listing) }
        let sorted = items.sorted { $0.sort != $1.sort ? $0.sort < $1.sort : $0.name.lowercased() < $1.name.lowercased() }
        let rows: [[String]] = sorted.enumerated().map { idx, i in
            let d = i.details
            let brand = d.str("brand") ?? d.str("vendor") ?? ""
            let vegStr = d.str("veg") ?? ""
            let tags: String = if let arr = d["tags"]?.array {
                arr.compactMap(\.string).joined(separator: ", ")
            } else {
                d.str("tags") ?? ""
            }
            let specs: String = (d["specs"]?.object ?? [:]).keys.sorted().compactMap { k -> String? in
                guard let v = d["specs"]?.object?[k]?.string?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
                return "\(k): \(v)"
            }.joined(separator: " | ")
            let urls = i.photos.isEmpty ? [i.photoUrl].compactMap { $0 }.filter { !$0.isEmpty } : i.photos.map(\.url)
            return [
                i.id ?? "",
                d.str("sku") ?? "",
                i.kind,
                i.name,
                d.str("product") ?? "",
                d.str("variant") ?? "",
                d.str("product_id") ?? "",
                brand,
                i.groupName,
                i.unit,
                i.description,
                String(i.price),
                i.mrp.map(String.init) ?? "",
                i.stock.map(String.init) ?? "",
                i.inStock ? "true" : "false",
                vegStr,
                tags,
                specs,
                urls.joined(separator: " | "),
                String(i.sort > 0 || idx == 0 ? i.sort : idx),
            ]
        }
        return serializeCsv([nativeHeaders] + rows)
    }

    public static func parse(rawText: String, listing: ListingRow, existingItems: [ItemRow]) -> CsvImportPlan {
        let records = parseRfc4180(rawText)
        guard records.count >= 2 else {
            return CsvImportPlan(
                format: .bucksNative, rows: [],
                errors: [CsvIssue(rowNumber: 1, itemName: "File", message: "CSV needs a header row and at least one product row.")],
                warnings: [], imagesToFetchCount: 0
            )
        }
        let headers = records[0].cells.map(normHeader)
        let isShopify = headers.contains("handle") && headers.contains("title") && (headers.contains("variantprice") || headers.contains("option1value"))
        let allowed = allowedKinds(for: listing)
        var byId: [String: ItemRow] = [:]
        var bySku: [String: [ItemRow]] = [:]
        for it in existingItems {
            if let id = it.id { byId[id.lowercased()] = it }
            if let sku = it.details.str("sku")?.trimmingCharacters(in: .whitespaces).lowercased(), !sku.isEmpty {
                bySku[sku, default: []].append(it)
            }
        }
        var plan = isShopify
            ? parseShopify(records: records, allowed: allowed, byId: byId, bySku: bySku)
            : parseNative(records: records, allowed: allowed, byId: byId, bySku: bySku)
        var uniqueImgs = Set<String>()
        for row in plan.rows { for src in row.imageSources { uniqueImgs.insert(src) } }
        plan.imagesToFetchCount = uniqueImgs.filter { !isAlreadyHostedUrl($0, listingId: listing.id) }.count
        return plan
    }

    private static func parseNative(
        records: [CsvRecord],
        allowed: [String],
        byId: [String: ItemRow],
        bySku: [String: [ItemRow]]
    ) -> CsvImportPlan {
        let header = records[0].cells.map(normHeader)
        func idx(_ aliases: String...) -> Int { aliases.compactMap { header.firstIndex(of: $0) }.first ?? -1 }

        let cId = idx("id", "itemid")
        let cSku = idx("sku", "variantsku", "itemcode")
        let cKind = idx("kind", "itemkind")
        let cName = idx("name", "itemname", "title", "producttitle")
        let cProductName = idx("productname", "product", "parentname")
        let cVariant = idx("variant", "option", "optionvalue")
        let cProductId = idx("productid", "productkey", "handle")
        let cBrand = idx("brand", "vendor", "manufacturer")
        let cGroup = idx("group", "groupname", "category", "aisle", "collection", "section")
        let cUnit = idx("unit", "packsize", "size")
        let cDesc = idx("description", "about", "bodyhtml")
        let cPrice = idx("price", "sellingprice", "variantprice")
        let cMrp = idx("mrp", "compareatprice", "variantcompareatprice")
        let cStock = idx("stock", "qty", "quantity", "inventoryqty")
        let cInStock = idx("instock", "available")
        let cVeg = idx("veg", "dietary")
        let cTags = idx("tags", "keywords")
        let cSpecs = idx("specs", "specifications", "highlights")
        let cImages = idx("imageurls", "imageurl", "images", "photos", "photourl", "image", "imagesrc")
        let cSort = idx("sort", "order", "position")
        let cPricing = idx("pricing", "servicepricing")
        let cDuration = idx("duration", "takesabout")

        if cName < 0 || cPrice < 0 {
            return CsvImportPlan(
                format: .bucksNative, rows: [],
                errors: [CsvIssue(rowNumber: 1, itemName: "Header", message: "Missing required columns: 'name' and 'price' (or Shopify Handle/Title/Variant Price).")],
                warnings: [], imagesToFetchCount: 0
            )
        }

        let dataRows = Array(records.dropFirst())
        var groupProductCounts: [String: Int] = [:]
        for r in dataRows {
            let pname = cell(r, cProductName), variant = cell(r, cVariant)
            if !pname.isEmpty && !variant.isEmpty {
                let gk = "\(cell(r, cGroup).lowercased())|\(pname.lowercased())"
                groupProductCounts[gk, default: 0] += 1
            }
        }

        var errors: [CsvIssue] = []
        var warnings: [CsvIssue] = []
        var out: [CsvPlannedRow] = []
        var seenIds = Set<String>()
        var seenSkus = Set<String>()
        var existingProductIds: [String: String] = [:]
        for item in byId.values {
            if let pid = item.details.str("product_id"), !pid.isEmpty,
               let pname = item.details.str("product"), !pname.isEmpty {
                existingProductIds["\(item.groupName.trimmingCharacters(in: .whitespaces).lowercased())|\(pname.lowercased())"] = pid
            }
        }

        for (offset, rec) in dataRows.enumerated() {
            let rowNo = rec.lineNumber
            let nameRaw = cell(rec, cName)
            let kind = cell(rec, cKind).uppercased().isEmpty ? (allowed.first ?? "PRODUCT") : cell(rec, cKind).uppercased()
            guard allowed.contains(kind) else {
                errors.append(CsvIssue(rowNumber: rowNo, itemName: nameRaw.isEmpty ? "Row \(rowNo)" : nameRaw, message: "Item kind '\(kind)' is not allowed on this page."))
                continue
            }
            let name = String(nameRaw.prefix(80))
            if name.isEmpty {
                errors.append(CsvIssue(rowNumber: rowNo, itemName: "Row \(rowNo)", message: "Product name cannot be empty."))
                continue
            }
            if nameRaw.count > 80 { warnings.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Name truncated to 80 characters.")) }

            let pricing = cell(rec, cPricing).uppercased().isEmpty ? "FIXED" : cell(rec, cPricing).uppercased()
            let priceStr = cell(rec, cPrice)
            let finalPrice: Int
            if let p = parseWholeRupees(priceStr) {
                finalPrice = p
            } else if priceStr.isEmpty && ((kind == "PROGRAM" || kind == "EVENT") || (kind == "SERVICE" && pricing == "QUOTE")) {
                finalPrice = 0
            } else {
                errors.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Valid integer price is required (got '\(priceStr.isEmpty ? "empty" : priceStr)')."))
                continue
            }
            if priceStr.contains(".") { warnings.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Decimal price '\(priceStr)' rounded to ₹\(finalPrice).")) }

            let mrpStr = cell(rec, cMrp)
            var mrp: Int?
            if !mrpStr.isEmpty {
                guard let m = parseWholeRupees(mrpStr) else {
                    errors.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Invalid MRP '\(mrpStr)'."))
                    continue
                }
                guard m >= finalPrice else {
                    errors.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "MRP (₹\(m)) cannot be less than price (₹\(finalPrice))."))
                    continue
                }
                mrp = m
            }

            let stockStr = cell(rec, cStock)
            var stock: Int?
            if !stockStr.isEmpty {
                guard let d = Double(stockStr), Int(d.rounded()) >= 0 else {
                    errors.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Stock must be 0 or greater (got '\(stockStr)')."))
                    continue
                }
                stock = Int(d.rounded())
            }
            var inStock = parseBool(cell(rec, cInStock)) ?? true
            if stock == 0 && inStock {
                inStock = false
                warnings.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Stock is 0, marked out of stock."))
            }

            let rawId = cell(rec, cId)
            let rawSku = String(cell(rec, cSku).prefix(40))
            var resolvedExisting: ItemRow?
            if !rawId.isEmpty {
                guard let u = UUID(uuidString: rawId) else {
                    errors.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Invalid item UUID '\(rawId)' in id column."))
                    continue
                }
                let key = u.uuidString.lowercased()
                guard seenIds.insert(key).inserted else {
                    errors.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Duplicate id '\(rawId)' in CSV."))
                    continue
                }
                guard let ex = byId[key] else {
                    errors.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Item id '\(rawId)' was not found on this listing."))
                    continue
                }
                resolvedExisting = ex
            } else if !rawSku.isEmpty {
                let skuKey = rawSku.lowercased()
                guard seenSkus.insert(skuKey).inserted else {
                    errors.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Duplicate SKU '\(rawSku)' inside this CSV."))
                    continue
                }
                let matches = bySku[skuKey] ?? []
                if matches.count > 1 {
                    errors.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Multiple existing items share SKU '\(rawSku)'; fill 'id' to update safely."))
                    continue
                }
                resolvedExisting = matches.first
            }

            let brand = String(cell(rec, cBrand).prefix(40))
            let group = String(cell(rec, cGroup).prefix(40))
            let unit = String(cell(rec, cUnit).prefix(30))
            let desc = cleanCsvDescription(cell(rec, cDesc))
            let productName = String(cell(rec, cProductName).prefix(80))
            let variant = String(cell(rec, cVariant).prefix(30))
            var productId = cell(rec, cProductId)
            if productId.isEmpty && !productName.isEmpty && !variant.isEmpty {
                let gk = "\(group.lowercased())|\(productName.lowercased())"
                if (groupProductCounts[gk] ?? 0) >= 1 {
                    productId = resolvedExisting?.details.str("product_id")
                        ?? existingProductIds[gk]
                        ?? "grp-\(shortHash(gk))"
                }
            }
            let vegBool = parseBool(cell(rec, cVeg))
            let tags = String(cell(rec, cTags).prefix(160))
            let specsMap = parseSpecsCell(cell(rec, cSpecs))
            let duration = String(cell(rec, cDuration).prefix(40))
            let sort = Int(cell(rec, cSort)) ?? offset

            let imgErrBefore = errors.count
            let normalizedImgs = resolveImageCellList(splitImageCell(cell(rec, cImages)), rowNo: rowNo, itemName: name, errors: &errors, warnings: &warnings)
            if errors.count > imgErrBefore { continue }

            var detailsObj: [String: JSONValue] = [:]
            if kind == "PRODUCT" {
                if !productId.isEmpty {
                    detailsObj["product_id"] = .string(productId)
                    detailsObj["product"] = .string(productName.isEmpty ? name : productName)
                }
                if !variant.isEmpty { detailsObj["variant"] = .string(variant) }
                if !brand.isEmpty { detailsObj["brand"] = .string(brand) }
                if !rawSku.isEmpty { detailsObj["sku"] = .string(rawSku) }
                if let vegBool { detailsObj["veg"] = .bool(vegBool) }
                if !tags.isEmpty { detailsObj["tags"] = .string(tags) }
                if !specsMap.isEmpty { detailsObj["specs"] = .object(specsMap.mapValues { .string($0) }) }
            } else if kind == "SERVICE" {
                detailsObj["pricing"] = .string(pricing)
                if !duration.isEmpty { detailsObj["duration"] = .string(duration) }
            }

            // Updating an existing item: a column the file doesn't have keeps the item's current value, and a blank image cell keeps
            // its photos (photos are removed in the app). So a short file, say sku,name,price, changes prices without wiping photos,
            // descriptions or stock; a full export edited and imported again still sets every column it has.
            let ex = resolvedExisting
            func has(_ c: Int) -> Bool { c >= 0 }
            let finalKind = if let ex, !has(cKind), allowed.contains(ex.kind) { ex.kind } else { kind }
            let finalStock = if let ex, !has(cStock) { ex.stock } else { stock }
            var finalInStock = if let ex, !has(cInStock) { ex.inStock } else { inStock }
            if finalStock == 0 { finalInStock = false }
            var finalMrp = mrp
            if let ex, !has(cMrp) {
                finalMrp = ex.mrp.flatMap { $0 >= finalPrice ? $0 : nil }
                if finalMrp == nil, let old = ex.mrp {
                    warnings.append(CsvIssue(rowNumber: rowNo, itemName: name, message: "Saved MRP (₹\(old)) is below the new price, so it was cleared."))
                }
            }
            let finalImages = if let ex, normalizedImgs.isEmpty { keptPhotoUrls(ex) } else { normalizedImgs }
            var columnKeys: Set<String> = []
            if has(cProductId) || has(cProductName) { columnKeys.formUnion(["product_id", "product"]) }
            for (c, key) in [(cVariant, "variant"), (cSku, "sku"), (cBrand, "brand"), (cVeg, "veg"), (cTags, "tags"), (cSpecs, "specs"), (cPricing, "pricing"), (cDuration, "duration")] where has(c) {
                columnKeys.insert(key)
            }
            var finalDetails = detailsObj
            if let ex {
                finalDetails = (ex.details.object ?? [:]).filter { !columnKeys.contains($0.key) }
                if finalKind == kind { for (k, v) in detailsObj where columnKeys.contains(k) { finalDetails[k] = v } }
            }

            out.append(CsvPlannedRow(
                rowNumber: rowNo,
                existingId: ex?.id,
                isUpdate: ex != nil,
                kind: finalKind,
                name: name,
                price: finalPrice,
                mrp: finalMrp,
                unit: ex != nil && !has(cUnit) ? ex!.unit : unit,
                group: ex != nil && !has(cGroup) ? ex!.groupName : group,
                description: ex != nil && !has(cDesc) ? ex!.description : desc,
                stock: finalStock,
                inStock: finalInStock,
                sort: ex != nil && !has(cSort) ? ex!.sort : sort,
                imageSources: finalImages,
                details: .object(finalDetails)
            ))
        }
        return CsvImportPlan(format: .bucksNative, rows: out, errors: errors, warnings: warnings, imagesToFetchCount: 0)
    }

    private static func parseShopify(
        records: [CsvRecord],
        allowed: [String],
        byId: [String: ItemRow],
        bySku: [String: [ItemRow]]
    ) -> CsvImportPlan {
        guard allowed.contains("PRODUCT") else {
            return CsvImportPlan(
                format: .shopify, rows: [],
                errors: [CsvIssue(rowNumber: 1, itemName: "Header", message: "This listing does not sell products, so a Shopify product CSV cannot be imported.")],
                warnings: [], imagesToFetchCount: 0
            )
        }
        let header = records[0].cells.map(normHeader)
        func idx(_ aliases: String...) -> Int { aliases.compactMap { header.firstIndex(of: $0) }.first ?? -1 }

        let cHandle = idx("handle", "urlhandle")
        let cTitle = idx("title")
        let cBody = idx("bodyhtml", "body", "description")
        let cVendor = idx("vendor", "brand")
        let cType = idx("type", "producttype", "productcategory", "category")
        let cTags = idx("tags")
        let cPublished = idx("published")
        let cStatus = idx("status")
        let cOpt1 = idx("option1value")
        let cOpt2 = idx("option2value")
        let cOpt3 = idx("option3value")
        let cSku = idx("variantsku", "sku")
        let cGrams = idx("variantgrams")
        let cQty = idx("variantinventoryqty", "inventoryqty")
        let cTracker = idx("variantinventorytracker")
        let cPrice = idx("variantprice", "price")
        let cCompare = idx("variantcompareatprice", "compareatprice")
        let cImgSrc = idx("imagesrc", "productimageurl")
        let cImgPos = idx("imageposition")
        let cVarImg = idx("variantimage")

        var handleOrder: [String] = []
        var byHandle: [String: [CsvRecord]] = [:]
        var errors: [CsvIssue] = []
        var warnings: [CsvIssue] = []

        for rec in records.dropFirst() {
            let h = cell(rec, cHandle).lowercased()
            if h.isEmpty {
                errors.append(CsvIssue(rowNumber: rec.lineNumber, itemName: "Row \(rec.lineNumber)", message: "Shopify CSV row is missing Handle."))
                continue
            }
            if byHandle[h] == nil { handleOrder.append(h) }
            byHandle[h, default: []].append(rec)
        }

        var out: [CsvPlannedRow] = []
        var seenSkus = Set<String>()
        var sortCounter = 0

        for handle in handleOrder {
            guard let groupRows = byHandle[handle], let head = groupRows.first else { continue }
            let title = String(cell(head, cTitle).prefix(80))
            if title.isEmpty {
                errors.append(CsvIssue(rowNumber: head.lineNumber, itemName: handle, message: "First row for Shopify handle '\(handle)' must have Title."))
                continue
            }
            let statusRaw = cell(head, cStatus).lowercased()
            if statusRaw == "archived" {
                warnings.append(CsvIssue(rowNumber: head.lineNumber, itemName: title, message: "Skipped archived Shopify product '\(title)'."))
                continue
            }
            let published = parseBool(cell(head, cPublished))
            let productInStockDefault = (statusRaw != "draft" && published != false)
            let vendor = String(cell(head, cVendor).prefix(40))
            let category = String((cell(head, cType).components(separatedBy: ">").last ?? "").trimmingCharacters(in: .whitespaces).prefix(40))
            let desc = cleanCsvDescription(cell(head, cBody))
            let tags = String(cell(head, cTags).prefix(160))

            var galleryPairs: [(Int, String)] = []
            for r in groupRows {
                let img = cell(r, cImgSrc)
                if !img.isEmpty { galleryPairs.append((Int(cell(r, cImgPos)) ?? Int.max, img)) }
            }
            var seenGal = Set<String>()
            let sharedGallery = galleryPairs.sorted { $0.0 < $1.0 }.map(\.1).filter { seenGal.insert($0).inserted }

            let activeVariantRows = groupRows.filter { r in
                !cell(r, cPrice).isEmpty || [cOpt1, cOpt2, cOpt3].contains { !cell(r, $0).isEmpty && cell(r, $0).caseInsensitiveCompare("Default Title") != .orderedSame }
            }
            let variantRows = activeVariantRows.isEmpty ? [head] : activeVariantRows
            let isMulti = variantRows.count > 1
            let productId = "shopify:\(handle)"

            for r in variantRows {
                let opts = [cOpt1, cOpt2, cOpt3].map { cell(r, $0) }.filter { !$0.isEmpty && $0.caseInsensitiveCompare("Default Title") != .orderedSame }
                let variantLabel = String(opts.joined(separator: " / ").prefix(30))
                let fullName = String(((!variantLabel.isEmpty && isMulti) ? "\(title) - \(variantLabel)" : title).prefix(80))

                let pStr = cell(r, cPrice)
                guard let price = parseWholeRupees(pStr) else {
                    errors.append(CsvIssue(rowNumber: r.lineNumber, itemName: fullName, message: "Invalid or empty Variant Price '\(pStr)'."))
                    continue
                }
                if pStr.contains(".") && !pStr.hasSuffix(".00") && !pStr.hasSuffix(".0") {
                    warnings.append(CsvIssue(rowNumber: r.lineNumber, itemName: fullName, message: "Decimal Variant Price '\(pStr)' rounded to ₹\(price)."))
                }

                let cStr = cell(r, cCompare)
                var mrp: Int?
                if !cStr.isEmpty, let m = parseWholeRupees(cStr) {
                    guard m >= price else {
                        errors.append(CsvIssue(rowNumber: r.lineNumber, itemName: fullName, message: "Variant Compare At Price (₹\(m)) is below price (₹\(price))."))
                        continue
                    }
                    mrp = m
                }

                let sku = String(cell(r, cSku).prefix(40))
                var existing: ItemRow?
                if !sku.isEmpty {
                    guard seenSkus.insert(sku.lowercased()).inserted else {
                        errors.append(CsvIssue(rowNumber: r.lineNumber, itemName: fullName, message: "Duplicate Variant SKU '\(sku)' inside CSV."))
                        continue
                    }
                    let matches = bySku[sku.lowercased()] ?? []
                    if matches.count > 1 {
                        errors.append(CsvIssue(rowNumber: r.lineNumber, itemName: fullName, message: "Multiple existing items match SKU '\(sku)'."))
                        continue
                    }
                    existing = matches.first
                } else if !isMulti {
                    existing = byId.values.first { $0.details.str("product_id") == productId }
                }

                let tracker = cell(r, cTracker), qtyStr = cell(r, cQty)
                var stock: Int?
                if !qtyStr.isEmpty, let q = Double(qtyStr), !tracker.isEmpty || Int(q.rounded()) >= 0 {
                    stock = max(0, Int(q.rounded()))
                }
                var rowInStock = productInStockDefault
                if stock == 0 { rowInStock = false }

                var unit = ""
                if let gd = Double(cell(r, cGrams)) {
                    let g = Int(gd.rounded())
                    if g >= 1000 && g % 1000 == 0 { unit = "\(g / 1000) kg" }
                    else if g > 0 { unit = "\(g) g" }
                }

                var rawImgs: [String] = []
                let vImg = cell(r, cVarImg); if !vImg.isEmpty { rawImgs.append(vImg) }
                rawImgs.append(contentsOf: sharedGallery)
                var seenRaw = Set<String>()
                let imgErrBefore = errors.count
                let normalizedImgs = resolveImageCellList(rawImgs.filter { seenRaw.insert($0).inserted }, rowNo: r.lineNumber, itemName: fullName, errors: &errors, warnings: &warnings)
                if errors.count > imgErrBefore { continue }

                var detailsObj: [String: JSONValue] = [
                    "product_id": .string(productId),
                    "product": .string(title),
                ]
                if !variantLabel.isEmpty { detailsObj["variant"] = .string(variantLabel) }
                if !vendor.isEmpty { detailsObj["brand"] = .string(vendor); detailsObj["vendor"] = .string(vendor) }
                if !sku.isEmpty { detailsObj["sku"] = .string(sku) }
                if !tags.isEmpty { detailsObj["tags"] = .string(tags) }

                out.append(CsvPlannedRow(
                    rowNumber: r.lineNumber,
                    existingId: existing?.id,
                    isUpdate: existing != nil,
                    kind: "PRODUCT",
                    name: fullName,
                    price: price,
                    mrp: mrp,
                    unit: String(unit.prefix(30)),
                    group: category,
                    description: desc,
                    stock: stock,
                    inStock: rowInStock,
                    sort: sortCounter,
                    // A blank image on an existing item keeps its photos, as in the native format.
                    imageSources: existing != nil && normalizedImgs.isEmpty ? keptPhotoUrls(existing!) : normalizedImgs,
                    details: .object(detailsObj)
                ))
                sortCounter += 1
            }
        }
        return CsvImportPlan(format: .shopify, rows: out, errors: errors, warnings: warnings, imagesToFetchCount: 0)
    }

    /// An existing item's photos, already in this listing's storage, for a row that leaves them unchanged.
    private static func keptPhotoUrls(_ item: ItemRow) -> [String] {
        let urls = item.photos.map(\.url)
        if !urls.isEmpty { return Array(urls.prefix(8)) }
        if let p = item.photoUrl, !p.isEmpty { return [p] }
        return []
    }

    public static func isAlreadyHostedUrl(_ url: String, listingId: String) -> Bool {
        let clean = url.trimmingCharacters(in: .whitespaces)
        let marker = "/storage/v1/object/public/listing-media/\(listingId)/"
        if let r = clean.range(of: marker), !clean[r.upperBound...].contains("/") {
            return true
        }
        return clean.range(of: #"^https://cdn\.shopify\.com/s/files/1/0635/7716/1771/\S+$"#, options: .regularExpression) != nil
    }

    private static func resolveImageCellList(_ rawUrls: [String], rowNo: Int, itemName: String, errors: inout [CsvIssue], warnings: inout [CsvIssue]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for raw in rawUrls {
            let u = raw.trimmingCharacters(in: .whitespaces)
            if u.isEmpty { continue }
            if u.lowercased().hasPrefix("data:image/") {
                errors.append(CsvIssue(rowNumber: rowNo, itemName: itemName, message: "Inline Base64 image data is not supported; use an image URL or Google Drive link."))
                continue
            }
            if u.lowercased().contains("drive.google.com/drive/folders/") {
                errors.append(CsvIssue(rowNumber: rowNo, itemName: itemName, message: "Google Drive folder links cannot be fetched; paste individual image file links."))
                continue
            }
            if u.lowercased().hasPrefix("http://") {
                warnings.append(CsvIssue(rowNumber: rowNo, itemName: itemName, message: "Skipped insecure http:// image link '\(u)' (https:// required)."))
                continue
            }
            guard u.lowercased().hasPrefix("https://") else {
                errors.append(CsvIssue(rowNumber: rowNo, itemName: itemName, message: "Invalid image URL '\(u)' (must start with https://)."))
                continue
            }
            if seen.insert(u).inserted { out.append(u) }
        }
        if out.count > 8 {
            warnings.append(CsvIssue(rowNumber: rowNo, itemName: itemName, message: "More than 8 images provided; keeping the first 8."))
        }
        return Array(out.prefix(8))
    }

    static func splitImageCell(_ cell: String) -> [String] {
        let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        // Inline image data contains ";" and "," itself: keep it whole so it gets one clear error, not two.
        if trimmed.lowercased().hasPrefix("data:") { return [trimmed] }
        let prepared = trimmed.replacingOccurrences(of: #",(?=https?://)"#, with: "|", options: [.regularExpression, .caseInsensitive])
        return prepared.components(separatedBy: CharacterSet(charactersIn: "|;\n\r")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func cleanCsvDescription(_ raw: String) -> String {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "" }
        var s = raw
        s = s.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"</(p|div|h[1-6]|tr)>"#, with: "\n\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<li[^>]*>"#, with: "\n• ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        for (entity, rep) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&#8377;", "₹")] {
            s = s.replacingOccurrences(of: entity, with: rep)
        }
        while s.contains("\n\n\n") { s = s.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
    }

    static func parseSpecsCell(_ raw: String) -> [String: String] {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return [:] }
        if t.hasPrefix("{"), let d = t.data(using: .utf8), let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            var out: [String: String] = [:]
            for (k, v) in obj {
                let valStr = String(describing: v).trimmingCharacters(in: .whitespaces)
                let cleanK = String(k.trimmingCharacters(in: .whitespaces).prefix(40))
                if !cleanK.isEmpty && !valStr.isEmpty { out[cleanK] = String(valStr.prefix(120)) }
            }
            return out
        }
        var out: [String: String] = [:]
        for part in t.components(separatedBy: CharacterSet(charactersIn: "|;\n\r")) {
            guard let colon = part.firstIndex(of: ":") else { continue }
            let k = String(part[..<colon]).trimmingCharacters(in: .whitespaces)
            let v = String(part[part.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if !k.isEmpty && !v.isEmpty { out[String(k.prefix(40))] = String(v.prefix(120)) }
        }
        return out
    }

    private static func cell(_ r: CsvRecord, _ idx: Int) -> String { idx >= 0 && idx < r.cells.count ? r.cells[idx].trimmingCharacters(in: .whitespaces) : "" }

    private static func parseWholeRupees(_ raw: String) -> Int? {
        let t = raw.replacingOccurrences(of: "₹", with: "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let d = Double(t) else { return nil }
        let n = Int(d.rounded())
        return n >= 0 ? n : nil
    }

    private static func parseBool(_ raw: String) -> Bool? {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "true", "yes", "1", "y", "veg", "active": true
        case "false", "no", "0", "n", "non-veg", "nonveg", "draft": false
        default: nil
        }
    }

    private static func normHeader(_ raw: String) -> String {
        String(raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func shortHash(_ s: String) -> String {
        let digest = SHA256.hash(data: Data(s.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    struct CsvRecord { let lineNumber: Int; let cells: [String] }

    static func parseRfc4180(_ raw: String) -> [CsvRecord] {
        var text = raw
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var records: [CsvRecord] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var line = 1
        var rowStartLine = 1
        // Unicode scalars, not Characters: Swift makes "\r\n" one Character, equal to neither "\r" nor "\n", so a file with Windows
        // line endings (Excel, Google Sheets and our own exports) would read as a single row.
        let chars = Array(text.unicodeScalars)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.unicodeScalars.append("\""); i += 1 } else { inQuotes = false }
                } else {
                    if ch == "\n" || (ch == "\r" && (i + 1 >= chars.count || chars[i + 1] != "\n")) { line += 1 }
                    field.unicodeScalars.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    row.append(field); field = ""
                } else if ch == "\r" || ch == "\n" {
                    if ch == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                    row.append(field); field = ""
                    if row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                        records.append(CsvRecord(lineNumber: rowStartLine, cells: row))
                    }
                    row.removeAll(keepingCapacity: true)
                    line += 1
                    rowStartLine = line
                } else {
                    field.unicodeScalars.append(ch)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                records.append(CsvRecord(lineNumber: rowStartLine, cells: row))
            }
        }
        return records
    }

    /// Pre-built Town #1 starter packs so local shops can go live in ~5 minutes (edit prices/items before uploading).
    public static let starterPacks: [(key: String, label: String)] = [
        ("KIRANA", "Kirana"),
        ("BAKERY", "Bakery"),
        ("HARDWARE", "Hardware"),
        ("SALON", "Salon"),
    ]

    public static func exportStarterPack(_ pack: String) -> String {
        let rows: [[String]]
        switch pack.uppercased() {
        case "BAKERY":
            rows = [
                ["", "BAK-001", "PRODUCT", "Milk Bread", "", "", "", "", "Breads", "400 g", "Fresh daily soft loaf", "45", "50", "20", "true", "true", "bread,fresh", "Shelf life: 3 days", "", "0"],
                ["", "BAK-002", "PRODUCT", "Veg Puff", "", "", "", "", "Savories", "1 pc", "Flaky baked vegetable puff", "25", "", "30", "true", "true", "puff,snack", "Served: Warm", "", "1"],
                ["", "BAK-003", "PRODUCT", "Butter Croissant", "", "", "", "", "Pastries", "1 pc", "Crisp layered butter pastry", "65", "", "15", "true", "true", "pastry,bakery", "Best: Same day", "", "2"],
                ["", "BAK-004", "PRODUCT", "Black Forest Cake - 500 g", "Black Forest Cake", "500 g", "bf-cake", "", "Cakes", "500 g", "Classic chocolate sponge with cream & cherries", "450", "500", "5", "true", "true", "cake,birthday", "Eggless: Available", "", "3"],
                ["", "BAK-005", "PRODUCT", "Rusk Packet", "", "", "", "", "Biscuits", "200 g", "Twice-baked tea rusk", "40", "45", "25", "true", "true", "rusk,tea", "Shelf life: 30 days", "", "4"],
            ]
        case "HARDWARE":
            rows = [
                ["", "HW-001", "PRODUCT", "LED Bulb 9W", "", "", "", "", "Electrical", "1 pc", "Warm/Cool white energy-saving bulb", "85", "110", "40", "true", "", "led,bulb,light", "Wattage: 9W | Warranty: 1 yr", "", "0"],
                ["", "HW-002", "PRODUCT", "Extension Cord 4-Socket", "", "", "", "", "Electrical", "1 pc", "Surge-protected 2m cord", "320", "399", "12", "true", "", "cord,socket", "Length: 2m", "", "1"],
                ["", "HW-003", "PRODUCT", "Teflon Tape", "", "", "", "", "Plumbing", "1 roll", "Leak-seal thread tape", "25", "30", "50", "true", "", "tape,plumbing", "Width: 12mm", "", "2"],
                ["", "HW-004", "PRODUCT", "Claw Hammer", "", "", "", "", "Tools", "1 pc", "Forged steel head with grip handle", "260", "310", "10", "true", "", "hammer,tool", "Weight: 500g", "", "3"],
                ["", "HW-005", "PRODUCT", "Interior Emulsion Paint - 1 L", "Interior Emulsion Paint", "1 L", "emulsion", "", "Paints", "1 L", "Washable matte interior wall paint", "380", "450", "15", "true", "", "paint,wall", "Finish: Matte", "", "4"],
            ]
        case "SALON":
            rows = [
                ["", "SLN-001", "SERVICE", "Haircut & Styling", "", "", "", "", "Hair", "per visit", "Wash, precision cut and basic styling", "200", "", "", "true", "", "haircut,grooming", "Takes: 30 mins | Pricing: FIXED", "", "0"],
                ["", "SLN-002", "SERVICE", "Beard Trim & Shape", "", "", "", "", "Grooming", "per visit", "Clean trim and razor outline", "120", "", "", "true", "", "beard,trim", "Takes: 20 mins | Pricing: FIXED", "", "1"],
                ["", "SLN-003", "SERVICE", "Head Massage", "", "", "", "", "Wellness", "per visit", "Relaxing oil scalp massage", "250", "", "", "true", "", "massage,relax", "Takes: 25 mins | Pricing: FIXED", "", "2"],
                ["", "SLN-004", "SERVICE", "Basic Cleanup Facial", "", "", "", "", "Skin", "per visit", "Gentle cleansing, scrub and soothing pack", "499", "600", "", "true", "", "facial,skin", "Takes: 45 mins | Pricing: FIXED", "", "3"],
                ["", "SLN-005", "SERVICE", "Manicure", "", "", "", "", "Nails", "per visit", "Nail shaping, soak, cuticle care and massage", "350", "", "", "true", "", "manicure,nails", "Takes: 35 mins | Pricing: FIXED", "", "4"],
            ]
        default:
            rows = [
                ["", "KIR-001", "PRODUCT", "Sona Masoori Rice - 1 kg", "Sona Masoori Rice", "1 kg", "rice-sona", "", "Rice & Grains", "1 kg", "Aged daily-use raw rice", "68", "78", "40", "true", "true", "rice,staple", "Packing: Loose/Bag", "", "0"],
                ["", "KIR-002", "PRODUCT", "Toor Dal - 1 kg", "Toor Dal", "1 kg", "toor-dal", "", "Pulses", "1 kg", "Unpolished protein-rich split pigeon peas", "165", "185", "25", "true", "true", "dal,pulses", "Shelf life: 6 months", "", "1"],
                ["", "KIR-003", "PRODUCT", "Sunflower Oil - 1 L", "Sunflower Oil", "1 L", "sunflower-oil", "", "Cooking Oils", "1 L", "Refined cooking oil pouch", "135", "155", "30", "true", "true", "oil,cooking", "Pack: Pouch", "", "2"],
                ["", "KIR-004", "PRODUCT", "Full Cream Milk - 500 ml", "Full Cream Milk", "500 ml", "milk-fc", "", "Dairy", "500 ml", "Fresh pasteurized milk packet", "28", "", "35", "true", "true", "milk,dairy", "Keep: Chilled", "", "3"],
                ["", "KIR-005", "PRODUCT", "White Sugar - 1 kg", "White Sugar", "1 kg", "sugar", "", "Staples", "1 kg", "Fine crystal household sugar", "46", "50", "50", "true", "true", "sugar,staple", "Pack: Sealed", "", "4"],
            ]
        }
        return serializeCsv([nativeHeaders] + rows)
    }

    static func serializeCsv(_ rows: [[String]]) -> String {
        var out = "\u{FEFF}"
        for (rIdx, cols) in rows.enumerated() {
            for (cIdx, cell) in cols.enumerated() {
                if cIdx > 0 { out.append(",") }
                let needsQuotes = cell.unicodeScalars.contains { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }
                    || (!cell.isEmpty && (cell.first == " " || cell.last == " "))
                if needsQuotes {
                    out.append("\"")
                    out.append(cell.replacingOccurrences(of: "\"", with: "\"\""))
                    out.append("\"")
                } else {
                    out.append(cell)
                }
            }
            if rIdx + 1 < rows.count { out.append("\r\n") }
        }
        return out
    }
}
