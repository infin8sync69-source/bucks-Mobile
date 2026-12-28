import Foundation

// The compliance/review rows and their RPCs live in BackendServices.swift (ComplianceRow, ReviewItem, listingCompliance, submitDocument, ...).
public typealias DocRequirement = ComplianceRow

/// What to say after a document upload: the server checks it straight away (auto_verify.sql) and only doubtful ones wait for a person.
public func docSentMessage(_ label: String, _ status: String?) -> String {
    status == "VERIFIED" ? "\(label) checked. It counts straight away." : "\(label) sent. A person at Bucks checks it within two working days."
}
public typealias ReviewDoc = ReviewItem

private struct RecommenderRow: Decodable { var recommenderId: String }
private struct SettingValue: Decodable { var value: Double }

/// A public/on-request showcase document attached to a listing's Files tab (migration showcase_docs.sql).
public struct ShowcaseDoc: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var listingId: String
    public var kind: String
    public var title: String
    public var issuer: String
    public var number: String
    public var mime: String
    public var sizeBytes: Int
    public var visibility: String
    public var expiresOn: String?
    public var bucksChecked: Bool
    public var canOpen: Bool
    public var isPdf: Bool { mime == "application/pdf" }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        listingId = (try? c.decodeIfPresent(String.self, forKey: .listingId)) ?? ""
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "OTHER"
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "Document"
        issuer = (try? c.decodeIfPresent(String.self, forKey: .issuer)) ?? ""
        number = (try? c.decodeIfPresent(String.self, forKey: .number)) ?? ""
        mime = (try? c.decodeIfPresent(String.self, forKey: .mime)) ?? ""
        sizeBytes = (try? c.decodeIfPresent(Int.self, forKey: .sizeBytes)) ?? 0
        visibility = (try? c.decodeIfPresent(String.self, forKey: .visibility)) ?? "ON_REQUEST"
        expiresOn = (try? c.decodeIfPresent(String.self, forKey: .expiresOn)) ?? nil
        bucksChecked = (try? c.decodeIfPresent(Bool.self, forKey: .bucksChecked)) ?? false
        canOpen = (try? c.decodeIfPresent(Bool.self, forKey: .canOpen)) ?? false
    }
    private enum K: String, CodingKey {
        case id, listingId, kind, title, issuer, number, mime, sizeBytes, visibility, expiresOn, bucksChecked, canOpen
    }
}

public struct OpenedShowcaseDoc: Codable, Hashable, Sendable {
    public var path: String
    public var mime: String
    public var title: String
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? ""
        mime = (try? c.decodeIfPresent(String.self, forKey: .mime)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
    }
    private enum K: String, CodingKey { case path, mime, title }
}

/// Documents, staff review, members, invites and in-person recommendations (BackendManage / BackendStudio / BackendServices / Backend.kt).
public struct UploadedListingDoc: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var listingId: String
    public var docType: String
    public var label: String
    public var number: String
    public var status: String
    public var expiresOn: String?
    public var sensitive: Bool
    public var showcaseDocId: String?
    public var visibility: String

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        listingId = (try? c.decodeIfPresent(String.self, forKey: .listingId)) ?? ""
        docType = (try? c.decodeIfPresent(String.self, forKey: .docType)) ?? ""
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? "Document"
        number = (try? c.decodeIfPresent(String.self, forKey: .number)) ?? ""
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "PENDING"
        expiresOn = (try? c.decodeIfPresent(String.self, forKey: .expiresOn)) ?? nil
        sensitive = (try? c.decodeIfPresent(Bool.self, forKey: .sensitive)) ?? false
        showcaseDocId = (try? c.decodeIfPresent(String.self, forKey: .showcaseDocId)) ?? nil
        visibility = (try? c.decodeIfPresent(String.self, forKey: .visibility)) ?? "PRIVATE"
    }
    private enum K: String, CodingKey {
        case id, listingId, docType, label, number, status, expiresOn, sensitive, showcaseDocId, visibility
    }
}

public extension Backend {
    // MARK: showcase & onboarding documents (Documents tab on business pages)
    func myListingUploadedDocs(listingId: String) async throws -> [UploadedListingDoc] {
        try await rpcList("my_listing_uploaded_docs", ["p_listing": listingId])
    }
    func publishListingDoc(listingDocId: String, visibility: String) async throws {
        try await rpcVoid("publish_listing_doc", ["p_listing_doc": listingDocId, "p_visibility": visibility])
    }
    @discardableResult func requestDocAccess(docId: String, message: String = "") async throws -> String {
        try await rpc("request_doc_access", ["p_doc": docId, "p_message": message])
    }
    func showcaseDocs(listingId: String) async throws -> [ShowcaseDoc] {
        try await rpcList("showcase_docs", ["p_listing": listingId])
    }
    func openShowcaseDoc(docId: String) async throws -> OpenedShowcaseDoc {
        try await rpc("open_showcase_doc", ["p_doc": docId])
    }
    // MARK: members and invites
    func listingMembers(listingId: String) async throws -> [MemberRow] { try await select("listing_members", filters: [.eq("listing_id", listingId)]) }
    func removeListingMember(listingId: String, profileId: String) async throws {
        try await delete("listing_members", filters: [.eq("listing_id", listingId), .eq("profile_id", profileId)])
    }
    /// Invites a person to help run a listing (ADMIN or STORE_RIDER); the server answers with a sentence, or raises one.
    @discardableResult func inviteToListing(listingId: String, bucksId: String, role: String) async throws -> String {
        try await rpc("invite", ["p_listing": listingId, "p_vehicle": nil, "p_short_code": bucksId, "p_role": role])
    }
    /// Invites a person to a listing or vehicle by Bucks ID, full UUID, QR payload, or join URL (`invite_by_ref.sql`).
    @discardableResult func inviteByRef(listingId: String?, vehicleId: String?, ref: String, role: String) async throws -> String {
        try await rpc("invite_by_ref", ["p_listing": listingId, "p_vehicle": vehicleId, "p_ref": ref, "p_role": role])
    }
    /// Invites I sent for this listing that nobody has answered yet.
    func pendingListingInvites(listingId: String) async throws -> [SentInviteRow] {
        try await select("invites", columns: "id,invitee_id,role", filters: [.eq("listing_id", listingId), .eq("status", "PENDING")])
    }

    // MARK: recommendations
    func recommendToken(listingId: String) async throws -> String { try await rpc("recommend_token", ["p_listing": listingId]) }
    /// Returns the listing's recommendation count after this one; it goes live at the threshold.
    func recommend(token: String, lat: Double, lng: Double) async throws -> Int { try await rpc("recommend", ["p_token": token, "lat": lat, "lng": lng]) }
    func recommendationTotal(listingId: String) async throws -> Int {
        let rows: [RecommenderRow] = try await select("recommendations", columns: "recommender_id", filters: [.eq("listing_id", listingId)])
        return rows.count
    }
    /// How many in-person recommendations take a listing live (`settings.min_recommendations`); nil when it can't be read.
    func minRecommendationsSetting() async throws -> Int? {
        let rows: [SettingValue] = try await select("settings", columns: "key,value", filters: [.eq("key", "min_recommendations")])
        return rows.first.map { Int($0.value) }
    }
}
