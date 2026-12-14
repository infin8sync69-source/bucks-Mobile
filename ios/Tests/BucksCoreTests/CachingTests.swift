import Foundation
import Testing
@testable import BucksCore

@Suite struct CachingTests {
    @Test func aStoredFileHasOneKeyWhateverItsToken() {
        let a = MediaCache.stableKey("https://x.supabase.co/storage/v1/object/sign/chat/c1/abc.jpg?token=AAA")
        #expect(a == "bucks-storage:chat/c1/abc.jpg")
        #expect(a == MediaCache.stableKey("https://x.supabase.co/storage/v1/object/sign/chat/c1/abc.jpg?token=BBB"))
        #expect(MediaCache.stableKey("https://x.supabase.co/storage/v1/object/public/avatars/u1/p.webp") == "bucks-storage:avatars/u1/p.webp")
        #expect(MediaCache.stableKey("https://example.com/photo.jpg") == nil)
        #expect(MediaCache.stableKey("https://x.supabase.co/storage/v1/object/sign/chat/") == nil)
    }

    @Test func aSignedLinkIsReusedUntilItIsNearlyOver() async throws {
        let links = SignedLinks(); let t0 = Date(timeIntervalSince1970: 0)
        let signs = CacheCounter()
        func at(_ minutes: Double) async throws -> URL {
            try await links.url(bucket: "chat", path: "p/a.jpg", now: t0.addingTimeInterval(minutes * 60)) { URL(string: "https://x/\(await signs.next())")! }
        }
        #expect(try await at(0).absoluteString == "https://x/1")
        #expect(try await at(44).absoluteString == "https://x/1")
        #expect(try await at(46).absoluteString == "https://x/2")
        await links.clear()
        #expect(try await at(47).absoluteString == "https://x/3")
    }

    @Test func mapAnswersAreKeptForAWhileAndFailuresAreNot() async {
        let now = CacheClock(); let asked = CacheCounter()
        let memo = Memo<String>(max: 2, ttl: 1) { now.date }
        #expect(await memo.of("a") { _ = await asked.next(); return nil } == nil)
        #expect(await memo.of("a") { _ = await asked.next(); return "x" } == "x")
        #expect(await memo.of("a") { _ = await asked.next(); return "y" } == "x")
        #expect(await asked.value == 2)
        now.advance(2)
        #expect(await memo.of("a") { "y" } == "y")
        memo.put("b", "b"); memo.put("c", "c")
        #expect(memo.get("a") == nil)   // only the two most recently used are kept
        #expect(MapServices.cell(LatLng(lat: 12.97161, lng: 77.59463)) == "12.9716,77.5946")
        #expect(MapServices.cell(LatLng(lat: 12.97161, lng: 77.59463)) == MapServices.cell(LatLng(lat: 12.97164, lng: 77.59458)))
    }

    @Test func aPictureIsFetchedOnceThenComesFromDisk() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bucks-images-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        ImageStub.hits = 0
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [ImageStub.self]
        let url1 = URL(string: "https://x.supabase.co/storage/v1/object/sign/posts/u1/pic.png?token=AAA")!
        let url2 = URL(string: "https://x.supabase.co/storage/v1/object/sign/posts/u1/pic.png?token=BBB")!
        let first = ImageStore(folder: folder, session: URLSession(configuration: c))
        #expect(await first.image(url1) != nil)
        #expect(first.kept(url2) != nil)                       // in memory under the file, not the token
        #expect(await first.image(url2) != nil)
        #expect(ImageStub.hits == 1)
        let second = ImageStore(folder: folder, session: URLSession(configuration: c))   // a new launch: memory is empty, disk is not
        #expect(second.kept(url2) == nil)
        #expect(await second.image(url2) != nil)
        #expect(ImageStub.hits == 1)
        await second.clear()
        #expect(await ImageStore(folder: folder, session: URLSession(configuration: c)).image(url1) != nil)
        #expect(ImageStub.hits == 2)
    }

    @Test func theOldestFilesGoWhenTheFolderIsFull() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bucks-trim-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (i, name) in ["old", "mid", "new"].enumerated() {
            let f = folder.appendingPathComponent(name)
            try Data(count: 1000).write(to: f)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1000 + i))], ofItemAtPath: f.path)
        }
        ImageStore.trim(folder, to: 2500)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) == ["mid", "new"])
    }
}

private actor CacheCounter { var value = 0; func next() -> Int { value += 1; return value } }
private final class CacheClock: @unchecked Sendable { private var t = Date(timeIntervalSince1970: 0); var date: Date { t }; func advance(_ s: TimeInterval) { t = t.addingTimeInterval(s) } }

/// Answers every request with a 1×1 PNG and counts the requests.
private final class ImageStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var hits = 0
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.hits += 1
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.png); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
