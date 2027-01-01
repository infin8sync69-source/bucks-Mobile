import SwiftUI
import BucksCore

/// True when the Bucks share drawer has something to offer for `t` (a switch is on); otherwise sharing uses the phone's share sheet.
@MainActor func shareDrawerOn(_ t: ShareTarget) -> Bool {
    let f = Features.shared
    return f.isOn(.socialCards) || (t.ref.kind == "post" && (f.isOn(.postSaves) || (t.publicPost && f.isOn(.shareToMoment))))
}

/// A share button for a post, page, product or job: the Bucks share drawer when it is switched on, else the phone's share sheet as
/// before this wave. Works in menus too.
struct BucksShareButton<Label: View>: View {
    @Environment(AppSession.self) private var session
    let target: ShareTarget
    @ViewBuilder let label: () -> Label
    var body: some View {
        if session.cloud, session.me != nil, shareDrawerOn(target) {
            Button { session.shareTarget = target } label: { label() }
        } else {
            // Switched off: exactly today's share text. The bucks.app web pages for these links come with the switch.
            ShareLink(item: target.external) { label() }
        }
    }
}

extension ShareTarget {
    /// What the share drawer needs for a post: its card, a line for the fallback text, and today's share sheet text (`author`).
    /// The fallback line is read by anyone in the chat, in push previews and on older builds, including people the post isn't shown
    /// to: only a PUBLIC post puts its author and words there; any other post says "A post on Bucks".
    static func post(id: String, who: String, author: String, body: String, visibility: String) -> ShareTarget {
        let isPublic = visibility == "PUBLIC"
        let snippet = String(body.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ").prefix(60))
        return ShareTarget(ref: CardRef("post", id), title: isPublic ? [who, snippet].filter { !$0.isEmpty }.joined(separator: ": ") : "A post on Bucks",
                           external: "\(author) on Bucks: \(body)", publicPost: isPublic)
    }
}

/// A chat to send to, or a Sync without a chat yet (one is started on Send).
private struct Recipient: Identifiable, Hashable {
    let id: String; let name: String; let photo: String?; let conversation: String?; let person: String?; let group: Bool
}

/// The two-zone share drawer (docs/SOCIAL_WAVE.md Brief 1). Top: the chats and Syncs I talk to most, one tap each, then a note and
/// Send without leaving the sheet. Bottom: Add to Moment (public posts), Save (posts), Copy link and Share externally.
struct ShareDrawer: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    let target: ShareTarget
    @State private var query = ""
    @State private var note = ""
    @State private var picked: [Recipient] = []
    @State private var sending = false
    @State private var saved: Bool?

    private var isPost: Bool { target.ref.kind == "post" }

    private var chats: [Recipient] {
        session.chat.inbox.filter { !$0.archived && ($0.kind == "DIRECT" || $0.kind == "GROUP") }.map { c in
            let group = c.kind == "GROUP"
            let name = (group ? c.title : c.otherName).flatMap { $0.isEmpty ? nil : $0 } ?? session.social.nameOf(c.otherId ?? "")
            return Recipient(id: "c:" + c.conversationId, name: name, photo: group ? nil : c.otherId.flatMap { session.social.photoOf($0) }, conversation: c.conversationId, person: c.otherId, group: group)
        }
    }
    private var shown: [Recipient] {
        let c = chats; let inChat = Set(c.compactMap(\.person))
        let syncs = session.social.synced.filter { !inChat.contains($0.id) }.map { Recipient(id: "p:" + $0.id, name: $0.name, photo: $0.photoUrl, conversation: nil, person: $0.id, group: false) }
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return Array((Array(c.prefix(8)) + Array(syncs.prefix(max(0, 8 - c.count)))).prefix(20)) }
        return Array((c + syncs).filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(20))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Share").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).padding(.horizontal, 20).padding(.top, 20)
            Text(target.title).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1).padding(.horizontal, 20).padding(.top, 2)
            if Features.shared.isOn(.socialCards) { sendZone }
            actionStrip
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents(Features.shared.isOn(.socialCards) ? [.medium, .large] : [.height(230)])
        .presentationDragIndicator(.visible)
        .task(id: target.id) {
            guard isPost, Features.shared.isOn(.postSaves), let me = session.me?.id else { return }
            saved = (try? await Backend.shared.savedAmong(me: me, ids: [target.ref.id]))?.contains(target.ref.id) ?? false
        }
    }

    // ---- Zone 1: send into a chat ----
    @ViewBuilder private var sendZone: some View {
        BucksField($query, placeholder: "Search chats and Syncs").padding(.horizontal, 16).padding(.vertical, 10)
        let list = shown
        if list.isEmpty {
            Muted(query.isEmpty ? "No chats yet. Sync with people to share with them." : "No chats or Syncs match.").padding(.horizontal, 20).padding(.vertical, 12)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach(list) { r in recipient(r) } }.padding(.horizontal, 14)
            }
        }
        if !picked.isEmpty {
            HStack(spacing: 8) {
                BucksField($note, placeholder: "Add a note…")
                SmallButton("Send", enabled: !sending) { send() }
            }.padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private func recipient(_ r: Recipient) -> some View {
        let on = picked.contains(r)
        return Button {
            if on { picked.removeAll { $0 == r } } else { picked = Array((picked + [r]).suffix(8)) }
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .bottomTrailing) {
                    Group { if r.group { Avatar(systemImage: "person.3.fill", size: 52) } else { Avatar(initials: initials(r.name), size: 52, photoUrl: r.photo) } }
                        .padding(2).overlay(Circle().stroke(on ? BucksColor.primary : .clear, lineWidth: 2))
                    if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(BucksColor.primary).background(Circle().fill(BucksColor.surface)) }
                }
                Text(r.name.split(separator: " ").first.map(String.init) ?? r.name).bucks(.labelMedium).foregroundStyle(BucksColor.onSurface).lineLimit(1)
            }.frame(width: 72).padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // ---- Zone 2: everything else ----
    private var actionStrip: some View {
        HStack(alignment: .top, spacing: 0) {
            if isPost, target.publicPost, Features.shared.isOn(.shareToMoment) {
                strip("plus.circle", "Add to Moment") { let id = target.ref.id; dismiss(); router.push(.momentFromPost(id)) }
            }
            if isPost, Features.shared.isOn(.postSaves) {
                let on = saved == true
                strip(on ? "bookmark.fill" : "bookmark", on ? "Saved" : "Save", selected: on) { toggleSave(on) }
            }
            strip("link", "Copy link") { copyToClipboard(target.ref.link); session.toast("Link copied.") }
            ShareLink(item: target.externalText) { stripFace("square.and.arrow.up", "Share externally", selected: false) }.buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.vertical, 12)
    }

    private func strip(_ icon: String, _ label: String, selected: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { stripFace(icon, label, selected: selected) }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func stripFace(_ icon: String, _ label: String, selected: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 20)).foregroundStyle(selected ? BucksColor.primary : BucksColor.onSurface)
                .frame(width: 48, height: 48).background(Circle().fill(BucksColor.surfaceContainerHigh))
            Text(label).bucks(.labelMedium).foregroundStyle(BucksColor.onSurface).multilineTextAlignment(.center).lineLimit(2)
        }.frame(maxWidth: .infinity).contentShape(Rectangle())
    }

    private func toggleSave(_ on: Bool) {
        guard saved != nil else { return }
        Task {
            do { let now = try await Backend.shared.savePost(target.ref.id, on: !on); saved = now; session.toast(now ? "Saved." : "Removed from Saved.") }
            catch { session.toast(friendlyError(error)) }
        }
    }

    private func send() {
        guard let me = session.me?.id, !picked.isEmpty, !sending else { return }
        sending = true
        let body = CardText.body(note: note, title: target.title, ref: target.ref); let to = picked
        Task {
            var ok = 0
            for r in to {
                do {
                    let conv: String
                    if let c = r.conversation { conv = c } else { conv = try await Backend.shared.startDirect(r.person ?? "") }
                    _ = try await Backend.shared.sendCard(conv, me: me, ref: target.ref, body: body); ok += 1
                } catch { session.toast(friendlyError(error)); break }
            }
            sending = false
            if ok > 0 {
                session.toast(ok == 1 ? "Sent to \(to[0].name)" : "Sent to \(ok) chats")
                session.chat.refreshInbox(); dismiss()
            }
        }
    }
}
