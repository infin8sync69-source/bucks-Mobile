import Foundation

/// The Feed's filter chips (owner decision, SOCIAL_AND_ALGORITHMS_AUDIT §6.3): Newest (default), Most recommended, Videos, Images,
/// Files. The server's `feed()` has no sort or kind parameter yet, so these work on the posts already loaded: a stop-gap until the
/// backend takes them. "Load more" still pages by time, so "Most recommended" orders what has been loaded, not every post.
public enum FeedFilter: String, CaseIterable, Sendable {
    case newest, mostRecommended, videos, images, files

    public var label: String {
        switch self {
        case .newest: "Newest"
        case .mostRecommended: "Most recommended"
        case .videos: "Videos"
        case .images: "Images"
        case .files: "Files"
        }
    }

    public enum MediaKind: Sendable { case image, video, file }

    /// What one attachment is: its mime type first, else the file extension.
    public static func kind(of media: JSONValue) -> MediaKind {
        let mime = (media["mime"]?.string ?? "").lowercased()
        if mime.hasPrefix("video/") { return .video }
        if mime.hasPrefix("image/") { return .image }
        let ext = (media["path"]?.string ?? "").split(separator: ".").last.map { $0.lowercased() } ?? ""
        if ["mp4", "mov", "m4v", "webm"].contains(ext) { return .video }
        if ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif"].contains(ext) { return .image }
        return .file
    }

    /// The loaded posts as this chip shows them. Newest keeps the server's order (newest first).
    public func apply(_ rows: [FeedRow]) -> [FeedRow] {
        switch self {
        case .newest: return rows
        case .mostRecommended:
            // Net recommendations (↑ minus ↓), then more votes, then newer; stable for equal posts.
            return rows.enumerated().sorted { a, b in
                let na = a.element.up - a.element.down, nb = b.element.up - b.element.down
                if na != nb { return na > nb }
                let va = a.element.up + a.element.down, vb = b.element.up + b.element.down
                if va != vb { return va > vb }
                return a.offset < b.offset
            }.map(\.element)
        case .videos: return rows.filter { $0.media.contains { Self.kind(of: $0) == .video } }
        case .images: return rows.filter { $0.media.contains { Self.kind(of: $0) == .image } }
        case .files: return rows.filter { $0.media.contains { Self.kind(of: $0) == .file } }
        }
    }
}
