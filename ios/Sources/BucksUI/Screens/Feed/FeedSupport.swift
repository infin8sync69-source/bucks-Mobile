import SwiftUI
import BucksCore
import AVKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A post's photos and video: one fills the width, several scroll sideways. A photo opens full screen when tapped (QA BUG-042);
/// a video shows a frame of itself and plays in place when tapped, with the system's own full-screen button.
struct PostMediaView: View {
    let media: [JSONValue]
    @State private var opening: AttachmentRef?
    var body: some View {
        let items = postMediaItems(media)
        if !items.isEmpty {
            let row = HStack(spacing: 8) {
                ForEach(items, id: \.path) { item in
                    Group {
                        if item.isVideo { PostVideo(path: item.path) }
                        else {
                            Button { opening = AttachmentRef(bucket: "posts", path: item.path, mime: item.mime.isEmpty ? "image/jpeg" : item.mime) } label: {
                                SignedImage(bucket: "posts", path: item.path).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("Photo").accessibilityHint("Opens full screen")
                        }
                    }
                    .frame(width: items.count == 1 ? nil : 280, height: 260)
                    .frame(maxWidth: items.count == 1 ? .infinity : nil)
                    .clipShape(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous))
                }
            }
            Group {
                if items.count > 1 { ScrollView(.horizontal, showsIndicators: false) { row } } else { row }
            }.padding(.top, 10)
            .bucksAttachmentViewer(item: $opening)
        }
    }
}

/// A post's video. Before it plays: a frame from the clip as its thumbnail, a play button and the length. Tapped: it plays in place with
/// the system controls (play and pause, the scrubber, mute and full screen).
struct PostVideo: View {
    let path: String
    @State private var poster: CGImage?
    @State private var duration: String?
    @State private var player: AVPlayer?
    @State private var starting = false

    var body: some View {
        ZStack {
            Color.black
            if let player {
                VideoPlayer(player: player)
            } else {
                if let poster { Image(decorative: poster, scale: 1).resizable().scaledToFill() }
                Button(action: start) {
                    ZStack {
                        Color.clear
                        if starting { BucksLoader(color: .white) }
                        else {
                            Image(systemName: "play.fill").font(.system(size: 24)).foregroundStyle(.white)
                                .frame(width: 60, height: 60).background(Circle().fill(.black.opacity(0.45)))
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
        }
        .clipped()
        .task(id: path) { await loadPoster() }
        .onDisappear { player?.pause() }
    }

    private func start() {
        guard !starting else { return }
        starting = true
        Task {
            if let url = try? await Backend.shared.signedURL(bucket: "posts", path: path) {
                let p = AVPlayer(url: url); player = p; p.play()
            }
            starting = false
        }
    }

    private func loadPoster() async {
        if let hit = VideoPosters.cache[path] { poster = hit.image; duration = hit.duration; return }
        guard let url = try? await Backend.shared.signedURL(bucket: "posts", path: path) else { return }
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 720, height: 720)
        let seconds = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        let at = CMTime(seconds: seconds > 1 ? 0.5 : 0, preferredTimescale: 600)
        let frame = try? await gen.image(at: at).image
        let length = seconds.isFinite && seconds > 0 ? VideoPosters.clock(seconds) : nil
        if Task.isCancelled { return }
        if let frame { VideoPosters.cache[path] = (frame, length) }
        poster = frame; duration = length
    }
}

/// Thumbnails already taken from post videos, so scrolling back doesn't fetch the clip again.
@MainActor enum VideoPosters {
    static var cache: [String: (image: CGImage, duration: String?)] = [:]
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
