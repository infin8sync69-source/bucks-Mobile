import SwiftUI
import BucksCore

// Social wave 1, Brief 5 (docs/SOCIAL_WAVE.md): the Feed post's action bar and the slim comment row under it, kept out of PostCard
// so the card stays readable. Android: ui/social/PostActions.kt.

/// ↑ | ↓ on the left (counts exactly as before: postCountsShown), the comment count, then Save (only while post_saves_on is on) and
/// Send, which opens the Bucks share drawer.
struct PostActionBar: View {
    let post: FeedRow
    let shareTarget: ShareTarget
    let onVote: (Int) -> Void
    let onComments: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            VotePill(my: post.myVote ?? 0, up: post.up, down: post.down, onVote: onVote)
            Button(action: onComments) {
                HStack(spacing: 0) {
                    Image(systemName: "bubble.left").font(.system(size: 18, weight: .semibold))
                    if post.comments > 0 { Text(" \(post.comments)").bucks(.labelLarge) }
                }
                .foregroundStyle(BucksColor.onSurfaceVariant).padding(6).frame(minWidth: 48, minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(post.comments == 1 ? "1 comment" : "\(post.comments) comments").padding(.leading, 6)
            Spacer(minLength: 0)
            if Features.shared.isOn(.postSaves) { PostSaveButton(postId: post.id) }
            BucksShareButton(target: shareTarget) {
                Image(systemName: "paperplane").font(.system(size: 18)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 48, height: 48).contentShape(Rectangle())
            }.accessibilityLabel("Send")
        }.padding(.top, 4)
    }
}

/// Save / Saved on a Feed card (save_post, the same call as the share drawer's Save).
private struct PostSaveButton: View {
    @Environment(AppSession.self) private var session
    let postId: String
    private var saves: PostSaves { PostSaves.shared }

    var body: some View {
        if let me = session.me?.id {
            let known = saves.saved[postId]
            let on = known == true
            Button {
                guard known != nil else { saves.want(me: me, id: postId); return }
                saves.set(postId, !on)
                Task {
                    do { let now = try await Backend.shared.savePost(postId, on: !on); saves.set(postId, now); session.toast(now ? "Saved." : "Removed from Saved.") }
                    catch { saves.set(postId, on); session.toast(friendlyError(error)) }
                }
            } label: {
                Image(systemName: on ? "bookmark.fill" : "bookmark").font(.system(size: 18))
                    .foregroundStyle(on ? BucksColor.onSurface : BucksColor.onSurfaceVariant).frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(on ? "Saved" : "Save").accessibilityAddTraits(on ? .isSelected : [])
            .task(id: "\(me)|\(postId)") { saves.want(me: me, id: postId) }
        }
    }
}

/// The slim one-line row under a post (it replaced the full comment box): my picture and "Add a comment…", or "View all 3 comments"
/// when there are some. Tapping it opens the comments, where the reply box is. Feed rows carry no comment text, so there is no quoted
/// top comment without a new backend call.
struct CommentPreviewRow: View {
    @Environment(AppSession.self) private var session
    let comments: Int
    let onComments: () -> Void

    private var text: String {
        switch comments {
        case ..<1: return "Add a comment…"
        case 1: return "View 1 comment"
        default: return "View all \(comments) comments"
        }
    }

    var body: some View {
        Button(action: onComments) {
            HStack(spacing: 10) {
                Avatar(initials: initials(session.me?.name ?? "?"), size: 24, photoUrl: session.me?.photoUrl)
                Text(text).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(text)
    }
}
