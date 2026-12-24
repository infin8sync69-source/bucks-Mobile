import SwiftUI
import PDFKit
import BucksCore

/// A chat or post attachment to show full screen.
public struct AttachmentRef: Identifiable, Hashable {
    public var bucket: String
    public var path: String
    public var name: String
    public var mime: String
    public var id: String { bucket + "/" + path }
    public init(bucket: String, path: String, name: String = "", mime: String) { self.bucket = bucket; self.path = path; self.name = name; self.mime = mime }
}

/// Top-level media viewer request presented once from `MainStack` so nested covers inside scrollable profile tabs never break touch routing.
public enum MediaRequest: Identifiable, Hashable {
    case attachment(AttachmentRef)
    case post(items: [AttachmentRef], start: Int, title: String? = nil)
    case gallery(photos: [MediaPhoto], start: Int, title: String? = nil)
    case remote(url: URL, title: String? = nil)

    public var id: String {
        switch self {
        case .attachment(let a): "a:\(a.bucket)/\(a.path)"
        case .post(let items, let start, _): "p:\(start):\(items.first?.id ?? ""):\(items.count)"
        case .gallery(let photos, let start, _): "g:\(start):\(photos.first?.url ?? ""):\(photos.count)"
        case .remote(let url, _): "r:\(url.absoluteString)"
        }
    }
}

public extension View {
    /// Presents the attachment viewer full screen while `item` is set.
    func bucksAttachmentViewer(item: Binding<AttachmentRef?>) -> some View {
        bucksFullScreenCover(isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })) {
            if let a = item.wrappedValue { AttachmentViewer(bucket: a.bucket, path: a.path, name: a.name, mime: a.mime, onClose: { item.wrappedValue = nil }) }
        }
    }

    /// Presents any `MediaRequest` from one top-level cover.
    func bucksMediaViewer(item: Binding<MediaRequest?>) -> some View {
        bucksFullScreenCover(isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })) {
            switch item.wrappedValue {
            case .attachment(let a):
                AttachmentViewer(bucket: a.bucket, path: a.path, name: a.name, mime: a.mime, onClose: { item.wrappedValue = nil })
            case .post(let items, let start, let title):
                PostMediaGalleryViewer(items: items, start: start, title: title, onClose: { item.wrappedValue = nil })
            case .gallery(let photos, let start, let title):
                GalleryPhotoViewer(photos: photos, start: start, title: title, onClose: { item.wrappedValue = nil })
            case .remote(let url, let title):
                RemotePhotoViewer(url: url, title: title, onClose: { item.wrappedValue = nil })
            case nil:
                EmptyView()
            }
        }
    }
}

/// Opens a chat or post attachment inside Bucks: photos full screen (pinch to zoom, double-tap to reset), videos in the player, PDFs page by page.
/// Nothing here sends the person to a browser. Present it with `bucksAttachmentViewer(item:)` or a full-screen cover; `onClose` defaults to dismissing.
public struct AttachmentViewer: View {
    let bucket: String, path: String, name: String, mime: String
    var onClose: (() -> Void)?
    /// Inside another viewer (Explore) that draws the black and handles swipe-to-close itself; `onZoom` tells it when a photo is zoomed.
    var embedded = false
    var onZoom: ((Bool) -> Void)?
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    public init(bucket: String, path: String, name: String = "", mime: String, onClose: (() -> Void)? = nil) {
        self.bucket = bucket; self.path = path; self.name = name; self.mime = mime; self.onClose = onClose
    }
    init(bucket: String, path: String, name: String = "", mime: String, embedded: Bool, onZoom: ((Bool) -> Void)? = nil, onClose: (() -> Void)? = nil) {
        self.init(bucket: bucket, path: path, name: name, mime: mime, onClose: onClose); self.embedded = embedded; self.onZoom = onZoom
    }

    @State private var url: URL?
    @State private var file: URL?
    @State private var failed = false
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private var isVideo: Bool { mime.hasPrefix("video/") }
    private var isImage: Bool { mime.hasPrefix("image/") }
    private var isPDF: Bool { mime == "application/pdf" || path.lowercased().hasSuffix(".pdf") }

    public var body: some View {
        let viewer = ZStack(alignment: .topTrailing) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            topBar
        }
        .preferredColorScheme(.dark)
        .task(id: path) { await load() }
        .onChange(of: scale > 1.01) { _, zoomed in onZoom?(zoomed) }
        // Swipe down to close, as in Photos. Not on a zoomed photo (the drag pans it) or a PDF (the drag turns its pages).
        if embedded { viewer } else { viewer.swipeToDismiss(enabled: scale <= 1.01 && !isPDF) { close() } }
    }
    private func close() { if let onClose { onClose() } else { dismiss() } }

    @ViewBuilder private var content: some View {
        if failed {
            VStack(spacing: 8) {
                Text("Couldn't load this").bucks(.titleMedium).foregroundStyle(.white)
                Text("Check your connection and try again.").bucks(.bodyMedium).foregroundStyle(.white.opacity(0.7))
            }
        } else if isVideo {
            if let url { MomentVideo(url: url, paused: false, loop: true, showControls: true).ignoresSafeArea() } else { BucksLoader(color: .white) }
        } else if isImage {
            if let url { zoomable(url) } else { BucksLoader(color: .white) }
        } else if isPDF {
            if let file { PDFPane(url: file).ignoresSafeArea(edges: .bottom) } else { BucksLoader(color: .white) }
        } else if let file {
            VStack(spacing: 12) {
                Image(systemName: "doc.text").font(.system(size: 44)).foregroundStyle(.white)
                Text(name.isEmpty ? (path as NSString).lastPathComponent : name).bucks(.titleMedium).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal, 32)
                SmallButton("Open in…", tonal: true) { FileOpener.present(file) }
            }
        } else { BucksLoader(color: .white) }
    }

    private func zoomable(_ url: URL) -> some View {
        GeometryReader { geo in
            CachedImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFit()
                case .failure: Image(systemName: "photo").font(.system(size: 40)).foregroundStyle(.white.opacity(0.7))
                default: BucksLoader(color: .white)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .scaleEffect(scale).offset(offset)
            .gesture(MagnificationGesture().onChanged { v in
                let next = min(max(lastScale * v, 1), 5)
                scale = next
                if next <= 1 { offset = .zero; lastOffset = .zero }
            }.onEnded { _ in lastScale = scale })
            .simultaneousGesture(DragGesture().onChanged { v in
                guard scale > 1 else { return }
                let maxX = geo.size.width * (scale - 1) / 2
                let maxY = geo.size.height * (scale - 1) / 2
                offset = CGSize(
                    width: min(max(lastOffset.width + v.translation.width, -maxX), maxX),
                    height: min(max(lastOffset.height + v.translation.height, -maxY), maxY)
                )
            }.onEnded { _ in lastOffset = offset })
            .onTapGesture(count: 2) {
                withAnimation(.easeOut(duration: 0.2)) {
                    if scale > 1.01 { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero }
                    else { scale = 2.5; lastScale = 2.5; offset = .zero; lastOffset = .zero }
                }
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            // Save puts a photo or video into Photos; a PDF or other document goes out through Share (Save to Files is there).
            if isImage || isVideo { Button("Save") { Task { await save() } }.buttonStyle(.plain).bucksFont(.labelLarge).foregroundStyle(.white).padding(.horizontal, 12).frame(minHeight: 44) }
            iconButton("square.and.arrow.up", "Share") { Task { await share() } }
            iconButton("xmark", "Close") { close() }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .background(LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom))
    }
    private func iconButton(_ systemImage: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: systemImage).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    private func load() async {
        failed = false
        if isVideo || isImage {
            if let u = try? await Backend.shared.signedURL(bucket: bucket, path: path) { url = u } else { failed = true }
        } else if let f = try? await FileOpener.download(bucket: bucket, path: path, name: name.isEmpty ? nil : name) { file = f } else { failed = true }
    }

    private func save() async {
        switch await MediaSaver.save(bucket: bucket, path: path, mime: mime) {
        case .saved: session.toast("Saved to your Photos.")
        case .denied: session.toast("Allow Photos access to save to your gallery.")
        case .failed: session.toast("Couldn't save. Check your connection and try again.")
        }
    }
    private func share() async {
        if let file { FileOpener.present(file); return }
        if !(await FileOpener.share(bucket: bucket, path: path, name: name.isEmpty ? nil : name)) { session.toast("Couldn't share that. Check your connection.") }
    }
}

#if canImport(UIKit)
private struct PDFPane: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; v.document = PDFDocument(url: url); v.backgroundColor = .black; return v }
    func updateUIView(_ v: PDFView, context: Context) {}
}
#else
private struct PDFPane: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; v.document = PDFDocument(url: url); return v }
    func updateNSView(_ v: PDFView, context: Context) {}
}
#endif

/// Full-screen swipeable gallery viewer for listing/profile photo grids.
struct GalleryPhotoViewer: View {
    let photos: [MediaPhoto]
    let title: String?
    let onClose: () -> Void
    @State private var index: Int
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    init(photos: [MediaPhoto], start: Int, title: String? = nil, onClose: @escaping () -> Void) {
        self.photos = photos
        self.title = title
        self.onClose = onClose
        _index = State(initialValue: photos.isEmpty ? 0 : min(max(0, start), photos.count - 1))
    }

    var body: some View {
        if photos.isEmpty { Color.black.onAppear(perform: onClose) }
        else {
            let ph = photos[min(index, photos.count - 1)]
            let shareURL = URL(string: ph.url)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 48).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Close")
                    VStack(alignment: .leading, spacing: 1) {
                        if let title, !title.isEmpty { Text(title).bucks(.titleSmall).foregroundStyle(.white).lineLimit(1) }
                        if photos.count > 1 { Text("\(index + 1) of \(photos.count)").bucks(.labelLarge).foregroundStyle(.white.opacity(0.85)) }
                    }
                    Spacer()
                    if let shareURL {
                        ShareLink(item: shareURL) { Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 48).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Share")
                    }
                }.padding(.horizontal, 4)
                ZStack {
                    if let u = shareURL {
                        CachedImage(url: u) { phase in
                            switch phase {
                            case .success(let image): image.resizable().scaledToFit()
                            case .failure: Image(systemName: "photo").font(.system(size: 40)).foregroundStyle(.white.opacity(0.7))
                            default: BucksLoader(color: .white)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .scaleEffect(scale).offset(offset)
                        .gesture(MagnificationGesture().onChanged { v in scale = min(max(lastScale * v, 1), 5); if scale <= 1 { offset = .zero } }.onEnded { _ in lastScale = scale })
                        .simultaneousGesture(DragGesture().onChanged { v in if scale > 1 { offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height) } }.onEnded { _ in lastOffset = offset })
                        .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.2)) { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero } }
                    } else {
                        Image(systemName: "photo").font(.system(size: 40)).foregroundStyle(.white.opacity(0.7)).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    HStack {
                        if index > 0 { arrow("chevron.left", "Previous") { step(to: index - 1) } }
                        Spacer()
                        if index < photos.count - 1 { arrow("chevron.right", "Next") { step(to: index + 1) } }
                    }
                }
                if !ph.caption.isEmpty { Text(ph.caption).bucks(.bodyMedium).foregroundStyle(.white).padding(Gutter).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .preferredColorScheme(.dark)
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { v in
                guard scale <= 1.01, abs(v.translation.width) > abs(v.translation.height) * 1.2 else { return }
                if v.translation.width < -60, index < photos.count - 1 { step(to: index + 1) }
                else if v.translation.width > 60, index > 0 { step(to: index - 1) }
            })
            .swipeToDismiss(enabled: scale <= 1.01, onDismiss: onClose)
        }
    }

    private func step(to next: Int) {
        scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
        index = next
    }
    private func arrow(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 48).background(Circle().fill(.black.opacity(0.4))).contentShape(Rectangle()) }
            .buttonStyle(.plain).padding(.horizontal, 8).accessibilityLabel(label)
    }
}

/// Full-screen zoomable viewer for public remote image URLs (avatar, cover).
struct RemotePhotoViewer: View {
    let url: URL
    let title: String?
    let onClose: () -> Void
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            CachedImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFit()
                case .failure: Image(systemName: "photo").font(.system(size: 40)).foregroundStyle(.white.opacity(0.7))
                default: BucksLoader(color: .white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(scale).offset(offset)
            .gesture(MagnificationGesture().onChanged { v in scale = min(max(lastScale * v, 1), 5); if scale <= 1 { offset = .zero } }.onEnded { _ in lastScale = scale })
            .simultaneousGesture(DragGesture().onChanged { v in if scale > 1 { offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height) } }.onEnded { _ in lastOffset = offset })
            .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.2)) { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero } }

            HStack(spacing: 6) {
                if let title, !title.isEmpty {
                    Text(title).bucks(.titleSmall).foregroundStyle(.white).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
                } else {
                    Spacer()
                }
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Share")
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Close")
            }.padding(.horizontal, 8).padding(.top, 4)
        }
        .preferredColorScheme(.dark)
        .swipeToDismiss(enabled: scale <= 1.01, onDismiss: onClose)
    }
}

/// Unified full-screen swipeable viewer for mixed photo + video posts.
struct PostMediaGalleryViewer: View {
    let items: [AttachmentRef]
    let title: String?
    let onClose: () -> Void
    @State private var index: Int
    @State private var zoomed = false

    init(items: [AttachmentRef], start: Int, title: String? = nil, onClose: @escaping () -> Void) {
        self.items = items
        self.title = title
        self.onClose = onClose
        _index = State(initialValue: items.isEmpty ? 0 : min(max(0, start), items.count - 1))
    }

    var body: some View {
        if items.isEmpty { Color.black.onAppear(perform: onClose) }
        else {
            let current = items[min(index, items.count - 1)]
            ZStack {
                Color.black.ignoresSafeArea()
                AttachmentViewer(bucket: current.bucket, path: current.path, name: current.name, mime: current.mime, embedded: true, onZoom: { zoomed = $0 }, onClose: onClose)
                    .id(current.id)
                if items.count > 1 {
                    HStack {
                        if index > 0 { arrow("chevron.left", "Previous") { zoomed = false; index -= 1 } }
                        Spacer()
                        if index < items.count - 1 { arrow("chevron.right", "Next") { zoomed = false; index += 1 } }
                    }
                    VStack {
                        HStack {
                            Text("\(index + 1) of \(items.count)")
                                .bucks(.labelMedium).foregroundStyle(.white)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Capsule().fill(.black.opacity(0.5)))
                            Spacer()
                        }
                        .padding(.leading, 12).padding(.top, 10)
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach(items.indices, id: \.self) { i in
                                Capsule().fill(Color.white.opacity(i == index ? 0.95 : 0.4))
                                    .frame(width: i == index ? 18 : 6, height: 6)
                            }
                        }
                        .padding(.bottom, 18)
                    }
                    .allowsHitTesting(false)
                }
            }
            .preferredColorScheme(.dark)
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { v in
                guard !zoomed, items.count > 1, abs(v.translation.width) > abs(v.translation.height) * 1.2 else { return }
                if v.translation.width < -60, index < items.count - 1 { zoomed = false; index += 1 }
                else if v.translation.width > 60, index > 0 { zoomed = false; index -= 1 }
            })
            .swipeToDismiss(enabled: !zoomed, onDismiss: onClose)
        }
    }

    private func arrow(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(Circle().fill(.black.opacity(0.45))).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 8).accessibilityLabel(label)
    }
}
