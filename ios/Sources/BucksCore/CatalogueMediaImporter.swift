import Foundation
#if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import ImageIO
import UniformTypeIdentifiers
#endif

public enum ImageIngestResult: Sendable {
    case ready(MediaPhoto)
    case failed(String)
}

/// Downloads external HTTPS / Google Drive / Dropbox image URLs, validates image bytes, compresses to <=1600 px JPEG
/// (under the 5 MB listing-media limit), and uploads into `listing-media/<listingId>/`. Mirrors `CatalogueMediaImporter.kt`.
public enum CatalogueMediaImporter {
    private static let maxDownloadBytes = 15 * 1024 * 1024
    private static let maxBucketBytes = 5 * 1024 * 1024
    private static let maxPx = 1600

    public static func candidateFetchUrls(for rawUrl: String) -> [String] {
        let u = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = extractDriveFileId(u) {
            return [
                "https://lh3.googleusercontent.com/d/\(id)=w\(maxPx)",
                "https://drive.google.com/uc?export=download&id=\(id)",
            ]
        }
        if u.lowercased().contains("dropbox.com") {
            let fixed = u.replacingOccurrences(of: #"([?&])dl=0(&|$)"#, with: "$1raw=1$2", options: .regularExpression)
            if fixed != u { return [fixed] }
            if !u.lowercased().contains("raw=1") {
                return [u + (u.contains("?") ? "&" : "?") + "raw=1"]
            }
        }
        return [u]
    }

    private static func extractDriveFileId(_ url: String) -> String? {
        let lower = url.lowercased()
        let full = NSRange(url.startIndex..<url.endIndex, in: url)
        for pattern in [
            #"drive\.google\.com/file/d/([A-Za-z0-9_-]+)"#,
            #"drive\.google\.com/(?:thumbnail|open|uc)\?[^\s]*\bid=([A-Za-z0-9_-]+)"#,
            #"[?&]id=([A-Za-z0-9_-]+)"#,
        ] {
            if pattern.hasPrefix("[?&]") && !lower.contains("drive.google.com") { continue }
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: url, options: [], range: full),
                  m.numberOfRanges > 1,
                  let r = Range(m.range(at: 1), in: url) else { continue }
            let id = String(url[r])
            if !id.isEmpty { return id }
        }
        return nil
    }

    @MainActor
    public static func resolveAndUpload(
        rawUrl: String,
        listingId: String,
        cache: inout [String: MediaPhoto]
    ) async -> ImageIngestResult {
        let clean = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hit = cache[clean] { return .ready(hit) }
        if CatalogueCsv.isAlreadyHostedUrl(clean, listingId: listingId) {
            let media = MediaPhoto(url: clean)
            cache[clean] = media
            return .ready(media)
        }
        var lastError = "Could not download image"
        for target in candidateFetchUrls(for: clean) {
            switch await fetchAndOptimize(target) {
            case .ok(let picked):
                do {
                    let uploadedUrl = try await Backend.shared.uploadListingMedia(listingId: listingId, photo: picked)
                    let media = MediaPhoto(url: uploadedUrl)
                    cache[clean] = media
                    return .ready(media)
                } catch {
                    return .failed("Upload failed: \(friendlyError(error))")
                }
            case .err(let msg):
                lastError = msg
            }
        }
        return .failed(lastError)
    }

    private enum FetchOutcome {
        case ok(Picked)
        case err(String)
    }

    private static func fetchAndOptimize(_ urlStr: String) async -> FetchOutcome {
        guard let url = URL(string: urlStr) else { return .err("Malformed URL") }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("BucksApp/1.0", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return .err("No HTTP response") }
            guard (200...299).contains(http.statusCode) else { return .err("HTTP \(http.statusCode)") }
            let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if ct.contains("text/html") || ct.contains("application/json") {
                if urlStr.contains("drive.google.com") || urlStr.contains("googleusercontent.com") {
                    return .err("Google Drive link is private or not an image (enable 'Anyone with the link can view')")
                }
                return .err("URL returned a webpage instead of an image")
            }
            if data.count > maxDownloadBytes { return .err("Image exceeds 15 MB download limit") }
            guard let jpeg = reencodeJpeg(data) else { return .err("File is not a readable image (JPG/PNG/WebP)") }
            if jpeg.count > maxBucketBytes { return .err("Compressed image still exceeds 5 MB limit") }
            return .ok(Picked(data: jpeg, name: "csv-item.jpg", mime: "image/jpeg"))
        } catch {
            return .err(error.localizedDescription)
        }
    }

    private static func reencodeJpeg(_ raw: Data) -> Data? {
        #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        guard let src = CGImageSourceCreateWithData(raw as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPx,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: Upload.jpegQuality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
        #else
        return nil
        #endif
    }
}
