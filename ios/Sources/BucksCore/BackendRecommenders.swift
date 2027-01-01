import Foundation

/// One person who recommended (↑) a post; post_recommenders names only adults I sync with (post_recommenders.sql).
public struct Recommender: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var shortCode: String?
    public var photoUrl: String?
}

/// How many others to mention after the named people and me: never below zero (counts can lag a vote).
public func recommendersOthersCount(up: Int, named: Int, iRecommended: Bool) -> Int { max(0, up - named - (iRecommended ? 1 : 0)) }

extension Backend {
    /// Who recommended a post. Throws when the server doesn't have post_recommenders yet; the sheet then shows the count only.
    public func postRecommenders(_ postId: String) async throws -> [Recommender] {
        try await rpcList("post_recommenders", ["p_post": postId])
    }
}
