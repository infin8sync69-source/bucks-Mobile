import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import BucksCore

/// A public post drawn as a sticker for a Moment (docs/SOCIAL_WAVE.md Brief 1): a rounded card in the middle of a soft gradient sampled
/// from the post's photo. `full` shows the photo with a line of text; otherwise a quote card with the words. Older builds only see this
/// picture, so everything a viewer needs is in it. Same layout as Android's MomentSticker.
struct MomentStickerView: View {
    let photo: CGImage?
    let full: Bool
    let author: String
    let text: String
    let overlay: String
    let colors: [Color]

    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 60) {
                if !overlay.isEmpty {
                    Text(overlay).font(.system(size: 64, weight: .bold)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(3)
                        .shadow(color: .black.opacity(0.4), radius: 12, y: 4).padding(.horizontal, 80)
                }
                card
            }
        }
        .frame(width: 1080, height: 1920)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if full, let photo {
                let h = min(1000, max(480, 860 * CGFloat(photo.height) / CGFloat(max(photo.width, 1))))
                Color.clear.frame(width: 860, height: h).overlay { Image(decorative: photo, scale: 1).resizable().scaledToFill() }.clipped()
            }
            VStack(alignment: .leading, spacing: 16) {
                if !full { Text("“\(text.isEmpty ? " " : text)”").font(.system(size: 58, weight: .bold, design: .serif)).foregroundStyle(Color(white: 0.17)).lineLimit(7) }
                Text(author.isEmpty ? "Bucks" : author).font(.system(size: 40, weight: .bold)).foregroundStyle(Color(white: 0.11)).lineLimit(1)
                if full, !text.isEmpty { Text(text).font(.system(size: 38)).foregroundStyle(Color(white: 0.17)).lineLimit(2) }
            }.padding(48).frame(width: 860, alignment: .leading)
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 56, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 0, y: 18)
    }

    /// Two soft colours from the photo (its top and bottom halves), darkened so white text reads on them.
    static func sample(_ photo: CGImage?) -> [Color] {
        let brand = [Color(red: 0.43, green: 0.29, blue: 1.0), Color(red: 0.16, green: 0.11, blue: 0.42)]
        guard let photo, let ctx = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return brand }
        ctx.interpolationQuality = .medium
        ctx.draw(photo, in: CGRect(x: 0, y: 0, width: 2, height: 2))
        guard let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return brand }
        func px(_ i: Int) -> (Double, Double, Double) { (Double(d[i * 4]), Double(d[i * 4 + 1]), Double(d[i * 4 + 2])) }
        func avg(_ a: Int, _ b: Int) -> Color { let x = px(a), y = px(b), k = 0.62 / 255
            return Color(red: (x.0 + y.0) / 2 * k, green: (x.1 + y.1) / 2 * k, blue: (x.2 + y.2) / 2 * k) }
        // Core Graphics rows start at the bottom: pixels 2, 3 are the top half.
        return [avg(2, 3), avg(0, 1)]
    }
}

/// The post's first photo (or a video's still frame) as a path in the posts bucket, if it has one.
func firstPhotoPath(_ media: [JSONValue]) -> String? {
    for m in media {
        let mime = m["mime"]?.string ?? ""
        if mime.hasPrefix("image/"), let p = m["path"]?.string { return p }
        if let p = m["poster"]?.string { return p }
    }
    return nil
}

/// Add to Moment for a PUBLIC post: preview the sticker, switch photo/quote with a tap, add a line of text, share.
struct PostToMomentScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    let postId: String
    @State private var post: PostRow?
    @State private var photo: CGImage?
    @State private var full = true
    @State private var overlay = ""
    @State private var posting = false

    private var author: String { post.map { session.social.nameOf($0.authorId) } ?? "" }
    private var sticker: MomentStickerView {
        MomentStickerView(photo: photo, full: full && photo != nil, author: author, text: post?.body.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                          overlay: overlay.trimmingCharacters(in: .whitespacesAndNewlines), colors: MomentStickerView.sample(photo))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { router.pop() } label: { Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44) }.accessibilityLabel("Close")
                Text("Add to Moment").bucks(.titleMedium).foregroundStyle(.white)
                Spacer()
            }.padding(8)
            GeometryReader { g in
                if post != nil {
                    let scale = min(g.size.width / 1080, g.size.height / 1920)
                    sticker.scaleEffect(scale).frame(width: 1080 * scale, height: 1920 * scale).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle()).onTapGesture { if photo != nil { full.toggle() } }
                        .accessibilityLabel("Moment preview").accessibilityHint(photo != nil ? "Switches between photo and quote" : "")
                } else { ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.padding(.horizontal, 24)
            VStack(alignment: .leading, spacing: 8) {
                if photo != nil { Text("Tap the card to switch between photo and quote.").bucks(.bodySmall).foregroundStyle(.white.opacity(0.7)) }
                TextField("", text: $overlay, prompt: Text("Add text").foregroundStyle(.white.opacity(0.6)))
                    .foregroundStyle(.white).padding(12).background(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.5)))
                    .onChange(of: overlay) { _, v in if v.count > 80 { overlay = String(v.prefix(80)) } }
                PrimaryButton("Share to Moment", enabled: post != nil && !posting) { share() }
            }.padding(16)
        }
        .background(Color.black.ignoresSafeArea())
        .bucksHideNavigationBar()
        .task(id: postId) { await load() }
    }

    private func load() async {
        guard Features.shared.isOn(.shareToMoment), let p = try? await Backend.shared.postById(postId), p.visibility == "PUBLIC" else {
            session.toast("Only public posts can be added to a Moment."); router.pop(); return
        }
        await session.social.namesFor([p.authorId]); post = p
        if let path = firstPhotoPath(p.media), let url = try? await Backend.shared.signedURL(bucket: "posts", path: path),
           let (data, _) = try? await URLSession.shared.data(from: url), let src = CGImageSourceCreateWithData(data as CFData, nil) {
            photo = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        full = photo != nil
    }

    private func share() {
        guard let p = post, let me = session.me?.id else { return }
        posting = true
        let r = ImageRenderer(content: sticker); r.scale = 1
        guard let img = r.cgImage, let jpeg = Self.jpeg(img) else { posting = false; session.toast("Couldn't draw the Moment. Try again."); return }
        Task {
            do {
                let path = "\(me)/\(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()).jpg"
                try await Backend.shared.upload(bucket: "moments", path: path, data: jpeg, contentType: "image/jpeg")
                // A Nearby Moment needs a place, and this one has none: it goes to my Syncs (or Close friends) instead.
                let audience = session.feed.defaultAudience == "LOCAL" ? "SYNCED" : session.feed.defaultAudience
                try await Backend.shared.postMomentFromPost(me: me, mediaPath: path, caption: "", audience: audience, postId: p.id)
                session.toast("Shared to your Moment."); await session.feed.refreshTray(); router.pop()
            } catch { session.toast(friendlyError(error)) }
            posting = false
        }
    }

    static func jpeg(_ img: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}

/// Posts I saved from the share drawer, newest first. Only posts I can still see are listed (my_saved_posts).
struct SavedPostsScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var posts: [PostRow]?

    var body: some View {
        VStack(spacing: 0) {
            BucksTopBar(title: "Saved", onBack: { router.pop() }) { EmptyView() }
            if let list = posts {
                if list.isEmpty { Muted("Nothing saved yet. Tap Save when you share a post.").padding(24).frame(maxWidth: .infinity, alignment: .leading); Spacer() }
                else {
                    List(list) { p in row(p).listRowBackground(BucksColor.surface) }.listStyle(.plain).scrollContentBackground(.hidden)
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .bucksHideNavigationBar()
        .task {
            do { let ids = try await Backend.shared.savedPosts(limit: 100).map(\.postId); let rows = try await Backend.shared.posts(ids: ids)
                 await session.social.namesFor(rows.map(\.authorId)); posts = rows }
            catch { session.toast(friendlyError(error)); posts = [] }
        }
    }

    private func row(_ p: PostRow) -> some View {
        HStack(spacing: 12) {
            if let thumb = firstPhotoPath(p.media) { SignedImage(bucket: "posts", path: thumb).frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)) }
            else { Avatar(initials: initials(session.social.nameOf(p.authorId)), size: 56, photoUrl: session.social.photoOf(p.authorId)) }
            VStack(alignment: .leading, spacing: 2) {
                Text(session.social.nameOf(p.authorId)).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                if !p.body.isEmpty { Text(p.body).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).lineLimit(2) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task {
                    do { _ = try await Backend.shared.savePost(p.id, on: false); posts?.removeAll { $0.id == p.id }; session.toast("Removed from Saved.") }
                    catch { session.toast(friendlyError(error)) }
                }
            } label: { Image(systemName: "bookmark.fill").foregroundStyle(BucksColor.primary).frame(width: 44, height: 44) }
            .buttonStyle(.plain).accessibilityLabel("Remove")
        }
        .contentShape(Rectangle())
        .onTapGesture { router.push(.post(p.id)) }
    }
}
