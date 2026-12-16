import Foundation
import Testing
@testable import BucksCore

@Suite struct CatalogueCsvTests {
    private func makeListing(id: String = "listing-1", kind: String = "BUSINESS", typeKey: String? = "RETAIL_SHOP") throws -> ListingRow {
        var obj: [String: Any] = [
            "id": id, "kind": kind, "owner_id": "owner-1", "title": "Asha Kirana",
            "category": "Grocery", "status": "LIVE", "online": true,
        ]
        if let typeKey { obj["type_key"] = typeKey }
        let data = try JSONSerialization.data(withJSONObject: obj)
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(ListingRow.self, from: data)
    }

    @Test func exportTemplateReParsesWithoutErrors() throws {
        let listing = try makeListing()
        let csv = CatalogueCsv.exportTemplate(listing: listing)
        #expect(csv.hasPrefix("\u{FEFF}"))
        let plan = CatalogueCsv.parse(rawText: csv, listing: listing, existingItems: [])
        #expect(plan.format == .bucksNative)
        #expect(plan.errors.isEmpty)
        #expect(plan.rows.count == 3)

        let svc = try makeListing(id: "listing-svc", kind: "SKILL", typeKey: nil)
        let svcPlan = CatalogueCsv.parse(rawText: CatalogueCsv.exportTemplate(listing: svc), listing: svc, existingItems: [])
        #expect(svcPlan.errors.isEmpty)
        #expect(svcPlan.rows.count == 2)
        #expect(svcPlan.rows.first?.kind == "SERVICE")
    }

    @Test func roundTripExportMatchesIdsReusesHostedUrls() throws {
        let listing = try makeListing()
        let existingId = "11111111-1111-4111-8111-111111111111"
        let hostedUrl = "https://x.supabase.co/storage/v1/object/public/listing-media/listing-1/rice.jpg"
        let existing = ItemRow(
            id: existingId, listingId: listing.id, kind: "PRODUCT",
            name: "Sona Masoori Rice", price: 62, mrp: 75, unit: "1 kg", groupName: "Rice",
            photoUrl: hostedUrl, inStock: true, sort: 0, description: "Aged raw rice", stock: 20,
            photos: [MediaPhoto(url: hostedUrl)],
            details: .object([
                "sku": .string("RICE-1KG"),
                "brand": .string("Organic Valley"),
                "veg": .bool(true),
                "tags": .string("rice, organic"),
                "specs": .object(["Origin": .string("Karnataka")]),
            ])
        )
        let csv = CatalogueCsv.exportCatalogue(listing: listing, items: [existing])
        let edited = csv
            .replacingOccurrences(of: ",62,", with: ",68,")
            .replacingOccurrences(of: ",20,true,", with: ",0,true,")
        let plan = CatalogueCsv.parse(rawText: edited, listing: listing, existingItems: [existing])
        #expect(plan.errors.isEmpty)
        #expect(plan.insertCount == 0)
        #expect(plan.updateCount == 1)
        #expect(plan.imagesToFetchCount == 0)
        let row = try #require(plan.rows.first)
        #expect(row.existingId == existingId)
        #expect(row.price == 68)
        #expect(row.stock == 0)
        #expect(!row.inStock)
        #expect(row.details.str("brand") == "Organic Valley")
        #expect(row.details["veg"]?.bool == true)
        #expect(row.details["specs"]?.object?["Origin"]?.string == "Karnataka")
    }

    @Test func shopifyCsvGroupsVariantsContinuationImagesAndHtml() throws {
        let listing = try makeListing()
        let existingL = ItemRow(
            id: "existing-l-id", listingId: listing.id, kind: "PRODUCT",
            name: "Summer Kurti - L", price: 799,
            details: .object(["sku": .string("SK-L-BLU"), "product_id": .string("shopify:summer-kurti")])
        )
        let shopify = [
            "Handle,Title,Body (HTML),Vendor,Product Category,Type,Tags,Published,Option1 Name,Option1 Value,Option2 Name,Option2 Value,Variant SKU,Variant Grams,Variant Inventory Qty,Variant Price,Variant Compare At Price,Image Src,Image Position,Variant Image,Status",
            "summer-kurti,Summer Kurti,\"<p>Breathable cotton.</p><ul><li>Soft wash &amp; care</li></ul>\",Jaipur Loom,Apparel,Ethnic Wear,\"cotton, summer\",TRUE,Size,M,Color,Rose,SK-M-ROS,350,12,799,999,https://example.com/a.jpg,2,https://example.com/rose.jpg,active",
            "summer-kurti,,,,,,,,,,Color,Blue,SK-L-BLU,350,0,799,999,https://example.com/b.jpg,1,,active",
            "summer-kurti,,,,,,,,,,,,,,,,,https://example.com/c.jpg,3,,",
            "brass-diya,Brass Diya,\"<p>Handcast brass lamp</p>\",Craft House,Home,,festive,FALSE,Title,Default Title,,,DIYA-01,250,5,349,,https://example.com/diya.jpg,1,,draft",
        ].joined(separator: "\n")

        let plan = CatalogueCsv.parse(rawText: shopify, listing: listing, existingItems: [existingL])
        #expect(plan.format == .shopify)
        #expect(plan.errors.isEmpty)
        #expect(plan.rows.count == 3)
        #expect(plan.rows[0].name == "Summer Kurti - M / Rose")
        #expect(plan.rows[0].details.str("product_id") == "shopify:summer-kurti")
        #expect(plan.rows[0].imageSources == [
            "https://example.com/rose.jpg",
            "https://example.com/b.jpg",
            "https://example.com/a.jpg",
            "https://example.com/c.jpg",
        ])
        #expect(plan.rows[1].isUpdate)
        #expect(plan.rows[1].existingId == "existing-l-id")
        #expect(!plan.rows[1].inStock)
        #expect(plan.rows[2].unit == "250 g")
        #expect(!plan.rows[2].inStock)
    }

    @Test func rewritesGoogleDriveAndDropboxUrls() {
        #expect(
            CatalogueMediaImporter.candidateFetchUrls(for: "https://drive.google.com/file/d/1XyZ_99/view?usp=sharing") == [
                "https://lh3.googleusercontent.com/d/1XyZ_99=w1600",
                "https://drive.google.com/uc?export=download&id=1XyZ_99",
            ]
        )
        #expect(
            CatalogueMediaImporter.candidateFetchUrls(for: "https://drive.google.com/uc?export=view&id=ABC-123").first
                == "https://lh3.googleusercontent.com/d/ABC-123=w1600"
        )
        #expect(
            CatalogueMediaImporter.candidateFetchUrls(for: "https://www.dropbox.com/s/1/a.jpg?dl=0")
                == ["https://www.dropbox.com/s/1/a.jpg?raw=1"]
        )
    }

    @Test func shortFileUpdatesPricesAndKeepsEverythingElse() throws {
        let listing = try makeListing()
        let hostedUrl = "https://x.supabase.co/storage/v1/object/public/listing-media/listing-1/rice.jpg"
        let existing = ItemRow(
            id: "22222222-2222-4222-8222-222222222222", listingId: listing.id, kind: "PRODUCT", name: "Sona Masoori Rice",
            price: 62, mrp: 75, unit: "1 kg", groupName: "Rice", photoUrl: hostedUrl, inStock: true, sort: 4,
            description: "Aged raw rice", stock: 20, photos: [MediaPhoto(url: hostedUrl)],
            details: .object(["sku": .string("RICE-1KG"), "brand": .string("Organic Valley"), "tags": .string("rice")])
        )
        // Only sku, name and price, with Windows line endings: a price update must not wipe anything else.
        let plan = CatalogueCsv.parse(rawText: "sku,name,price\r\nRICE-1KG,Sona Masoori Rice,70\r\n", listing: listing, existingItems: [existing])
        #expect(plan.errors.isEmpty)
        let row = try #require(plan.rows.first)
        #expect(plan.rows.count == 1)
        #expect(row.existingId == existing.id)
        #expect(row.price == 70 && row.mrp == 75)
        #expect(row.unit == "1 kg" && row.group == "Rice" && row.description == "Aged raw rice")
        #expect(row.stock == 20 && row.sort == 4 && row.inStock)
        #expect(row.imageSources == [hostedUrl])
        #expect(plan.imagesToFetchCount == 0)
        #expect(row.details.object?["brand"] == .string("Organic Valley"))
        #expect(row.details.object?["sku"] == .string("RICE-1KG"))

        // A new price above the saved MRP clears the MRP (with a warning) instead of failing the row on the server.
        let pricier = CatalogueCsv.parse(rawText: "sku,name,price\nRICE-1KG,Sona Masoori Rice,90\n", listing: listing, existingItems: [existing])
        #expect(pricier.rows.first?.mrp == nil)
        #expect(pricier.warnings.contains { $0.message.contains("MRP") })

        // A present column still sets the value, blank included; a blank image cell keeps the photos.
        let cleared = CatalogueCsv.parse(rawText: "sku,name,price,description,image_urls\nRICE-1KG,Sona Masoori Rice,70,,\n", listing: listing, existingItems: [existing])
        #expect(cleared.rows.first?.description == "")
        #expect(cleared.rows.first?.imageSources == [hostedUrl])
    }
}

@MainActor @Suite(.serialized) struct BulkUpsertWireTests {
    @Test func bulkUpsertItemsPostsRpcPayloadAndDecodesResults() async throws {
        FakeServer.handler = { path, _, _ in
            if path == "/rest/v1/rpc/bulk_upsert_items" {
                return (200, [["row_index": 0, "item_id": "new-1", "operation": "INSERT"]])
            }
            return (204, [:])
        }
        FakeServer.calls = []
        FakeServer.prefer = [:]
        Backend.shared.configure(BackendConfig(url: "https://x.supabase.co", anonKey: "anon"), identity: FakeIdentity())
        Backend.shared.useProtocolClasses([FakeServer.self])

        let res = try await Backend.shared.bulkUpsertItems(listingId: "L1", rows: [["name": "Rice", "price": 62]])
        #expect(res.count == 1)
        #expect(res.first?.rowIndex == 0)
        #expect(res.first?.itemId == "new-1")
        #expect(res.first?.operation == "INSERT")
        let call = try #require(FakeServer.calls.first { $0.path == "/rest/v1/rpc/bulk_upsert_items" })
        #expect(call.body["p_listing"] as? String == "L1")
        #expect((call.body["p_rows"] as? [[String: Any]])?.count == 1)
    }
}
