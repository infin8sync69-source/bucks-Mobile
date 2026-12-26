import SwiftUI
import BucksCore
import AVKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A post's photos and video: one fills the width, several scroll sideways. Tapping any photo or video opens the unified
/// swipeable full-screen gallery viewer; videos show their server-stored poster JPEG (or disk-cached extracted frame) and
/// play inline with full transport controls.
struct PostMediaView: View {
    let media: [JSONValue]
    @Environment(\.openMedia) private var openMedia
    var body: some View {
        let items = postMediaItems(media)
        if !items.isEmpty {
            let refs = items.map { AttachmentRef(bucket: "posts", path: $0.path, mime: $0.isVideo ? "video/mp4" : ($0.mime.isEmpty ? "image/jpeg" : $0.mime)) }
            let row = HStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.element.path) { idx, item in
                    Group {
                        if item.isVideo {
                            PostVideo(path: item.path, posterPath: item.poster) {
                                openMedia?(.post(items: refs, start: idx))
                            }
                        } else {
                            Button { openMedia?(.post(items: refs, start: idx)) } label: {
                                Color.clear
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .overlay { SignedImage(bucket: "posts", path: item.path) }
                                    .clipped()
                            }
                            .buttonStyle(.plain).accessibilityLabel("Photo").accessibilityHint("Opens full screen")
                        }
                    }
                    .frame(width: items.count == 1 ? nil : 280, height: 260)
                    .frame(maxWidth: items.count == 1 ? .infinity : nil)
                    .clipShape(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous))
                }
            }
            Group {
                if items.count > 1 { ScrollView(.horizontal, showsIndicators: false) { row } } else { row }
            }.padding(.top, 10)
        }
    }
}

/// A post's video. Before it plays: prefers the server-stored poster JPEG (zero video bytes downloaded!), otherwise falls back to a
/// disk-cached frame extracted from the clip. Tapped: plays inline with custom auto-hiding transport controls and a full-screen button.
struct PostVideo: View {
    let path: String
    var posterPath: String = ""
    var onFullscreen: (() -> Void)? = nil
    @State private var poster: CGImage?
    @State private var duration: String?
    @State private var videoURL: URL?
    @State private var starting = false

    var body: some View {
        ZStack {
            Color.black
            if let videoURL {
                MomentVideo(url: videoURL, paused: false, loop: true, showControls: true, onFullscreen: onFullscreen)
            } else {
                if !posterPath.isEmpty {
                    SignedImage(bucket: "posts", path: posterPath)
                } else if let poster {
                    Color.clear.overlay { Image(decorative: poster, scale: 1).resizable().scaledToFill() }.clipped()
                }
                Button(action: start) {
                    ZStack {
                        Color.clear
                        if starting { BucksLoader(color: .white) }
                        else {
                            Image(systemName: "play.fill").font(.system(size: 24)).foregroundStyle(.white)
                                .frame(width: 60, height: 60).background(Circle().fill(.black.opacity(0.5)))
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let duration {
                            Text(duration).bucks(.labelMedium).monospacedDigit().foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(.black.opacity(0.55))).padding(10)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(duration.map { "Play video, \($0)" } ?? "Play video")
            }
            if videoURL == nil, let onFullscreen {
                VStack {
                    HStack {
                        Spacer()
                        Button(action: onFullscreen) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 34, height: 34).background(Circle().fill(.black.opacity(0.5)))
                        }.buttonStyle(.plain).padding(8).accessibilityLabel("Open video full screen")
                    }
                    Spacer()
                }
            }
        }
        .clipped()
        .task(id: path) {
            if posterPath.isEmpty { await loadPoster() }
        }
    }

    private func start() {
        guard !starting else { return }
        starting = true
        Task {
            if let url = try? await Backend.shared.signedURL(bucket: "posts", path: path) {
                videoURL = url
            }
            starting = false
        }
    }

    private func loadPoster() async {
        if let hit = VideoPosters.get(path) { poster = hit.image; duration = hit.duration; return }
        if let disk = VideoPosters.readDisk(path) { poster = disk; return }
        guard let url = try? await Backend.shared.signedURL(bucket: "posts", path: path) else { return }
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        let seconds = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        let at = CMTime(seconds: seconds > 1 ? 0.5 : 0, preferredTimescale: 600)
        let frame = try? await gen.image(at: at).image
        let length = seconds.isFinite && seconds > 0 ? VideoPosters.clock(seconds) : nil
        if Task.isCancelled { return }
        if let frame {
            VideoPosters.put(path, image: frame, duration: length)
            VideoPosters.writeDisk(path, image: frame)
        }
        poster = frame; duration = length
    }
}

/// Bounded memory + disk cache for extracted video poster thumbnails (max 40 frames in RAM).
@MainActor enum VideoPosters {
    private static var cache: [String: (image: CGImage, duration: String?)] = [:]
    private static var order: [String] = []
    private static let maxMemory = 40
    private static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("bucks-posters", isDirectory: true)
    }

    static func get(_ key: String) -> (image: CGImage, duration: String?)? { cache[key] }

    static func put(_ key: String, image: CGImage, duration: String?) {
        if cache[key] == nil { order.append(key) }
        cache[key] = (image, duration)
        while order.count > maxMemory {
            let old = order.removeFirst()
            cache.removeValue(forKey: old)
        }
    }

    private static func fileURL(_ key: String) -> URL {
        let safe = key.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return folder.appendingPathComponent(safe + ".jpg")
    }

    static func readDisk(_ key: String) -> CGImage? {
        #if canImport(UIKit)
        guard let data = try? Data(contentsOf: fileURL(key)), let img = UIImage(data: data)?.cgImage else { return nil }
        return img
        #else
        guard let data = try? Data(contentsOf: fileURL(key)), let img = NSImage(data: data),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return cg
        #endif
    }

    static func writeDisk(_ key: String, image: CGImage) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if canImport(UIKit)
        let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.72)
        #else
        let rep = NSBitmapImageRep(cgImage: image)
        let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72])
        #endif
        if let data { try? data.write(to: fileURL(key), options: .atomic) }
    }

    /// "0:07", "1:23", "1:02:03".
    nonisolated static func clock(_ seconds: Double) -> String {
        let t = Int(seconds.rounded()), h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// A centred card over a dimmed screen, the equivalent of an Android AlertDialog with custom content.
struct FeedDialog<Content: View>: View {
    let title: String
    let closeTitle: String
    let onClose: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea().onTapGesture(perform: onClose)
            VStack(alignment: .leading, spacing: 16) {
                Text(title).bucks(.headlineSmall).foregroundStyle(BucksColor.onSurface)
                ScrollView { content.frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 360)
                Button(closeTitle, action: onClose).buttonStyle(.plain).bucksFont(.labelLarge).foregroundStyle(BucksColor.primary).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(24)
            .background(RoundedRectangle(cornerRadius: BucksRadius.sheet, style: .continuous).fill(BucksColor.surface))
            .padding(.horizontal, 32)
        }
    }
}

/// The inside of a bottom sheet: 20 pt around the content, room under it for the home indicator.
struct SheetBody<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(20).padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(BucksColor.surface.ignoresSafeArea())
    }
}

extension View {
    /// Medium-then-large bottom sheet, like Android's ModalBottomSheet.
    func feedSheetStyle() -> some View {
        presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationCornerRadius(BucksRadius.sheet)
    }
}

extension Image {
    /// An image decoded from picked bytes; nil when they are not an image.
    init?(data: Data) {
        #if canImport(UIKit)
        guard let i = UIImage(data: data) else { return nil }
        self.init(uiImage: i)
        #elseif canImport(AppKit)
        guard let i = NSImage(data: data) else { return nil }
        self.init(nsImage: i)
        #else
        return nil
        #endif
    }
}

/// A picked video written to the cache so the player can open it by URL.
func writePreviewFile(_ p: Picked) -> URL? {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("preview-" + UUID().uuidString + ".mp4")
    return (try? p.data.write(to: url)) != nil ? url : nil
}
