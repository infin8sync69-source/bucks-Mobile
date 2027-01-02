import Foundation
import Observation

/// Switches for the server calls of backend Phase 1b, Phase 2 and global (docs/backend/PHASE_1b.md, PHASE_2.md, GLOBAL.md on
/// claude/backend-phases-81f119). Those functions are not on the live database yet, so every switch is **off by default** and each
/// one is separate from the glass UI switch. The server's `settings` table turns one on: a row `ios_<name>` with value 1.
///
/// A call behind a switch falls back to today's call when it fails (most likely because the function isn't there): `fallback`
/// runs the old call, and a "function not found" answer turns the switch off for the rest of the session.
@MainActor @Observable
public final class Features {
    public static let shared = Features()

    public enum Key: String, CaseIterable, Sendable {
        /// B1, B2: feed_v2 (synced only; sort and kind).
        case feedV2 = "ios_feed_v2"
        /// B3: explore_v2 (Nearby, Popular) and popular_pages_near.
        case exploreV2 = "ios_explore_v2"
        /// B4: sync auto-accept, personalised order (my_social_prefs / set_social_prefs) and page sync approval.
        case syncV2 = "ios_sync_v2"
        /// B5: person_trust and rate_buyer.
        case personTrust = "ios_person_trust"
        /// D1, D3, D4: search_v2 (local before shipped, open now, why).
        case searchV2 = "ios_search_v2"
        /// Phase 2: bookings with owners' offers (Send any size, rides and hire by offer).
        case bookings = "ios_bookings"
        /// Phase 2: owner rate cards, areas, vehicle uses and the fleet dashboard.
        case fleet = "ios_fleet"
        /// Global: countries, currencies, address formats, listing currency.
        case global = "ios_global"
        /// Social wave 1 (social_wave.sql; the same rows as Android): cards in chat and the share drawer, Save, Share to Moment.
        case socialCards = "social_cards_on"
        case postSaves = "post_saves_on"
        case shareToMoment = "share_to_moment_on"
        /// Social wave 1, Brief 2: Ask my Syncs (BackendAsks.swift).
        case socialAsks = "social_asks_on"
        /// Social wave 1, Brief 4: the on-device Scam Shield banner in chats (same row as Android).
        case scamShield = "scam_shield_on"
        /// Brief 3: making plans in chats (Plans.swift). A plan card still shows while it is 0.
        case chatPlans = "chat_plans_on"
        /// Social wave 2, Translate (Translate.swift; the same rows as Android): the master switch and one per language iOS has.
        case translate = "translate_on"
        case translateEn = "translate_en"
        case translateHi = "translate_hi"
        /// Nudity reports and chat media bans (nudity_flags.sql; the same row as Android): blur, Report nudity and the ban notice.
        case nudityFlags = "nudity_flags_on"
        /// Encrypted direct chats, Phase E1 (chat_e2ee.sql, E2ee.swift; same row as Android). 0 is also the kill switch.
        case chatE2ee = "chat_e2ee_on"
    }

    /// The raw names of the switches that are on (Translate's rules take them as plain strings, like Android's).
    public var onNames: Set<String> { Set(on.map(\.rawValue)) }

    public private(set) var on: Set<Key> = []
    private init() {}

    public func isOn(_ k: Key) -> Bool { on.contains(k) }

    /// Reads every switch in one request after sign-in. A failure leaves everything off.
    public func refresh() async {
        struct Row: Decodable { var key: String; var value: Double }
        let keys = Key.allCases.map(\.rawValue)
        guard let rows: [Row] = try? await Backend.shared.select("settings", filters: [.isIn("key", keys)]) else { return }
        on = Set(rows.filter { $0.value >= 1 }.compactMap { Key(rawValue: $0.key) })
    }

    /// For tests and the preview harness.
    public func set(_ k: Key, _ value: Bool) { if value { on.insert(k) } else { on.remove(k) } }

    /// True for PostgREST's "function not found" (404 / PGRST202): the server doesn't have the new function yet.
    public nonisolated static func isMissingFunction(_ error: Error) -> Bool {
        guard case let BackendError.http(status, body) = error else { return false }
        return status == 404 || body.contains("PGRST202") || body.contains("Could not find the function")
    }

    /// Runs `next` when the switch is on, else `today`. If `next` fails, `today` answers instead; a missing function also turns the
    /// switch off until the next launch.
    public func fallback<T>(_ k: Key, next: () async throws -> T, today: () async throws -> T) async throws -> T {
        guard isOn(k) else { return try await today() }
        do { return try await next() } catch is CancellationError { throw CancellationError() } catch {
            if Self.isMissingFunction(error) { on.remove(k) }
            return try await today()
        }
    }
}
