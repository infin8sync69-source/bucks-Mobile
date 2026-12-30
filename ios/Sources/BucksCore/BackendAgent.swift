import Foundation

public struct VendorUndoBanner: Decodable, Hashable, Sendable {
    public var logId: String
    public var summary: String
    public var itemCount: Int
    public var undoUntil: String

    public init(logId: String = "", summary: String = "", itemCount: Int = 0, undoUntil: String = "") {
        self.logId = logId; self.summary = summary; self.itemCount = itemCount; self.undoUntil = undoUntil
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        logId = (try? c.decodeIfPresent(String.self, forKey: .logId)) ?? ""
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        itemCount = (try? c.decodeIfPresent(Int.self, forKey: .itemCount)) ?? 0
        undoUntil = (try? c.decodeIfPresent(String.self, forKey: .undoUntil)) ?? ""
    }
    private enum K: String, CodingKey { case logId, summary, itemCount, undoUntil }
}

public struct VendorDailySummary: Decodable, Hashable, Sendable {
    public var listingId: String
    public var ordersToday: Int
    public var revenueToday: Int
    public var pendingOrders: Int
    public var activeOrders: Int
    public var deliveredToday: Int
    public var cancelledToday: Int
    public var totalItems: Int
    public var outOfStockCount: Int
    public var lowStockCount: Int
    public var lastUndo: VendorUndoBanner?

    public init(listingId: String = "", ordersToday: Int = 0, revenueToday: Int = 0, pendingOrders: Int = 0,
                activeOrders: Int = 0, deliveredToday: Int = 0, cancelledToday: Int = 0, totalItems: Int = 0,
                outOfStockCount: Int = 0, lowStockCount: Int = 0, lastUndo: VendorUndoBanner? = nil) {
        self.listingId = listingId; self.ordersToday = ordersToday; self.revenueToday = revenueToday
        self.pendingOrders = pendingOrders; self.activeOrders = activeOrders; self.deliveredToday = deliveredToday
        self.cancelledToday = cancelledToday; self.totalItems = totalItems; self.outOfStockCount = outOfStockCount
        self.lowStockCount = lowStockCount; self.lastUndo = lastUndo
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        listingId = (try? c.decodeIfPresent(String.self, forKey: .listingId)) ?? ""
        ordersToday = (try? c.decodeIfPresent(Int.self, forKey: .ordersToday)) ?? 0
        revenueToday = (try? c.decodeIfPresent(Int.self, forKey: .revenueToday)) ?? 0
        pendingOrders = (try? c.decodeIfPresent(Int.self, forKey: .pendingOrders)) ?? 0
        activeOrders = (try? c.decodeIfPresent(Int.self, forKey: .activeOrders)) ?? 0
        deliveredToday = (try? c.decodeIfPresent(Int.self, forKey: .deliveredToday)) ?? 0
        cancelledToday = (try? c.decodeIfPresent(Int.self, forKey: .cancelledToday)) ?? 0
        totalItems = (try? c.decodeIfPresent(Int.self, forKey: .totalItems)) ?? 0
        outOfStockCount = (try? c.decodeIfPresent(Int.self, forKey: .outOfStockCount)) ?? 0
        lowStockCount = (try? c.decodeIfPresent(Int.self, forKey: .lowStockCount)) ?? 0
        lastUndo = (try? c.decodeIfPresent(VendorUndoBanner.self, forKey: .lastUndo)) ?? nil
    }
    private enum K: String, CodingKey {
        case listingId, ordersToday, revenueToday, pendingOrders, activeOrders
        case deliveredToday, cancelledToday, totalItems, outOfStockCount, lowStockCount, lastUndo
    }
}

public struct VendorDiffSnapshot: Hashable, Sendable {
    public var price: Int?
    public var mrp: Int?
    public var stock: Int?
    public var inStock: Bool?
    public init(price: Int? = nil, mrp: Int? = nil, stock: Int? = nil, inStock: Bool? = nil) {
        self.price = price; self.mrp = mrp; self.stock = stock; self.inStock = inStock
    }
}

public struct VendorDiffRow: Hashable, Sendable, Identifiable {
    public var id: String
    public var op: String
    public var itemId: String?
    public var name: String
    public var unit: String
    public var before: VendorDiffSnapshot?
    public var after: VendorDiffSnapshot
    public var priceChangePct: Double?
    public var highRisk: Bool
    public init(id: String? = nil, op: String, itemId: String? = nil, name: String, unit: String = "",
                before: VendorDiffSnapshot? = nil, after: VendorDiffSnapshot, priceChangePct: Double? = nil, highRisk: Bool = false) {
        self.id = id ?? "\(op)-\(itemId ?? name)-\(unit)-\(after.mrp.map(String.init) ?? "")"
        self.op = op; self.itemId = itemId; self.name = name; self.unit = unit
        self.before = before; self.after = after; self.priceChangePct = priceChangePct; self.highRisk = highRisk
    }
}

public struct VendorStagedDiff: Hashable, Sendable {
    public var stagedId: String
    public var summary: String
    public var riskLevel: String
    public var riskReasons: [String]
    public var itemCount: Int
    public var diffRows: [VendorDiffRow]
    public var expiresAt: String = ""
}

public struct VendorAgentItem: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var price: Int
    public var unit: String
    public var stock: Int?
    public var inStock: Bool
}

public struct VendorAgentReply: Sendable {
    public var status: String
    public var text: String
    public var route: String = ""
    public var staged: VendorStagedDiff?
    public var dailySummary: VendorDailySummary?
    public var items: [VendorAgentItem] = []
    public var actionTool: String?
    public var actionArgs: [String: String] = [:]
    public var needsClarification = false
    public var choices: [String] = []
}

public struct VendorAppliedResult: Decodable, Sendable {
    public var logId: String
    public var appliedCount: Int
    public var summary: String
    public var undoUntil: String
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        logId = (try? c.decodeIfPresent(String.self, forKey: .logId)) ?? ""
        appliedCount = (try? c.decodeIfPresent(Int.self, forKey: .appliedCount)) ?? 0
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        undoUntil = (try? c.decodeIfPresent(String.self, forKey: .undoUntil)) ?? ""
    }
    private enum K: String, CodingKey { case logId, appliedCount, summary, undoUntil }
}

public struct VendorUndoResult: Decodable, Sendable {
    public var logId: String
    public var restoredCount: Int
    public var summary: String
    public var stockAdjusted: Bool
    public var stockNote: String?
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        logId = (try? c.decodeIfPresent(String.self, forKey: .logId)) ?? ""
        restoredCount = (try? c.decodeIfPresent(Int.self, forKey: .restoredCount)) ?? 0
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        stockAdjusted = (try? c.decodeIfPresent(Bool.self, forKey: .stockAdjusted)) ?? false
        stockNote = (try? c.decodeIfPresent(String.self, forKey: .stockNote)) ?? nil
    }
    private enum K: String, CodingKey { case logId, restoredCount, summary, stockAdjusted, stockNote }
}

/// Client for the Vendor Catalogue & Price Agent (supabase/migrations/agent_catalogue.sql).
/// All edits remain staged server-side until the owner physically taps Apply (and checks the high-risk box when flagged).
public extension Backend {
    func vendorDailySummary(listingId: String) async throws -> VendorDailySummary {
        try await rpc("vendor_daily_summary", ["p_listing": listingId])
    }
    func applyStagedCatalogue(stagedId: String, ackHighRisk: Bool) async throws -> VendorAppliedResult {
        try await rpc("apply_staged_catalogue_action", ["p_staged": stagedId, "p_ack_high_risk": ackHighRisk])
    }
    func undoCatalogueChange(logId: String) async throws -> VendorUndoResult {
        try await rpc("undo_catalogue_change", ["p_log": logId])
    }
    func askVendorAgent(listingId: String, text: String, voice: Bool, lang: String) async -> VendorAgentReply {
        guard enabled else { return VendorAgentReply(status: "unavailable", text: "Assistant isn't connected right now.") }
        let ctx: [String: Any] = ["active_role": "VENDOR", "active_listing_id": listingId, "lang": lang, "voice_lang": lang]
        let params: [String: Any?] = ["text": text, "route": "lite", "voice": voice, "context": ctx, "stream": false]
        do {
            let data = try await invoke("assistant", params, timeout: 45)
            guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return VendorAgentReply(status: "unavailable", text: "Couldn't reach Bucks Shop Assistant right now.")
            }
            return Self.parseVendorAgentReply(j)
        } catch BackendError.http(status: 401, _) {
            return VendorAgentReply(status: "unauthorized", text: "Please sign in again to use Bucks Shop Assistant.")
        } catch {
            return VendorAgentReply(status: "unavailable", text: "Couldn't reach Bucks Shop Assistant right now.")
        }
    }

    private static func parseVendorAgentReply(_ j: [String: Any]) -> VendorAgentReply {
        let status = j["status"] as? String ?? "unavailable"
        let rawText = (j["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        switch status {
        case "consent": text = rawText.isEmpty ? "Turn on Cloud AI in Settings to use voice updates." : rawText
        case "off": text = rawText.isEmpty ? "Cloud AI is currently turned off." : rawText
        case "minor": text = rawText.isEmpty ? "Cloud AI is only available for adult accounts." : rawText
        case "quota": text = rawText.isEmpty ? "You've reached today's assistant limit. It resets at midnight." : rawText
        case "busy": text = rawText.isEmpty ? "The assistant is busy right now. Please wait a moment and try again." : rawText
        case "slow": text = rawText.isEmpty ? "Too many requests — wait a moment and try again." : rawText
        case "blocked": text = rawText.isEmpty ? "I can't help with that request." : rawText
        case "unauthorized": text = rawText.isEmpty ? "Please sign in again to use Bucks Shop Assistant." : rawText
        case "unavailable": text = rawText.isEmpty ? "Couldn't reach Bucks Shop Assistant right now." : rawText
        default: text = rawText.isEmpty ? "Couldn't reach Bucks Shop Assistant right now." : rawText
        }
        var reply = VendorAgentReply(status: status, text: text)
        reply.route = j["route"] as? String ?? ""
        reply.needsClarification = j["needs_clarification"] as? Bool ?? false
        reply.choices = (j["choices"] as? [String] ?? []).filter { !$0.isEmpty }
        if let a = j["action"] as? [String: Any], let tool = a["tool"] as? String {
            reply.actionTool = tool
            reply.actionArgs = (a["args"] as? [String: Any] ?? [:]).mapValues { "\($0)" }
        }
        if let s = j["staged"] as? [String: Any], let sid = s["staged_id"] as? String, !sid.isEmpty {
            let rows = (s["diff_rows"] as? [[String: Any]] ?? []).enumerated().map { idx, r -> VendorDiffRow in
                func snap(_ d: [String: Any]?) -> VendorDiffSnapshot? {
                    guard let d else { return nil }
                    return VendorDiffSnapshot(price: d["price"] as? Int, mrp: d["mrp"] as? Int, stock: d["stock"] as? Int, inStock: d["in_stock"] as? Bool)
                }
                let op = r["op"] as? String ?? "UPDATE"
                let itemId = r["item_id"] as? String
                let name = r["name"] as? String ?? ""
                let unit = r["unit"] as? String ?? ""
                let afterSnap = snap(r["after"] as? [String: Any]) ?? VendorDiffSnapshot()
                let mrpKey = afterSnap.mrp.map(String.init) ?? ""
                return VendorDiffRow(
                    id: "\(idx)-\(op)-\(itemId ?? name)-\(unit)-\(mrpKey)",
                    op: op,
                    itemId: itemId,
                    name: name,
                    unit: unit,
                    before: snap(r["before"] as? [String: Any]),
                    after: afterSnap,
                    priceChangePct: (r["price_change_pct"] as? NSNumber)?.doubleValue,
                    highRisk: r["high_risk"] as? Bool ?? false
                )
            }
            reply.staged = VendorStagedDiff(
                stagedId: sid,
                summary: s["summary"] as? String ?? "",
                riskLevel: s["risk_level"] as? String ?? "LOW",
                riskReasons: s["risk_reasons"] as? [String] ?? [],
                itemCount: s["item_count"] as? Int ?? rows.count,
                diffRows: rows,
                expiresAt: s["expires_at"] as? String ?? ""
            )
        }
        if let d = j["daily_summary"] as? [String: Any] {
            var undo: VendorUndoBanner?
            if let u = d["last_undo"] as? [String: Any], let lid = u["log_id"] as? String, !lid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                undo = VendorUndoBanner(logId: lid, summary: u["summary"] as? String ?? "", itemCount: u["item_count"] as? Int ?? 0, undoUntil: u["undo_until"] as? String ?? "")
            }
            reply.dailySummary = VendorDailySummary(
                listingId: d["listing_id"] as? String ?? "",
                ordersToday: d["orders_today"] as? Int ?? 0,
                revenueToday: d["revenue_today"] as? Int ?? 0,
                pendingOrders: d["pending_orders"] as? Int ?? 0,
                activeOrders: d["active_orders"] as? Int ?? 0,
                deliveredToday: d["delivered_today"] as? Int ?? 0,
                cancelledToday: d["cancelled_today"] as? Int ?? 0,
                totalItems: d["total_items"] as? Int ?? 0,
                outOfStockCount: d["out_of_stock_count"] as? Int ?? 0,
                lowStockCount: d["low_stock_count"] as? Int ?? 0,
                lastUndo: undo
            )
        }
        reply.items = (j["vendor_items"] as? [[String: Any]] ?? []).compactMap { o in
            guard let id = o["id"] as? String else { return nil }
            return VendorAgentItem(id: id, name: o["name"] as? String ?? "", price: o["price"] as? Int ?? 0,
                                   unit: o["unit"] as? String ?? "", stock: o["stock"] as? Int, inStock: o["in_stock"] as? Bool ?? true)
        }
        return reply
    }
}
