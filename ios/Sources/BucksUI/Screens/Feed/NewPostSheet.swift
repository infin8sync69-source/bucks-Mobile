import SwiftUI
import BucksCore
import UniformTypeIdentifiers

/// The post composer (NewPostSheet): draft auto-save, post as Personal or live Business/Skill page,
/// up to 10 attachments (1 MP4 video up to 30 MB, up to 3 PDFs), audience selector, Post.
struct NewPostForm: View {
    @Environment(AppSession.self) private var session
    var showTitle = true
    /// Ask my Syncs (Brief 2): the words to start from (an empty search), and whether to start as an ask. A prefilled form keeps my draft.
    var initialText: String? = nil
    var asAsk = false
    let onDone: () -> Void
    @State private var isAsk = false

    @State private var text = UserDefaults.standard.string(forKey: "bucks.postDraft.body") ?? ""
    @State private var visibility = UserDefaults.standard.string(forKey: "bucks.postDraft.vis") ?? "LOCAL"
    @State private var asListingId: String?
    @State private var photos: [Picked] = []
    /// The photo open in the editor (turn, crop), by its place in `photos`.
    @State private var editingPhoto: Int?
    @State private var pickGallery = false
    @State private var pickPdf = false
    @State private var takePhoto = false
    @State private var recordVideo = false

    private var myPages: [ListingRow] {
        session.listings.listings.filter { $0.status == "LIVE" && ($0.kind == "BUSINESS" || $0.kind == "SKILL") }
    }
    private var busy: Bool { session.feed.busy }
    private var canPost: Bool { !busy && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !photos.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showTitle { Text(isAsk ? "Ask my Syncs" : "New post").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface) }
            if !myPages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        BucksChip("Personal", selected: asListingId == nil) { asListingId = nil }
                        ForEach(myPages) { pg in
                            BucksChip(String(pg.title.prefix(20)), selected: asListingId == pg.id) { asListingId = pg.id }
                        }
                    }
                }
                .padding(.top, 10)
            }
            AskComposerToggle(isAsk: $isAsk, asPage: asListingId != nil)
            BucksField($text, placeholder: isAsk ? "What do you need? Your Syncs can answer with a page, product, job or post." : "Share an update", singleLine: false, minLines: 4).padding(.top, 12)
            FieldLabel("Who can see it")
            HStack(spacing: 6) {
                ForEach([("LOCAL", "Nearby"), ("SYNCED", "Synced only"), ("PUBLIC", "Everyone")], id: \.0) { k, l in BucksChip(l, selected: visibility == k) { visibility = k } }
            }
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(photos.enumerated()), id: \.offset) { idx, p in
                            ZStack(alignment: .topTrailing) {
                                Color.clear
                                    .frame(width: 84, height: 84)
                                    .overlay {
                                        if p.isVideo {
                                            ZStack {
                                                Color.black
                                                Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white)
                                                VStack {
                                                    Spacer()
                                                    HStack {
                                                        Text(humanFileSize(p.data.count))
                                                            .bucks(.labelSmall).foregroundStyle(.white)
                                                            .padding(.horizontal, 5).padding(.vertical, 2)
                                                            .background(Capsule().fill(.black.opacity(0.6)))
                                                        Spacer()
                                                    }.padding(4)
                                                }
                                            }
                                        } else if p.mime == "application/pdf" {
                                            VStack(spacing: 4) {
                                                Image(systemName: "doc.richtext").font(.system(size: 22)).foregroundStyle(BucksColor.primary)
                                                Text("PDF").bucks(.labelSmall).foregroundStyle(BucksColor.onSurface)
                                            }
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                            .background(BucksColor.surfaceContainer)
                                        } else if let img = Image(data: p.data) {
                                            // A photo opens the editor on a tap; the pencil says so.
                                            Color.clear.overlay { img.resizable().scaledToFill() }.clipped()
                                                .overlay(alignment: .bottomLeading) {
                                                    Image(systemName: "pencil").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                                        .frame(width: 20, height: 20).background(Circle().fill(.black.opacity(0.65))).padding(4)
                                                }
                                                .onTapGesture { editingPhoto = idx }
                                                .accessibilityAddTraits(.isButton).accessibilityLabel("Edit photo")
                                        } else {
                                            BucksColor.surfaceContainer
                                        }
                                    }
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous))
                                    .contentShape(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous))
                                Button {
                                    photos.remove(at: idx)
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                        .frame(width: 24, height: 24).background(Circle().fill(.black.opacity(0.65)))
                                        .frame(width: 28, height: 28).contentShape(Circle())
                                }
                                .buttonStyle(.plain).padding(1).zIndex(2).accessibilityLabel("Remove attachment")
                            }
                            .frame(width: 84, height: 84)
                            .clipped()
                        }
                    }
                }
                .padding(.top, 12)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    SmallButton("Camera", tonal: true) { takePhoto = true }
                    SmallButton("Record", tonal: true) { recordVideo = true }
                    SmallButton(photos.isEmpty ? "Gallery" : "\(photos.count) attached", tonal: true) { pickGallery = true }
                    SmallButton("PDF", tonal: true) { pickPdf = true }
                }
            }.padding(.top, 12)
            PrimaryButton(busy ? "Posting…" : (isAsk && asListingId == nil ? "Ask" : "Post"), enabled: canPost) {
                let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let area = session.user?.area.split(separator: ",").first.map(String.init) ?? ""
                let media = photos, vis = visibility, lid = asListingId, ask = isAsk && asListingId == nil
                // Closes only once the post is up: a failed post keeps the words and photos here to try again.
                Task {
                    guard await session.feed.post(body: body, media: media, visibility: vis, area: area, listingId: lid, isAsk: ask) else { return }
                    if initialText == nil {
                        UserDefaults.standard.removeObject(forKey: "bucks.postDraft.body")
                        UserDefaults.standard.removeObject(forKey: "bucks.postDraft.vis")
                    }
                    onDone()
                }
            }.padding(.top, 14)
        }
        .onAppear { if let initialText { text = initialText }; if asAsk && Features.shared.isOn(.socialAsks) { isAsk = true } }
        .onChange(of: text) { _, v in if initialText == nil { UserDefaults.standard.set(v, forKey: "bucks.postDraft.body") } }
        .onChange(of: visibility) { _, v in if initialText == nil { UserDefaults.standard.set(v, forKey: "bucks.postDraft.vis") } }
        .bucksPhotoPicker(isPresented: $pickGallery, maxCount: 10, allowVideo: true) { picked in addPicked(picked) }
        .bucksFullScreenCover(isPresented: Binding(get: { editingPhoto != nil }, set: { if !$0 { editingPhoto = nil } })) {
            if let i = editingPhoto, photos.indices.contains(i) {
                MediaPreview(picked: photos[i], withCaption: false, onDone: { out, _ in
                    if photos.indices.contains(i) { photos[i] = out }
                    editingPhoto = nil
                }, onCancel: { editingPhoto = nil })
            }
        }
        .fileImporter(isPresented: $pickPdf, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            let room = max(0, 3 - photos.filter { $0.mime == "application/pdf" }.count)
            guard room > 0 else { session.toast("Up to 3 PDF files per post."); return }
            for u in urls.prefix(room) {
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: u) else { continue }
                if data.count > 15 * 1024 * 1024 { session.toast("PDF must be under 15 MB."); continue }
                if photos.count < 10 { photos.append(Picked(data: data, name: u.lastPathComponent, mime: "application/pdf")) }
            }
        }
        .bucksCapture(isPresented: $takePhoto, video: false, onCaptured: { addCaptured($0) }, onError: { session.toast($0) })
        .bucksCapture(isPresented: $recordVideo, video: true, maxVideoBytes: FeedStore.maxPostVideoBytes, onCaptured: { addCaptured($0) }, onError: { session.toast($0) })
    }

    /// Up to 10 attachments; one MP4 video at most, up to 30 MB (post_creation_p1.sql).
    private func addPicked(_ picked: [Picked]) {
        var videos = photos.filter(\.isVideo).count, skipped = 0
        var kept: [Picked] = []
        for f in picked {
            if f.isVideo {
                if f.mime != "video/mp4" { session.toast("Only MP4 videos can be posted. Phone camera videos are MP4."); continue }
                videos += 1
                if videos > 1 { skipped += 1; continue }
                if f.data.count > FeedStore.maxPostVideoBytes { session.toast("That video is over 30 MB. Pick a shorter one."); continue }
            }
            kept.append(f)
        }
        photos = Array((photos + kept).prefix(10))
        if skipped > 0 { session.toast("One video per post.") }
    }

    private func addCaptured(_ f: Picked) {
        if photos.count >= 10 { session.toast("Up to 10 attachments per post."); return }
        if f.isVideo && photos.contains(where: \.isVideo) { session.toast("One video per post."); return }
        if f.isVideo && f.data.count > FeedStore.maxPostVideoBytes { session.toast("That video is over 30 MB. Record a shorter one."); return }
        photos.append(f)
    }
}

/// The create-post route: the composer on its own screen.
struct CreatePostScreen: View {
    @Environment(Router.self) private var router
    var body: some View {
        VStack(spacing: 0) {
            BucksTopBar(title: "New post", onBack: { router.pop() })
            ScrollView { NewPostForm(showTitle: false) { router.pop() }.padding(Gutter) }.scrollDismissesKeyboard(.interactively)
        }
        .bucksBackground()
        .bucksHideNavigationBar()
    }
}
