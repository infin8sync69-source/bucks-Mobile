import SwiftUI
import BucksCore

/// The inbox (Messages and Alerts in one place), the same on every tab (Android's InboxButton): always the last header action, one icon
/// and size. Its dot shows unread messages or alerts; with only alerts waiting it opens on the Alerts side, otherwise on Messages.
struct InboxButton: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    /// On a cover photo: the frosted circle of the buttons beside it, so it reads over any picture.
    var glass = false

    var body: some View {
        let chats = session.chat.unread, alerts = session.chat.notesUnread, total = chats + alerts
        let label = total > 0 ? "Inbox, \(total) new" : "Inbox"
        let open = { router.push(chats == 0 && alerts > 0 ? .notifications : .messages) }
        if glass { GlassIconButton("tray", label: label, dot: total > 0, action: open) }
        else { HeaderIconButton("tray", label: label, dot: total > 0, action: open) }
    }
}
