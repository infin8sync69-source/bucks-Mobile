import SwiftUI
import BucksCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A post's photos and video (board "Feed"): media fills the card's width. One photo keeps its own shape, from wide (1.91:1) up to
/// 4:5 tall; several items page sideways at full width (4:5), with a count; a video uses the same frame and plays when tapped.
/// Used wherever a post shows: the Feed, Explore, and the Feed tab of people's profiles and pages.
struct PostMediaView: View {
    let media: [JSONValue]
    @State private var page = 0
    var body: some View {
        let items = postMediaItems(media)
        if items.count == 1, let item = items.first {
            Group {
                if item.isVideo { PostVideo(path: item.path).aspectRatio(0.8, contentMode: .fit) } else { PostPhoto(path: item.path) }
            }
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous))
            .padding(.top, 10)
        } else if items.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.path) { i, item in
                        Group {
                            if item.isVideo { PostVideo(path: item.path) } else { SignedImage(bucket: "posts", path: item.path) }
                        }
                        .containerRelativeFrame(.horizontal)
                        .clipped()
                        .id(i)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: Binding(get: { Optional(page) }, set: { page = $0 ?? 0 }))
            .aspectRatio(0.8, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Text("\(page + 1)/\(items.count)").font(.bucks(.labelSmall)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    .padding(.horizontal, 8).frame(minHeight: 24).bucksGlass(.regular).padding(10)
                    .accessibilityLabel("Item \(page + 1) of \(items.count). Swipe for more.")
            }
            .padding(.top, 10)
        }
    }
}

/// One post photo at full width in its own shape (clamped between 1.91:1 and 4:5), square until it has loaded.
struct PostPhoto: View {
    let path: String
    @State private var image: Image?
    @State private var aspect: CGFloat = 1
    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let image { image.resizable().scaledToFill() }
                else { ZStack { BucksColor.surfaceContainer; ProgressView().controlSize(.small) } }
            }
            .clipped()
            .accessibilityElement().accessibilityLabel("Photo")
            .task(id: path) { await load() }
    }
    private func load() async {
        guard let url = try? await Backend.shared.signedURL(bucket: "posts", path: path),
              let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        #if canImport(UIKit)
        guard let ui = UIImage(data: data), ui.size.height > 0 else { return }
        aspect = min(1.91, max(0.8, ui.size.width / ui.size.height)); image = Image(uiImage: ui)
        #elseif canImport(AppKit)
        guard let ns = NSImage(data: data), ns.size.height > 0 else { return }
        aspect = min(1.91, max(0.8, ns.size.width / ns.size.height)); image = Image(nsImage: ns)
        #endif
    }
}

private struct PostVideo: View {
    let path: String
    @State private var playing = false
    @State private var url: URL?
    var body: some View {
        ZStack {
            Color.black
            if playing, let url { MomentVideo(url: url, paused: false, loop: true) }
            else if playing { BucksLoader(color: .white) }
            else {
                VStack(spacing: 4) {
                    Image(systemName: "play.fill").font(.system(size: 26)).foregroundStyle(.white)
                        .frame(width: 64, height: 64).background(Circle().fill(.white.opacity(0.25)))
                    Text("Video").bucks(.labelMedium).foregroundStyle(.white.opacity(0.8))
                }.accessibilityLabel("Play video")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { playing.toggle() }
        .task(id: playing) { if playing { url = try? await Backend.shared.signedURL(bucket: "posts", path: path) } }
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
