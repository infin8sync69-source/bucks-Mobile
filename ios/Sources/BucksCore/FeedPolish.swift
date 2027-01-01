import Foundation
import Observation

// Social wave 1, Brief 5 (docs/SOCIAL_WAVE.md): soft-launch polish rules both apps share. Android: ui/social/FeedPolish.kt and
// ui/social/PostActions.kt (PostSaves).

public enum FeedPolish {
    /// The short recommendation pill on Explore: "Zeenath" for one person, "Zeenath +2" for three. With no name to show (the server
    /// sent none) it is the count alone, "3". The ↑ arrow in front is drawn by the pill. The full sentence stays as its spoken label.
    public static func recommendPill(name: String?, count: Int) -> String? {
        guard count > 0 else { return nil }
        guard let first = name?.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init), !first.isEmpty else { return "\(count)" }
        return count == 1 ? first : "\(first) +\(count - 1)"
    }
}

/// Which Feed posts I've saved, for the Save button on each card. Cards ask for their post with `want`; the ids asked for within a
/// moment go to the server in one savedAmong call, so a page of 30 posts is one request, not 30. A new signed-in person starts empty.
@MainActor @Observable
public final class PostSaves {
    public static let shared = PostSaves()
    /// Post id -> saved. Missing: not known yet.
    public private(set) var saved: [String: Bool] = [:]
    @ObservationIgnored private var pending: [String] = []
    @ObservationIgnored private var owner: String?
    @ObservationIgnored private var loading = false

    public func want(me: String, id: String) {
        if owner != me { owner = me; saved = [:]; pending = [] }
        guard saved[id] == nil, !pending.contains(id) else { return }
        pending.append(id)
        guard !loading else { return }
        loading = true
        Task { @MainActor in
            defer { loading = false }
            while !pending.isEmpty {
                try? await Task.sleep(nanoseconds: 80_000_000)
                let ids = pending; pending = []
                // A failure leaves the ids unknown; the next card that asks tries again.
                if let on = try? await Backend.shared.savedAmong(me: me, ids: ids), owner == me { for i in ids { saved[i] = on.contains(i) } }
            }
        }
    }
    /// The share drawer and the card both change a save; each tells the other through this.
    public func set(_ id: String, _ on: Bool) { saved[id] = on }
}
