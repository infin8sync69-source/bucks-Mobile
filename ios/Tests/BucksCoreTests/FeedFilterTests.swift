import Foundation
import Testing
@testable import BucksCore

/// The Feed's filter chips work on the loaded page (no server sort or kind yet).
struct FeedFilterTests {
    private func row(_ id: String, up: Int, down: Int, media: [[String: String]]) throws -> FeedRow {
        let json: [String: Any] = ["id": id, "author_id": "u1", "author_name": "A", "author_code": "C", "body": "", "media": media, "visibility": "LOCAL",
                                   "area": "", "up": up, "down": down, "comments": 0, "created_at": "2026-12-01T10:00:00+00:00", "synced": true]
        return try Backend.decoder.decode(FeedRow.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func chipsFilterAndSortTheLoadedPosts() throws {
        let text = try row("t", up: 1, down: 0, media: [])
        let photo = try row("p", up: 9, down: 1, media: [["path": "u1/a.jpg", "mime": "image/jpeg"]])
        let clip = try row("v", up: 3, down: 0, media: [["path": "u1/b.mp4"]])
        let doc = try row("d", up: 8, down: 0, media: [["path": "u1/c.pdf", "mime": "application/pdf"]])
        let all = [text, photo, clip, doc]
        #expect(FeedFilter.allCases.map(\.label) == ["Newest", "Most recommended", "Videos", "Images", "Files"])
        #expect(FeedFilter.newest.apply(all).map(\.id) == ["t", "p", "v", "d"])
        #expect(FeedFilter.mostRecommended.apply(all).map(\.id) == ["p", "d", "v", "t"])
        #expect(FeedFilter.videos.apply(all).map(\.id) == ["v"])
        #expect(FeedFilter.images.apply(all).map(\.id) == ["p"])
        #expect(FeedFilter.files.apply(all).map(\.id) == ["d"])
    }
}
