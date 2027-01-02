import Foundation
import Observation

/// Port of the Android `Social` inbox and chat half: the inbox, the Notifications tab, messages, attachments, read receipts,
/// muting, groups and listing chats. Every action reports a failure as a toast.
@MainActor @Observable
public final class ChatStore {
    @ObservationIgnored public unowned let session: AppSession
    public init(session: AppSession) { self.session = session }

    public private(set) var inbox: [InboxRow] = []
    /// The last inbox load failed: the list says so with a retry instead of "no conversations yet".
    public private(set) var inboxFailed = false
    /// Notifications (Messages screen, second tab): what needs my attention besides chat.
    public private(set) var notes: [NotificationRow] = []
    /// True while a photo or file is uploading.
    public private(set) var uploading = false

    public var notesUnread: Int { notes.filter { $0.readAt == nil }.count }
    /// The badge on the messages icon: unread chats plus unread notifications. Reading it starts the background refresh (see `supervise`).
    /// The badge on the Messages icon: unread chats. Notifications have their own bell (`notesUnread`).
    public var unread: Int { superviseOnce(); return inbox.reduce(0) { $0 + $1.unread } }

    private var me: ProfileRow? { session.me }
    @ObservationIgnored private var supervisor: Task<Void, Never>?

    // MARK: lifecycle

    /// Keeps the badge fresh while the app is open: loads everything once a profile exists, then one small check every minute
    /// (like the poller `Social.signedIn` starts on Android). Starts itself the first time `unread` is read; clears on sign-out.
    private func superviseOnce() {
        guard supervisor == nil else { return }
        supervisor = Task { @MainActor [weak self] in
            var signedInAs: String?
            var tick = 0
            while !Task.isCancelled {
                guard let self else { return }
                if let id = self.session.me?.id {
                    if signedInAs != id { signedInAs = id; tick = 0; self.session.social.signedIn(); await self.refreshInboxNow() }
                    if tick % 30 == 0 { await E2ee.shared.start(me: id) }   // encrypted chats: puts this phone in the key directory
                    else if tick % 30 == 0 { self.inbox = (try? await Backend.shared.inbox()) ?? self.inbox; self.notes = (try? await Backend.shared.notifications()) ?? self.notes; try? await Backend.shared.markChatsDelivered() }
                    tick += 1
                } else if signedInAs != nil { signedInAs = nil; self.signedOut(); self.session.social.signedOut() }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
    public func signedOut() { inbox = []; notes = []; E2ee.shared.signedOut() }

    @discardableResult
    private func go(_ block: @escaping @MainActor () async throws -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            do { try await block() } catch is CancellationError {} catch { session.toast(friendlyError(error)) }
        }
    }

    // MARK: inbox and notifications

    public func refreshInbox() { go { await self.refreshInboxNow() } }
    func refreshInboxNow() async {
        do { inbox = try await Backend.shared.inbox(); inboxFailed = false } catch is CancellationError { return } catch { inboxFailed = true; session.toast(friendlyError(error)); return }
        await session.social.namesFor(inbox.compactMap(\.otherId))
        if let n = try? await Backend.shared.notifications() { notes = n }
        // The inbox is on this phone now: every sender's message counts as delivered (their second tick).
        try? await Backend.shared.markChatsDelivered()
    }
    public func markNoteRead(_ id: String) {
        notes = notes.map { var n = $0; if n.id == id, n.readAt == nil { n.readAt = "now" }; return n }
        Task { try? await Backend.shared.markNotificationsRead([id]) }
    }
    public func markAllNotesRead() {
        notes = notes.map { var n = $0; if n.readAt == nil { n.readAt = "now" }; return n }
        go { try await Backend.shared.markNotificationsRead() }
    }
    /// Gone from the list at once; a delete the server refused puts the alert back where it was.
    public func deleteNote(_ id: String) {
        guard let at = notes.firstIndex(where: { $0.id == id }) else { return }
        let removed = notes.remove(at: at)
        go { [weak self] in
            do { try await Backend.shared.deleteNotification(id) } catch {
                if let self, !(error is CancellationError), !self.notes.contains(where: { $0.id == id }) { self.notes.insert(removed, at: min(at, self.notes.count)) }
                throw error
            }
        }
    }

    // MARK: chat

    /// Opens (or creates) the direct chat with `other`; nil after a failure (already toasted).
    public func openDirect(_ other: String) async -> String? {
        do { return try await Backend.shared.startDirect(other) } catch is CancellationError { return nil } catch { session.toast(friendlyError(error)); return nil }
    }
    public func messages(_ conv: String) async throws -> [MessageRow] {
        let rows = try await Backend.shared.messages(conv)
        await session.social.namesFor(rows.map(\.senderId))
        return await E2ee.shared.reveal(rows, conversation: conv, me: me?.id)
    }
    /// One message as this phone shows it (a Realtime insert): an encrypted one decrypted.
    public func reveal(_ m: MessageRow) async -> MessageRow { await E2ee.shared.reveal([m], conversation: m.conversationId, me: me?.id).first ?? m }
    /// In an encrypted chat: seals the payload, sends the envelope and keeps my own copy of the text.
    private func sendSealed(_ conv: String, me: String, payload: E2eePayload, replyTo: String?) async throws -> MessageRow {
        let body: String
        do { body = try await E2ee.shared.seal(conv, me: me, payload: payload) }
        catch E2eeError.tooLong { throw E2eeSendError(text: E2eeCopy.tooLong) }
        catch { throw E2eeSendError(text: E2eeCopy.settingUp) }
        do { return E2ee.shared.remember(try await Backend.shared.send(conv, me: me, body: body, replyTo: replyTo), payload: payload) }
        catch { if let t = E2eeRules.sendError(code: errorCode(error)) { throw E2eeSendError(text: t) }; throw error }
    }
    /// Sends a text message; the stored row, or nil after a failure (already toasted).
    public func send(_ conv: String, body: String, replyTo: String? = nil) async -> MessageRow? {
        guard let p = me else { return nil }
        do {
            if E2ee.shared.isEncrypted(conv) { return try await sendSealed(conv, me: p.id, payload: E2eePayload(text: body), replyTo: replyTo) }
            return try await Backend.shared.send(conv, me: p.id, body: body, replyTo: replyTo)
        } catch is CancellationError { return nil } catch { session.toast((error as? E2eeSendError)?.text ?? E2eeRules.sendError(code: errorCode(error)) ?? friendlyError(error)); return nil }
    }
    /// Uploads the file to the `chat` bucket and sends it as an attachment.
    /// A file, with an optional caption as the same message's text.
    public func sendFile(_ conv: String, _ f: Picked, caption: String = "") async -> MessageRow? {
        guard let p = me else { return nil }
        if NudityFlags.shared.refuses(inbox.first { $0.conversationId == conv }?.kind, mime: f.mime, name: f.name) { session.toast(NudityRules.bannedText(NudityFlags.shared.banUntil)); return nil }
        uploading = true; defer { uploading = false }
        do {
            if E2ee.shared.isEncrypted(conv) {
                let file = try await E2ee.shared.sealFile(conv, f)
                return try await sendSealed(conv, me: p.id, payload: E2eePayload(text: caption, file: file), replyTo: nil)
            }
            let path = "\(conv)/\(f.objectName())"
            try await Backend.shared.upload(bucket: "chat", path: path, data: f.data, contentType: f.mime)
            return try await Backend.shared.send(conv, me: p.id, body: caption, attachment: FileRef(path: path, name: f.name, mime: f.mime, size: f.data.count))
        } catch is CancellationError { return nil } catch { session.toast((error as? E2eeSendError)?.text ?? E2eeRules.sendError(code: errorCode(error)) ?? friendlyError(error)); return nil }
    }

    /// Forwards a message to other chats, from this phone: its text as it reads here, and its file downloaded once and uploaded
    /// again into each chat (a chat's files are readable only by that chat's members). Returns how many chats it reached; a
    /// failure toasts and stops there.
    public func forward(_ m: MessageRow, to convs: [String]) async -> Int {
        guard let p = me else { return 0 }
        uploading = true; defer { uploading = false }
        var sent = 0
        do {
            let a = m.attachment
            var file: Data?
            if let path = a?["path"]?.string, !path.isEmpty {
                let url = try await Backend.shared.signedURL(bucket: "chat", path: path)
                file = try await URLSession.shared.data(from: url).0
            }
            for conv in convs {
                if file != nil, NudityFlags.shared.refuses(inbox.first { $0.conversationId == conv }?.kind, mime: a?["mime"]?.string, name: a?["name"]?.string) { session.toast(NudityRules.bannedText(NudityFlags.shared.banUntil)); continue }
                var ref: FileRef?
                if let data = file {
                    let f = Picked(data: data, name: a?["name"]?.string ?? "file", mime: a?["mime"]?.string ?? "application/octet-stream")
                    let path = "\(conv)/\(f.objectName())"
                    try await Backend.shared.upload(bucket: "chat", path: path, data: data, contentType: f.mime)
                    ref = FileRef(path: path, name: f.name, mime: f.mime, size: data.count)
                }
                _ = try await Backend.shared.send(conv, me: p.id, body: m.body, attachment: ref)
                sent += 1
            }
        } catch is CancellationError {} catch { session.toast(friendlyError(error)) }
        refreshInbox()
        return sent
    }
    public func markRead(_ conv: String) {
        go { try await Backend.shared.markRead(conv); self.inbox = self.inbox.map { var r = $0; if r.conversationId == conv { r.unread = 0 }; return r } }
    }
    public func seenUpTo(_ conv: String) async -> String? { (try? await Backend.shared.seenUpTo(conv)) ?? nil }
    /// Both ticks for a chat; nil when they couldn't be fetched (the screen keeps what it had).
    /// Until the database has chat_receipts (schema.sql "Receipts"), "seen" alone, as before.
    public func receipts(_ conv: String) async -> ChatReceipts? {
        do { return try await Backend.shared.chatReceipts(conv) } catch {
            guard let seen = try? await Backend.shared.seenUpTo(conv) else { return nil }
            return ChatReceipts(seenUpTo: seen)
        }
    }
    /// Message info for one of my messages, with the names loaded; nil after a failure.
    public func messageReceipts(_ id: String) async -> [MessageReceipt]? {
        guard let rows = try? await Backend.shared.messageReceipts(id) else { return nil }
        await session.social.namesFor(rows.map(\.profileId))
        return rows
    }
    /// The chat shows an edit or delete at once; `onFailed` puts the message back when the server refused it (the error is toasted too).
    public func editMessage(_ id: String, body: String, onFailed: @escaping @MainActor () -> Void = {}) { go { try await Self.orUndo(onFailed) { try await Backend.shared.editMessage(id, body: body) } } }
    public func deleteMessage(_ id: String, onFailed: @escaping @MainActor () -> Void = {}) { go { try await Self.orUndo(onFailed) { try await Backend.shared.deleteMessage(id) } } }
    private static func orUndo(_ undo: @MainActor () -> Void, _ block: () async throws -> Void) async throws {
        do { try await block() } catch is CancellationError { throw CancellationError() } catch { undo(); throw error }
    }
    public func mute(_ conv: String, on: Bool) {
        go {
            guard let p = self.me else { return }
            try await Backend.shared.mute(conv, me: p.id, untilIso: on ? "2999-01-01T00:00:00Z" : nil)
            await self.refreshInboxNow()
        }
    }
    /// A short-lived URL for a private file (nil when it can't be signed).
    public func fileURL(_ bucket: String, _ path: String) async -> URL? { try? await Backend.shared.signedURL(bucket: bucket, path: path) }

    // MARK: groups and listing chats

    /// The conversation's own row: kind, title and listing id. Nil when I'm not a member.
    public func conversation(_ conv: String) async -> ConversationRow? { (try? await Backend.shared.conversation(conv)) ?? nil }
    /// Members of a group or listing inbox, admins first, with their names loaded into the names cache.
    public func members(_ conv: String) async -> [ConversationMemberRow] {
        guard let rows = try? await Backend.shared.conversationMembers(conv) else { return [] }
        await session.social.namesFor(rows.map(\.profileId))
        return rows
    }
    /// Only synced people can be in a group (the database drops anyone else). Returns the new conversation id; nil after a failure (already toasted).
    public func createGroup(title: String, members: [String]) async -> String? {
        do {
            let id = try await Backend.shared.createGroup(title: title.trimmingCharacters(in: .whitespacesAndNewlines), members: members)
            await refreshInboxNow(); session.toast("Group created."); return id
        } catch is CancellationError { return nil } catch { session.toast(friendlyError(error)); return nil }
    }
    public func renameGroup(_ conv: String, title: String, then: @escaping () -> Void = {}) {
        go { try await Backend.shared.renameGroup(conv, title: title.trimmingCharacters(in: .whitespacesAndNewlines)); await self.refreshInboxNow(); self.session.toast("Group renamed."); then() }
    }
    /// `onFailed` runs after a failure (already toasted) so the sheet can offer the button again.
    public func addToGroup(_ conv: String, members: [String], then: @escaping () -> Void = {}, onFailed: @escaping () -> Void = {}) {
        go {
            do {
                let n = try await Backend.shared.addGroupMembers(conv, members: members)
                self.session.toast(n == 0 ? "Nobody new was added. Only people synced with you can join." : n == 1 ? "1 person added." : "\(n) people added."); then()
            } catch { onFailed(); throw error }
        }
    }
    public func removeFromGroup(_ conv: String, member: String, then: @escaping () -> Void = {}) {
        go { try await Backend.shared.removeGroupMember(conv, member: member); self.session.toast("\(self.session.social.nameOf(member)) removed."); then() }
    }
    /// Leaving deletes my membership row; the chat leaves my inbox and I can't read it any more.
    public func leaveConversation(_ conv: String, then: @escaping () -> Void = {}) {
        go {
            guard let p = self.me else { return }
            try await Backend.shared.leaveConversation(conv, me: p.id)
            self.inbox.removeAll { $0.conversationId == conv }; self.session.toast("You left the group."); then()
        }
    }
}

/// A group with no name given: its first members' first names, at most 60 characters ("Asha, Ravi and 2 more").
public func defaultGroupName(_ names: [String]) -> String {
    let first = names.map { String($0.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "") }.filter { !$0.isEmpty }
    let shown = Array(first.prefix(3)), more = first.count - shown.count
    let base: String
    if shown.isEmpty { base = "Group" }
    else if more > 0 { base = shown.joined(separator: ", ") + " and \(more) more" }
    else if shown.count == 1 { base = shown[0] }
    else { base = shown.dropLast().joined(separator: ", ") + " and " + shown.last! }
    return String(base.prefix(60))
}
