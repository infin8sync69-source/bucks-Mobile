import Foundation
import Observation
import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// "now", "2m", "3h", "Yesterday", "12 Mar" from an ISO timestamp (ago() in CloudSocialScreens.kt); "" when it can't be read.
public func feedAgo(_ iso: String, now: Date = Date()) -> String {
    var s = iso.replacingOccurrences(of: " ", with: "T")
    if !(s.hasSuffix("Z") || s.contains("+")) { s += "Z" }
    let plain = ISO8601DateFormatter()
    let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard let t = plain.date(from: s) ?? fractional.date(from: s) else { return "" }
    let secs = max(0, Int(now.timeIntervalSince(t)))
    switch secs {
    case ..<60: return "now"
    case ..<3600: return "\(secs / 60)m"
    case ..<86400: return "\(secs / 3600)h"
    case ..<172800: return "Yesterday"
    default:
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d MMM"
        return f.string(from: t)
    }
}

/// "3.2 MB", "420 KB", "90 B"; "" for nothing.
public func humanFileSize(_ bytes: Int) -> String {
    if bytes >= 1_048_576 { return String(format: "%.1f MB", Double(bytes) / 1_048_576) }
    if bytes >= 1024 { return "\(bytes / 1024) KB" }
    return bytes > 0 ? "\(bytes) B" : ""
}

/// One photo or video of a post: its path in the posts bucket, its mime type, and optional poster JPEG path.
public struct PostMediaItem: Hashable, Sendable {
    public var path: String
    public var mime: String
    public var poster: String
    public var isVideo: Bool { mime.hasPrefix("video/") || path.lowercased().hasSuffix(".mp4") }
    public init(path: String, mime: String, poster: String = "") {
        self.path = path; self.mime = mime; self.poster = poster
    }
}

/// The attachments of a post row, in order; entries without a path are dropped (PostMedia in CloudSocialScreens.kt).
public func postMediaItems(_ media: [JSONValue]) -> [PostMediaItem] {
    media.compactMap { v in
        guard case .object(let o) = v, case .string(let path)? = o["path"], !path.isEmpty else { return nil }
        var mime = ""
        if case .string(let m)? = o["mime"] { mime = m }
        var poster = ""
        if case .string(let p)? = o["poster"] { poster = p }
        return PostMediaItem(path: path, mime: mime, poster: poster)
    }
}

/// Port of the feed and Moments half of the Android `Social` state holder: the feed, posts, votes, comments and the Moments tray.
/// Every action reports a failure as a toast.
@MainActor @Observable
public final class FeedStore {
    @ObservationIgnored public unowned let session: AppSession
    public init(session: AppSession) { self.session = session }

    public private(set) var feed: [FeedRow] = []
    public private(set) var feedEnd = false
    public private(set) var tray: [TrayRow] = []
    /// People whose Moments I've hidden from my tray.
    public private(set) var mutedMoments: [ProfileRow] = []
    /// True while a photo or file is uploading.
    public private(set) var busy = false
    /// Guards a single in-flight Moment reply against double-taps creating duplicate DMs.
    public private(set) var replyingMoment = false

    /// The Moments bucket's limit.
    public static let maxVideoBytes = 30 * 1024 * 1024
    /// The posts bucket's limit.
    public static let maxPostVideoBytes = 30 * 1024 * 1024
    private static let pageSize = 30

    @ObservationIgnored private var loadingMore = false
    /// Posts whose vote is on its way; a second tap meanwhile would count the same vote twice.
    @ObservationIgnored private var voting = Set<String>()

    private var me: String? { session.me?.id }
    private var here: LatLng { session.here }

    private func report(_ e: Error) { if !(e is CancellationError) { session.toast(friendlyError(e)) } }

    /// Forgets everything (signing out).
    public func clear() { feed = []; feedEnd = false; tray = []; mutedMoments = [] }

    // MARK: names

    public func nameOf(_ id: String) -> String { session.names[id] ?? "…" }
    /// Names and profile pictures together (SocialStore.namesFor), so every avatar on a post, comment or Moment can show its photo
    /// (Brief 5: this used to load names only, and the Feed never asked, so Feed cards fell back to initials).
    public func namesFor(_ ids: [String]) async { await session.social.namesFor(ids) }

    // MARK: feed

    /// Phase 1b (B2, feed_v2 switch): the Feed's order and kind. Newest / All is today's Feed.
    public var sort: FeedSort = .newest
    public var kind: FeedKind = .all
    /// True when the rows came from feed_v2 (synced people and pages only, B1); false when they came from today's feed().
    public private(set) var syncedOnly = false

    /// One page of the Feed: feed_v2 behind its switch, today's feed() otherwise (and whenever feed_v2 fails).
    private func page(before: String?, offset: Int) async throws -> [FeedRow] {
        var usedNext = false
        let rows = try await Features.shared.fallback(.feedV2, next: {
            let r = try await Backend.shared.feedV2(sort: sort, kind: kind, before: sort == .newest ? before : nil, offset: sort == .newest ? 0 : offset)
            usedNext = true; return r
        }, today: { try await Backend.shared.feed(at: here, before: before) })
        syncedOnly = usedNext
        return rows
    }

    public func refreshFeed() async {
        do { feed = try await page(before: nil, offset: 0); feedEnd = feed.count < Self.pageSize } catch { report(error); return }
        await namesFor(feed.map(\.authorId))
        await refreshTray()
    }
    public func loadMoreFeed() async {
        // A second tap while a page is on its way would fetch the same page twice and show every post in it twice.
        guard let last = feed.last, !loadingMore else { return }
        loadingMore = true; defer { loadingMore = false }
        do {
            let more = try await page(before: last.createdAt, offset: feed.count)
            let known = Set(feed.map(\.id))
            feed += more.filter { !known.contains($0.id) }
            feedEnd = more.count < Self.pageSize
            await namesFor(more.map(\.authorId))
        } catch { report(error) }
    }

    /// Uploads the attachments to the posts bucket (plus a JPEG poster frame for each video), then writes the post.
    /// True once the post is up; a failed post is reported and answers false, so the composer can keep the words.
    @discardableResult
    public func post(body: String, media: [Picked], visibility: String, area: String, listingId: String? = nil, isAsk: Bool = false) async -> Bool {
        guard let me else { return false }
        busy = true; defer { busy = false }
        do {
            var paths: [(path: String, mime: String)] = []
            var posters: [String: String] = [:]
            for f in media {
                let path = "\(me)/\(f.objectName())"
                try await Backend.shared.upload(bucket: "posts", path: path, data: f.data, contentType: f.mime)
                paths.append((path, f.mime))
                if f.isVideo, let jpg = await Self.videoPosterJPEG(data: f.data) {
                    let base = (path as NSString).deletingPathExtension
                    let posterPath = "\(base)-poster.jpg"
                    if (try? await Backend.shared.upload(bucket: "posts", path: posterPath, data: jpg, contentType: "image/jpeg")) != nil {
                        posters[path] = posterPath
                    }
                }
            }
            try await Backend.shared.post(me: me, body: body, media: paths, visibility: visibility, at: here, area: area, listingId: listingId, posters: posters, isAsk: isAsk)
            session.toast("Posted.")
        } catch { report(error); return false }
        await refreshFeed()
        return true
    }

    /// Extracts a JPEG poster frame (~1 s into the clip) on device so Explore & Feed show instant video thumbnails.
    public static func videoPosterJPEG(data: Data, maxPx: CGFloat = 960) async -> Data? {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("poster_\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? data.write(to: tmp, options: .atomic)) != nil else { return nil }
        let asset = AVURLAsset(url: tmp)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxPx, height: maxPx)
        let seconds = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        let at = CMTime(seconds: seconds > 1.2 ? 1.0 : (seconds > 0.3 ? 0.2 : 0), preferredTimescale: 600)
        guard let cg = try? await gen.image(at: at).image else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    public func deletePost(_ id: String) async {
        do { try await Backend.shared.deletePost(id); feed.removeAll { $0.id == id } } catch { report(error) }
    }
    /// QA BUG-041: my post's words can be changed after posting. True when saved.
    @discardableResult public func editPost(_ id: String, body: String) async -> Bool {
        do { try await Backend.shared.editPost(id, body: body) } catch { report(error); return false }
        if let i = feed.firstIndex(where: { $0.id == id }) { feed[i].body = body }
        session.toast("Post updated.")
        return true
    }
    /// QA BUG-041: my comment, or one on my post, can be removed. True when removed.
    @discardableResult public func deleteComment(postId: String, _ id: String) async -> Bool {
        do { try await Backend.shared.deleteComment(id) } catch { report(error); return false }
        if let i = feed.firstIndex(where: { $0.id == postId }) { feed[i].comments = max(0, feed[i].comments - 1) }
        session.toast("Comment deleted.")
        return true
    }

    /// Tapping the vote I already gave takes it back.
    public func vote(_ postId: String, _ v: Int) async {
        guard let me, let cur = feed.first(where: { $0.id == postId }), voting.insert(postId).inserted else { return }
        defer { voting.remove(postId) }
        let prev = cur.myVote ?? 0, next = prev == v ? 0 : v
        do { try await Backend.shared.vote(postId: postId, me: me, vote: next) } catch { report(error); return }
        guard let i = feed.firstIndex(where: { $0.id == postId }) else { return }
        feed[i].myVote = next == 0 ? nil : next
        feed[i].up += (next == 1 ? 1 : 0) - (prev == 1 ? 1 : 0)
        feed[i].down += (next == -1 ? 1 : 0) - (prev == -1 ? 1 : 0)
    }

    public func comments(_ postId: String) async throws -> [CommentRow] {
        let rows = try await Backend.shared.comments(postId: postId)
        await namesFor(rows.map(\.authorId))
        return rows
    }
    /// Returns true when the comment was saved.
    @discardableResult
    public func comment(_ postId: String, _ body: String) async -> Bool {
        guard let me else { return false }
        do {
            try await Backend.shared.comment(postId: postId, me: me, body: body)
            if let i = feed.firstIndex(where: { $0.id == postId }) { feed[i].comments += 1 }
            return true
        } catch { report(error); return false }
    }

    /// One post for the detail screen: nil when it was deleted or I can't see it; throws when it couldn't be loaded.
    public func post(id: String) async throws -> PostRow? {
        guard let p = try await Backend.shared.postById(id) else { return nil }
        await namesFor([p.authorId])
        return p
    }

    // MARK: moments

    public func refreshTray() async {
        do { tray = try await Backend.shared.momentsTray(at: here) } catch { report(error); return }
        await namesFor(tray.map(\.authorId))
    }

    /// Photos (re-encoded by the picker) or MP4 videos up to `maxVideoBytes`, the bucket's limit. Returns true once shared.
    @discardableResult
    public func postMoment(_ f: Picked, caption: String, audience: String) async -> Bool {
        guard let me else { return false }
        if f.isVideo && f.data.count > Self.maxVideoBytes { session.toast("Videos up to 30 MB. Pick a shorter one."); return false }
        if f.isVideo && f.mime != "video/mp4" { session.toast("Only MP4 videos can be shared."); return false }
        busy = true; defer { busy = false }
        do {
            let path = "\(me)/\(f.objectName())"
            try await Backend.shared.upload(bucket: "moments", path: path, data: f.data, contentType: f.mime)
            try await Backend.shared.postMoment(me: me, mediaPath: path, type: f.isVideo ? "VIDEO" : "IMAGE", caption: caption, audience: audience, at: here)
            session.toast("Your moment is up for 24 hours.")
        } catch { report(error); return false }
        await refreshTray()
        return true
    }

    /// Opening (not just listing) grants access to nearby moments from people I'm not synced with, so their media can be signed.
    public func momentsOf(_ author: String) async throws -> [(moment: MomentRow, url: URL)] {
        let rows = try await Backend.shared.openMoments(author: author, at: here)
        var out: [(moment: MomentRow, url: URL)] = []
        for m in rows { out.append((m, try await Backend.shared.signedURL(bucket: "moments", path: m.mediaPath))) }
        return out
    }
    public func viewMoment(_ id: String, reaction: String? = nil) async {
        do { try await Backend.shared.viewMoment(id, reaction: reaction); if let reaction { session.toast("Sent \(reaction)") } } catch { report(error) }
    }
    /// Sends a reply to the author as a chat message; `onOpen` gets the conversation id.
    public func replyToMoment(_ id: String, body: String, onOpen: @escaping (String) -> Void) async {
        guard !replyingMoment else { return }
        replyingMoment = true
        defer { replyingMoment = false }
        do {
            let conv = try await Backend.shared.replyToMoment(id, body: body)
            session.toast("Reply sent to inbox.")
            await session.chat.refreshInboxNow()
            onOpen(conv)
        } catch is CancellationError {} catch { report(error) }
    }
    public func momentViewers(_ id: String) async throws -> [ViewerRow] { try await Backend.shared.momentViewers(id) }
    public func deleteMoment(_ id: String) async {
        do { try await Backend.shared.deleteMoment(id) } catch { report(error); return }
        await refreshTray()
    }
    public func muteMoments(_ author: String, on: Bool) async {
        guard let me else { return }
        do { try await Backend.shared.muteMoments(me: me, other: author, on: on) } catch { report(error); return }
        session.toast(on ? "\(nameOf(author))'s moments are hidden. Unmute from the Moments row's More button." : "Unmuted.")
        await refreshTray(); await refreshMutedMoments()
    }
    public func refreshMutedMoments() async {
        do {
            let rows = try await Backend.shared.momentMutes()
            let people = try await Backend.shared.profiles(rows.map(\.mutedId))
            for p in people { session.names[p.id] = p.name }
            mutedMoments = people
        } catch { report(error) }
    }

    /// My default audience for a new Moment (privacy setting), "SYNCED" until I save one.
    public var defaultAudience: String { session.social.settings?.momentsAudience ?? "SYNCED" }
}
