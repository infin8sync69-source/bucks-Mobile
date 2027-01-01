import SwiftUI
import BucksCore

/// Forward a message: tick one or more of my chats, then Send (Android's ForwardSheet). Sending happens on this phone
/// (ChatStore.forward).
struct ForwardSheet: View {
    @Environment(AppSession.self) private var session
    let message: MessageRow
    let exclude: String
    let onDismiss: () -> Void
    @State private var picked: Set<String> = []
    @State private var sending = false

    private var chats: [InboxRow] { session.chat.inbox.filter { !$0.archived && $0.conversationId != exclude } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Forward to").font(.bucks(.titleLarge)).foregroundStyle(BucksColor.onSurface).padding(.horizontal, 20).padding(.top, 20)
            Text(messageSummary(message)).font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2).padding(.horizontal, 20)
            if chats.isEmpty { Muted("No chats yet. Sync with someone or start a group first.").padding(20) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(chats) { c in
                        let name = c.otherName ?? c.title ?? (c.kind == "GROUP" ? "Group" : "Chat")
                        let on = picked.contains(c.conversationId)
                        ListRow(name, onTap: { toggle(c.conversationId) }) {
                            if c.kind == "GROUP" { Avatar(systemImage: "person.2.fill", size: 40) }
                            else { Avatar(initials: initials(name), size: 40, photoUrl: c.otherId.flatMap { session.social.photoOf($0) }) }
                        } trailing: {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(on ? BucksColor.primary : BucksColor.onSurfaceVariant)
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            PrimaryButton(picked.isEmpty ? "Forward" : "Send to \(picked.count) chat\(picked.count == 1 ? "" : "s")", enabled: !picked.isEmpty && !sending) {
                sending = true
                Task {
                    let n = await session.chat.forward(message, to: Array(picked))
                    sending = false
                    if n > 0 { session.toast("Forwarded to \(n) chat\(n == 1 ? "" : "s")"); onDismiss() }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .bucksBackground()
        .task { session.chat.refreshInbox() }
    }

    private func toggle(_ id: String) { if picked.contains(id) { picked.remove(id) } else { picked.insert(id) } }
}
