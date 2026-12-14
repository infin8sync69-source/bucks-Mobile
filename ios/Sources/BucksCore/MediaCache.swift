import Foundation
import CryptoKit
import SwiftUI
#if canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
#endif

// What the app keeps of the photos it has already fetched (port of Android's data/MediaCache.kt), so a feed, a chat or a Moment opened
// again shows at once and costs no data:
//  - signed links to private files (chat, posts, moments, docs) are reused for 45 minutes of their hour, not asked for on every view;
//  - pictures are kept in memory (decoded) and on disk under the file's own path, not its signed link: the link's token changes each
//    time it is signed, which made every view a fresh download, and SwiftUI's AsyncImage keeps nothing decoded, so a row scrolled back
//    into view flashed its placeholder.
// Every stored file has a random name and is never rewritten, so a kept copy cannot go out of date. Signing out clears all of it.
public enum MediaCache {
    static let signedFor: TimeInterval = 45 * 60
    static let diskBytes = 200 << 20

    /// "bucket/path" for a link to a file in Bucks' storage, signed or public, whatever its token; nil for any other address.
    /// (…/storage/v1/object/sign/<bucket>/<path>?token=…, …/storage/v1/object/public/<bucket>/<path>)
    public static func stableKey(_ url: String) -> String? {
        guard let at = url.range(of: "/storage/v1/object/") else { return nil }
        var rest = String(url[at.upperBound...])
        if let q = rest.firstIndex(where: { $0 == "?" || $0 == "#" }) { rest = String(rest[..<q]) }
        let path: Substring
        if rest.hasPrefix("sign/") { path = rest.dropFirst(5) } else if rest.hasPrefix("public/") { path = rest.dropFirst(7) } else { return nil }
        return path.contains("/") && !path.hasSuffix("/") ? "bucks-storage:" + path : nil
    }

    /// Forgets every signed link and deletes the kept pictures: the next person on this phone starts with nothing of the last.
    public static func clear() async {
        await SignedLinks.shared.clear()
        await ImageStore.shared.clear()
    }
}

/// Signed links already made, by "bucket/path".
public actor SignedLinks {
    public static let shared = SignedLinks()
    private var links: [String: (url: URL, until: Date)] = [:]
    /// The link made earlier while it has at least 15 minutes left, else a new one from `sign`.
    public func url(bucket: String, path: String, now: Date = Date(), sign: @Sendable () async throws -> URL) async throws -> URL {
        let key = bucket + "/" + path
        if let hit = links[key], now < hit.until { return hit.url }
        let url = try await sign()
        if links.count > 2_000 { links = links.filter { $0.value.until > now } }
        if links.count > 2_000 { links.removeAll() }
        links[key] = (url, now.addingTimeInterval(MediaCache.signedFor))
        return url
    }
    public func clear() { links.removeAll() }
}

/// Pictures in memory and on disk. Memory is read synchronously (a view shows a kept picture in its first frame); the rest is async.
public actor ImageStore {
    public static let shared = ImageStore()
    private final class Box: @unchecked Sendable { let image: PlatformImage; init(_ i: PlatformImage) { image = i } }
    /// NSCache is safe to use from any thread; this only tells the compiler so.
    private final class Memory: @unchecked Sendable {
        private let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.totalCostLimit = 96 << 20; return c }()
        func object(forKey k: NSString) -> Box? { cache.object(forKey: k) }
        func setObject(_ b: Box, forKey k: NSString, cost: Int) { cache.setObject(b, forKey: k, cost: cost) }
        func removeAllObjects() { cache.removeAllObjects() }
    }
    private nonisolated let memory = Memory()
    private var loading: [String: Task<Box?, Never>] = [:]
    private var trimmed = false
    private let folder: URL
    private let session: URLSession

    init(folder: URL? = nil, session: URLSession = .shared) {
        self.folder = folder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("bucks-images", isDirectory: true)
        self.session = session
    }

    static func key(_ url: URL) -> String { MediaCache.stableKey(url.absoluteString) ?? url.absoluteString }
    private nonisolated func file(_ key: String) -> URL {
        folder.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    /// A picture already in memory, without waiting.
    public nonisolated func kept(_ url: URL) -> PlatformImage? { memory.object(forKey: Self.key(url) as NSString)?.image }

    /// The picture at `url`: from memory, else from disk, else fetched (once, however many views ask) and kept. nil when it can't be had.
    public func image(_ url: URL) async -> PlatformImage? {
        let key = Self.key(url)
        if let hit = memory.object(forKey: key as NSString) { return hit.image }
        if let running = loading[key] { return await running.value?.image }
        // Only Bucks' own stored files go to disk here: they never change. Anything else is left to the system's own HTTP cache.
        let path = MediaCache.stableKey(url.absoluteString) == nil ? nil : file(key)
        let session = session, folder = folder
        let task = Task.detached(priority: .userInitiated) { () -> Box? in
            if let path, let data = try? Data(contentsOf: path), let image = Self.decode(data) {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)   // last used, for trimming
                return Box(image)
            }
            guard let (data, resp) = try? await session.data(from: url), (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? true,
                  let image = Self.decode(data) else { return nil }
            if let path {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? data.write(to: path, options: .atomic)
            }
            return Box(image)
        }
        loading[key] = task
        let box = await task.value
        loading[key] = nil
        if let box { memory.setObject(box, forKey: key as NSString, cost: Self.cost(box.image)) }
        if !trimmed { trimmed = true; let folder = folder; Task.detached(priority: .utility) { Self.trim(folder, to: MediaCache.diskBytes) } }
        return box?.image
    }

    public func clear() {
        loading.values.forEach { $0.cancel() }; loading.removeAll(); memory.removeAllObjects()
        try? FileManager.default.removeItem(at: folder)
    }

    private static func decode(_ data: Data) -> PlatformImage? {
        #if canImport(UIKit)
        guard let i = UIImage(data: data) else { return nil }
        return i.preparingForDisplay() ?? i   // decoded here, off the main thread, so the first frame it appears in doesn't stall
        #else
        return NSImage(data: data)
        #endif
    }
    private static func cost(_ i: PlatformImage) -> Int {
        #if canImport(UIKit)
        return Int(i.size.width * i.scale * i.size.height * i.scale) * 4
        #else
        return Int(i.size.width * i.size.height) * 4
        #endif
    }
    /// Deletes the least recently used files until the folder is under `limit` bytes.
    static func trim(_ folder: URL, to limit: Int) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        var rows = files.compactMap { f -> (URL, Int, Date)? in
            guard let v = try? f.resourceValues(forKeys: Set(keys)), let size = v.fileSize else { return nil }
            return (f, size, v.contentModificationDate ?? .distantPast)
        }
        var total = rows.reduce(0) { $0 + $1.1 }
        guard total > limit else { return }
        rows.sort { $0.2 < $1.2 }
        for r in rows where total > limit { try? FileManager.default.removeItem(at: r.0); total -= r.1 }
    }
}

/// AsyncImage with a memory: the same call shapes, but a picture seen before is there in the first frame.
public struct CachedImage<Content: View>: View {
    private let url: URL?
    private let content: (AsyncImagePhase) -> Content
    @State private var phase: AsyncImagePhase
    @State private var shown: URL?

    public init(url: URL?, @ViewBuilder content: @escaping (AsyncImagePhase) -> Content) {
        self.url = url; self.content = content
        let kept = url.flatMap { ImageStore.shared.kept($0) }
        _phase = State(initialValue: kept.map { .success(Image(platform: $0)) } ?? .empty)
        _shown = State(initialValue: kept == nil ? nil : url)
    }
    public var body: some View {
        content(url == shown ? phase : (url.flatMap { ImageStore.shared.kept($0) }.map { .success(Image(platform: $0)) } ?? .empty))
            .task(id: url) {
                guard let url else { phase = .empty; shown = nil; return }
                if shown == url, case .success = phase { return }
                if let kept = ImageStore.shared.kept(url) { phase = .success(Image(platform: kept)); shown = url; return }
                phase = .empty; shown = url
                let image = await ImageStore.shared.image(url)
                if Task.isCancelled { return }
                phase = image.map { .success(Image(platform: $0)) } ?? .failure(URLError(.cannotDecodeContentData))
            }
    }
}
extension CachedImage {
    public init<I: View, P: View>(url: URL?, @ViewBuilder content: @escaping (Image) -> I, @ViewBuilder placeholder: @escaping () -> P) where Content == _ConditionalContent<I, P> {
        self.init(url: url) { phase in if let image = phase.image { content(image) } else { placeholder() } }
    }
}
extension Image {
    init(platform image: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: image)
        #else
        self.init(nsImage: image)
        #endif
    }
}

/// Answers kept in memory for a while (MapServices): only real answers; "couldn't reach the server" is always asked again.
final class Memo<V: Sendable>: @unchecked Sendable {
    private let max: Int, ttl: TimeInterval, clock: @Sendable () -> Date
    private let lock = NSLock()
    private var map: [String: (value: V, at: Date, used: UInt64)] = [:]
    private var tick: UInt64 = 0
    init(max: Int, ttl: TimeInterval, clock: @escaping @Sendable () -> Date = { Date() }) { self.max = max; self.ttl = ttl; self.clock = clock }
    func get(_ key: String) -> V? {
        lock.lock(); defer { lock.unlock() }
        guard let hit = map[key] else { return nil }
        guard clock().timeIntervalSince(hit.at) < ttl else { map[key] = nil; return nil }
        tick += 1; map[key]?.used = tick
        return hit.value
    }
    func put(_ key: String, _ value: V) {
        lock.lock(); defer { lock.unlock() }
        tick += 1; map[key] = (value, clock(), tick)
        if map.count > max, let oldest = map.min(by: { $0.value.used < $1.value.used })?.key { map[oldest] = nil }
    }
    func of(_ key: String, _ load: () async -> V?) async -> V? {
        if let hit = get(key) { return hit }
        guard let v = await load() else { return nil }
        put(key, v); return v
    }
}
