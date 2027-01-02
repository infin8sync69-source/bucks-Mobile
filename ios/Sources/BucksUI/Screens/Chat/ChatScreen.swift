import SwiftUI
import BucksCore

/// One conversation: a direct chat, a group or a listing inbox. Messages load once, then stay current through Realtime plus a light poll.
/// One row of the chat list: a date pill, the "New messages" line, or a message with its place in a run from one sender.
private enum ChatEntry: Identifiable {
    case day(Date), unread, msg(MessageRow, first: Bool, last: Bool)
    var id: String {
        switch self {
        case .day(let d): "day-\(Int(d.timeIntervalSince1970))"
        case .unread: "unread"
        case .msg(let m, _, _): m.id
        }
    }
}

/// A run: the same sender, the same day, at most five minutes apart.
private func chatEntries(_ msgs: [MessageRow], unreadFrom: String?) -> [ChatEntry] {
    let cal = Calendar.current
    func day(_ m: MessageRow) -> Date? { chatDate(m.createdAt).map { cal.startOfDay(for: $0) } }
    func sameRun(_ a: MessageRow?, _ b: MessageRow?) -> Bool {
        guard let a, let b, a.senderId == b.senderId, let ta = chatDate(a.createdAt), let tb = chatDate(b.createdAt) else { return false }
        return cal.isDate(ta, inSameDayAs: tb) && abs(tb.timeIntervalSince(ta)) <= 300
    }
    var out: [ChatEntry] = []
    for (i, m) in msgs.enumerated() {
        let prev = i > 0 ? msgs[i - 1] : nil, next = i + 1 < msgs.count ? msgs[i + 1] : nil
        if let d = day(m), prev.flatMap(day) != d { out.append(.day(d)) }
        let unread = m.id == unreadFrom
        if unread { out.append(.unread) }
        out.append(.msg(m, first: unread || !sameRun(prev, m), last: next?.id == unreadFrom || !sameRun(m, next)))
    }
    return out
}

/// One conversation: a direct chat, a group or a listing inbox. Messages load once, then stay current through Realtime plus a light poll
/// that also moves the ticks (sent, delivered, read).
struct ChatScreen: View {
    @Environment(\.openPerson) private var openPerson
    @Environment(\.openMedia) private var openMedia
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router

    @State private var msgs: [MessageRow] = []
    @State private var loaded = false
    /// A failed first load says so with a retry, instead of "No messages yet" (the 4-second poll fills it in too).
    @State private var loadFailed = false
    @State private var reload = 0
    @State private var text = ""
    @State private var receipts: ChatReceipts?
    @State private var editing: MessageRow?
    @State private var replyTo: MessageRow?
    @State private var flash: String?   // the original a reply quote jumped to, lit up for a moment
    @State private var actionsFor: MessageRow?
    /// Photos and videos open a preview first (turn, crop, caption); other files go straight away.
    @State private var preview: Picked?
    @State private var forwarding: MessageRow?
    @State private var infoFor: MessageRow?
    @State private var conv: ConversationRow?
    @State private var members: [ConversationMemberRow] = []
    @State private var recordingVoice = false
    @State private var voiceElapsed = 0
    #if os(iOS)
    @State private var voiceRecorder = VoiceRecorder()
    #endif
    @State private var showMembers = false
    @State private var pickPhoto = false
    @State private var pickFile = false
    @State private var takePhoto = false
    @State private var recordVideo = false
    @State private var sending = false
    @State private var unreadAtOpen = 0
    @State private var atBottom = true
    @State private var unseenBelow = 0
    @State private var positioned = false
    /// Shared posts, pages, products and jobs in this chat, resolved together (social wave 1).
    @State private var cards = CardCache()
    /// Plans in this chat (social wave 1, Brief 3: Screens/Social/Plans.swift), live while the chat is open.
    @State private var plans = PlanStore()
    @State private var planSheet = false
    /// Encrypted direct chats (E2eeViews.swift): the Safety number screen.
    @State private var safetySheet = false
    @FocusState private var composing: Bool

    private var chat: ChatStore { session.chat }
    private var meId: String? { session.me?.id }
    private var inboxRow: InboxRow? { chat.inbox.first { $0.conversationId == id } }
    /// The conversation row is the source of truth for kind and title; the inbox row fills in until it loads (and names the other person in a DM).
    private var kind: String { conv?.kind ?? inboxRow?.kind ?? "DIRECT" }
    private var listingTitle: String { conv?.title ?? inboxRow?.title ?? "Listing" }
    /// A listing chat is named after the shop or pro; the people who run it see the customer's name instead. Until the members load,
    /// the inbox row names the customer (the server fills other_name only for the people who run the listing).
    private var customer: String? {
        guard kind == "LISTING" else { return nil }
        if members.contains(where: { $0.profileId == meId && $0.role == "ADMIN" }) { return members.first { $0.role == "MEMBER" }.map { session.social.nameOf($0.profileId) } }
        return members.isEmpty ? inboxRow?.otherName : nil
    }
    private var title: String {
        switch kind {
        case "DIRECT": inboxRow?.title ?? "Chat"
        case "LISTING": customer ?? listingTitle
        default: conv?.title ?? inboxRow?.title ?? "Group"
        }
    }
    private var listingId: String? { conv?.listingId }
    /// The first message that was unread when the chat opened: the "New messages" line goes above it.
    private var unreadFrom: String? {
        guard loaded, unreadAtOpen > 0 else { return nil }
        return msgs.filter { $0.senderId != meId }.suffix(unreadAtOpen).first?.id
    }
    private var entries: [ChatEntry] { chatEntries(msgs, unreadFrom: unreadFrom) }
    private func senderLabel(_ m: MessageRow) -> String { m.senderId == meId ? "You" : session.social.nameOf(m.senderId) }

    var body: some View {
        base
        // Long press: everything that can be done to a message.
        .confirmationDialog(actionsFor.map(messageSummary) ?? "Message", isPresented: actionsShown, titleVisibility: .visible, presenting: actionsFor) { m in messageActions(m) }
        .bucksFullScreenCover(isPresented: previewShown) { sendPreview }
        .sheet(item: $forwarding) { m in forwardSheet(m) }
        .sheet(item: Binding(get: { infoFor.map { InfoItem(m: $0) } }, set: { if $0 == nil { infoFor = nil } })) { item in
            MessageInfoSheet(m: item.m).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showMembers) { membersSheet }
        .sheet(isPresented: $safetySheet) { SafetyNumberSheet(conversationId: id, peerId: inboxRow?.otherId ?? "", peerName: title) }
    }

    /// The chat itself with its loading and pickers; `body` adds the menus and sheets (split so each type-checks quickly).
    private var base: some View {
        VStack(spacing: 0) {
            topBar
            if kind == "DIRECT" && E2ee.shared.isEncrypted(id) { E2eeHeaderLine { safetySheet = true } }
            messageList
            if chat.uploading { ProgressView().progressViewStyle(.linear).tint(BucksColor.primary) }
            if let r = replyTo { replyBanner(r) }
            if editing != nil { editBanner }
            NudityChatHost(chatKind: kind)   // chat media ban notice and the Report nudity confirmation (nudity_flags.sql)
            composer
        }
        .bucksBackground().bucksHideNavigationBar()
        .environment(\.nudityChatKind, kind)
        .task(id: "\(id)#\(reload)") {
            // SwiftUI can reuse this screen's state when one chat opens straight after another: start each chat clean.
            if reload == 0 || msgs.isEmpty { msgs = [] }
            loaded = false; positioned = false; receipts = nil; replyTo = nil; flash = nil; editing = nil; text = ""; unseenBelow = 0; atBottom = true; conv = nil; members = []
            unreadAtOpen = inboxRow?.unread ?? 0
            conv = await chat.conversation(id)
            if let me = meId { await E2ee.shared.prepare(id, kind: kind, me: me) }   // encrypted chats: join, catch up, or start
            do { msgs = try await chat.messages(id); loadFailed = false } catch is CancellationError { return } catch { loadFailed = true }
            loaded = true
            chat.markRead(id)
            receipts = await chat.receipts(id)
        }
        .task(id: "\(id)/\(kind)") { if kind != "DIRECT" { members = await chat.members(id) } }
        .onChange(of: msgs, initial: true) { _, list in cards.want(list.filter { $0.deletedAt == nil }.compactMap { CardRef($0.card) }); if Features.shared.isOn(.chatPlans) { plans.want(list) } }
        .task(id: "\(id)/\(Features.shared.isOn(.chatPlans))") { if Features.shared.isOn(.chatPlans) { await plans.live(conversation: id) } }
        // The server posts the plan's message; load the chat again so it shows even if realtime is slow.
        .sheet(isPresented: $planSheet) { PlanSheet(conversationId: id) { Task { if let rows = try? await chat.messages(id) { msgs = rows } } } }
        .task(id: id) { await live() }
        .task(id: id) { await poll() }
        .bucksPhotoPicker(isPresented: $pickPhoto, maxCount: 1, allowVideo: true) { picked in sendPicked(picked.first) }
        .bucksFilePicker(isPresented: $pickFile) { picked in sendPicked(picked) }
        .bucksCamera(isPresented: $takePhoto, video: false) { sendPicked($0) }
        .bucksCamera(isPresented: $recordVideo, video: true) { sendPicked($0) }
    }
    private struct InfoItem: Identifiable { let m: MessageRow; var id: String { m.id } }

    private var membersSheet: some View {
        MembersSheet(conv: id, kind: kind, title: title, members: members, onReload: { Task { members = await chat.members(id) } },
                     onRenamed: { t in if var c = conv { c.title = t; conv = c } }, onLeft: { showMembers = false; router.pop() },
                     onOpenListing: listingId.map { l in { showMembers = false; router.push(.listing(l)) } })
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    // The photo/video preview and the forward sheet, also kept out of `body`.
    private var previewShown: Binding<Bool> { Binding(get: { preview != nil }, set: { if !$0 { preview = nil } }) }
    @ViewBuilder private var sendPreview: some View {
        if let p = preview { MediaPreview(picked: p, onDone: sendEdited, onCancel: { preview = nil }) }
    }
    private func sendEdited(_ out: Picked, _ caption: String) {
        preview = nil
        if out.data.count > 25 * 1024 * 1024 { session.toast("Files up to 25 MB."); return }
        Task { if let m = await chat.sendFile(id, out, caption: caption) { append(m) } }
    }
    private func forwardSheet(_ m: MessageRow) -> some View {
        ForwardSheet(message: m, exclude: id) { forwarding = nil }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    // The long-press menu, kept out of `body` so the compiler type-checks it on its own.
    private var actionsShown: Binding<Bool> { Binding(get: { actionsFor != nil }, set: { if !$0 { actionsFor = nil } }) }
    private func hasText(_ m: MessageRow) -> Bool { !m.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func canForward(_ m: MessageRow) -> Bool {
        let isCall = m.attachment?["type"]?.string == "call"
        // An encrypted message isn't forwarded in E1: its file is sealed to this chat.
        return !isCall && (hasText(m) || m.attachment != nil) && !E2ee.shared.isEnvelope(messageId: m.id)
    }
    @ViewBuilder private func messageActions(_ m: MessageRow) -> some View {
        Button("Reply") { startReply(m) }
        if canForward(m) { Button("Forward") { forwarding = m } }
        if let t = translateAction(m.id, m.body) { Button(t.label) { t.run() } } // Translate (wave 2)
        if hasText(m) { Button("Copy text") { copy(m.body) } }
        if m.senderId == meId {
            Button("Message info") { infoFor = m }
            if m.card == nil && hasText(m) && !E2ee.shared.isEnvelope(messageId: m.id) { Button("Edit") { replyTo = nil; editing = m; text = m.body; composing = true } }
            Button("Delete for everyone", role: .destructive) { delete(m) }
        } else {
            if NudityUi.canReport(m, chatKind: kind, me: meId) { Button("Report nudity", role: .destructive) { NudityFlags.shared.asking = m } }
            Button("Report message", role: .destructive) { report(m) }
        }
        Button("Close", role: .cancel) {}
    }
    private func report(_ m: MessageRow) {
        session.reportTarget = ReportTarget(kind: "MESSAGE", targetId: m.id, ownerId: m.senderId, ownerName: session.social.nameOf(m.senderId))
    }

    // MARK: top bar

    @ViewBuilder private var topBar: some View {
        switch kind {
        // The name at the top opens the other person's profile.
        case "DIRECT":
            ChatTopBar(title: title, subtitle: inboxRow?.otherId != nil ? "Tap for profile" : nil, photoUrl: inboxRow?.otherId.flatMap { session.social.photoOf($0) }, onBack: { router.pop() },
                       onTitle: inboxRow?.otherId.map { o in { openPerson?(o) } }) {
                if CallCenter.shared.available {
                    barIcon("phone", "Voice call") { placeCall("AUDIO") }
                    barIcon("video", "Video call") { placeCall("VIDEO") }
                }
            }
        case "LISTING":
            let peerPhoto = customer != nil ? members.first(where: { $0.role == "MEMBER" }).flatMap { session.social.photoOf($0.profileId) } : nil
            ChatTopBar(title: title, subtitle: customer != nil ? "Customer · about \(listingTitle)" : listingId != nil ? "Shop or pro · tap to open" : nil, photoUrl: peerPhoto, onBack: { router.pop() },
                       onTitle: listingId.map { l in { router.push(.listing(l)) } }) {
                if CallCenter.shared.available {
                    barIcon("phone", "Voice call") { placeCall("AUDIO") }
                    barIcon("video", "Video call") { placeCall("VIDEO") }
                }
                if let l = listingId { barIcon("storefront", "Open listing") { router.push(.listing(l)) } }
                barIcon("person.2", "People in this chat") { showMembers = true }
            }
        default:
            ChatTopBar(title: title, subtitle: members.isEmpty ? "Group" : "\(members.count) people · tap for details", avatarIcon: "person.2.fill", onBack: { router.pop() }, onTitle: { showMembers = true }) {
                if CallCenter.shared.available {
                    barIcon("phone", "Voice call") { placeCall("AUDIO") }
                    barIcon("video", "Video call") { placeCall("VIDEO") }
                }
                barIcon("person.2", "Members") { showMembers = true }
            }
        }
    }
    private func placeCall(_ callKind: String) {
        if kind == "GROUP" {
            Task { await CallCenter.shared.startGroup(conversationId: id, title: title, kind: callKind) { session.toast($0) } }
        } else {
            Task { await CallCenter.shared.start(conversationId: id, peerName: title, kind: callKind) { session.toast($0) } }
        }
    }
    private func barIcon(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(CallCenter.shared.starting && (label == "Voice call" || label == "Video call")).accessibilityLabel(label)
    }

    // MARK: messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if loaded && loadFailed && msgs.isEmpty {
                            LoadError("Couldn't load these messages. Check your connection.") { reload += 1 }
                        } else if loaded && msgs.isEmpty {
                            Muted(kind == "GROUP" ? "No messages yet. Say hello to the group." : kind == "LISTING" ? "No messages yet. Ask about prices, timings or availability." : "No messages yet. Say hello.")
                                .multilineTextAlignment(.center).padding(Gutter).frame(maxWidth: .infinity)
                        }
                        let rows = entries
                        let byId = Dictionary(msgs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                        ForEach(rows) { e in
                            switch e {
                            case .day(let d): DaySeparator(day: d)
                            case .unread: UnreadDivider()
                            case .msg(let m, let first, let last):
                                let mine = m.senderId == meId
                                let att = m.deletedAt == nil ? ChatAttachment(m.attachment) : nil
                                if let att, att.isCall {
                                    CallCardBubble(att: att, mine: mine, createdAt: m.createdAt, canCallBack: CallCenter.shared.available && (kind == "DIRECT" || kind == "LISTING"), onCallBack: { placeCall(att.callKind) })
                                        .id(m.id).padding(.top, first ? 6 : 2)
                                } else {
                                    let original = m.replyTo.flatMap { byId[$0] }
                                    MessageBubble(m: m, mine: mine, first: first, last: last, showSender: kind != "DIRECT" && first, sender: session.social.nameOf(m.senderId), senderPhotoUrl: kind != "DIRECT" ? session.social.photoOf(m.senderId) : nil,
                                                  tick: mine ? tickFor(m.createdAt, receipts) : nil, group: kind != "DIRECT",
                                                  quote: m.replyTo.map { _ in ReplyPreview(sender: original.map(senderLabel) ?? "", text: original.map(messageSummary) ?? "Original message not loaded", thumb: original.flatMap(replyThumb)) },
                                                  onQuote: original.map { o in { jump(to: o.id, proxy) } }, highlighted: flash == m.id,
                                                  onSender: { openPerson?(m.senderId) }, onLongPress: { if m.deletedAt == nil { actionsFor = m } },
                                                  onReply: m.deletedAt == nil ? { startReply(m) } : nil, onOpen: open,
                                                  card: m.deletedAt == nil ? CardRef(m.card) : nil, cards: cards, onCardOpen: { router.push($0) },
                                                  plans: plans, onPlanFocus: { jump(to: m.id, proxy) })
                                        .id(m.id).padding(.top, first ? 6 : 2)
                                    ScamShieldBanner(m: m, indent: kind != "DIRECT")   // Scam Shield (Brief 4): incoming only, behind scam_shield_on
                                    TranslateNote(id: m.id, text: m.body, eligible: m.card == nil && m.deletedAt == nil, mine: mine, indent: kind != "DIRECT") // Translate (wave 2)
                                }
                            }
                        }
                        // Seen while the newest message is on screen: new ones then scroll into view on their own.
                        Color.clear.frame(height: 1).id("bottom").onAppear { atBottom = true; unseenBelow = 0 }.onDisappear { atBottom = false }
                    }.padding(.horizontal, 12).padding(.vertical, 8)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: msgs.count) { old, new in
                    guard loaded else { return }
                    if !positioned { positioned = true; DispatchQueue.main.async { proxy.scrollTo(unreadFrom != nil ? "unread" : "bottom", anchor: unreadFrom != nil ? .top : .bottom) }; return }
                    if new > old { if atBottom || msgs.last?.senderId == meId { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } else { unseenBelow += new - old } }
                }
                // A plan link or reminder opened this chat: bring that plan's card into view once it is loaded (Brief 3).
                .onChange(of: "\(PlanFocus.shared.stamp)/\(msgs.count)/\(positioned)", initial: true) {
                    if positioned, let mid = PlanFocus.shared.target(id, messages: msgs) { DispatchQueue.main.async { jump(to: mid, proxy) } }
                }
                .onChange(of: loaded) { _, isLoaded in if isLoaded && !positioned && !msgs.isEmpty { positioned = true; DispatchQueue.main.async { proxy.scrollTo(unreadFrom != nil ? "unread" : "bottom", anchor: unreadFrom != nil ? .top : .bottom) } } }
                if !atBottom && !msgs.isEmpty {
                    Button { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } label: {
                        Image(systemName: "chevron.down").font(.system(size: 16, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                            .frame(width: 44, height: 44).background(Circle().fill(BucksColor.surfaceContainerHigh).shadow(color: .black.opacity(0.15), radius: 4, y: 2))
                            .overlay(alignment: .topTrailing) {
                                if unseenBelow > 0 { Text("\(unseenBelow)").bucks(.labelSmall).foregroundStyle(BucksColor.onPrimary).padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(BucksColor.primary)).offset(x: 4, y: -4) }
                            }
                    }.buttonStyle(.plain).padding(16).accessibilityLabel(unseenBelow > 0 ? "Jump to latest, \(unseenBelow) new" : "Jump to latest").transition(.scale.combined(with: .opacity))
                }
            }
        }.frame(maxHeight: .infinity)
    }

    /// Photos, videos and PDFs open inside Bucks; other documents open with the phone's own viewer. Nothing goes to a browser.
    private func open(_ a: ChatAttachment) {
        if a.isE2ee { E2eeAttachmentView.open(a, session: session); return }
        if a.isImage || a.isVideo || a.isPDF { openMedia?(.attachment(AttachmentRef(bucket: "chat", path: a.path, name: a.name, mime: a.isPDF ? "application/pdf" : a.mime))); return }
        session.toast("Opening…")
        Task {
            if let f = try? await FileOpener.download(bucket: "chat", path: a.path, name: a.name) { FileOpener.present(f) }
            else { session.toast("No app on this phone can open that file, or the download failed.") }
        }
    }
    private func copy(_ s: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = s
        #else
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        #endif
        session.toast("Copied.")
    }

    // MARK: composer

    /// Reply to a message: from a swipe right on it, or Reply in its menu. Editing gives way, and the keyboard comes up.
    private func startReply(_ m: MessageRow) { if editing != nil { editing = nil; text = "" }; replyTo = m; composing = true }
    /// Photos show a thumbnail in the quote; everything else is said in words.
    private func replyThumb(_ m: MessageRow) -> String? {
        guard m.deletedAt == nil, let a = ChatAttachment(m.attachment), a.isImage, !a.isE2ee else { return nil }
        return a.path
    }
    /// Tapping a quote: bring the original to the middle of the screen and light it up briefly so the eye finds it.
    private func jump(to messageId: String, _ proxy: ScrollViewProxy) {
        withAnimation { proxy.scrollTo(messageId, anchor: .center) }
        flash = messageId
        Task { try? await Task.sleep(for: .seconds(1.2)); if flash == messageId { withAnimation(.easeOut(duration: 0.4)) { flash = nil } } }
    }

    /// Above the composer, one line: who I'm replying to and what they said.
    private func replyBanner(_ r: MessageRow) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 14)).foregroundStyle(BucksColor.primary)
            ReplyQuote(q: ReplyPreview(sender: senderLabel(r), text: messageSummary(r), thumb: replyThumb(r)), fg: BucksColor.onSurface, accent: BucksColor.primary, lines: 1, framed: false)
            Button { replyTo = nil } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundStyle(BucksColor.onSurface.opacity(0.5)).frame(width: 40, height: 40).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Cancel reply")
        }.padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 2).background(BucksColor.surfaceContainer)
        .accessibilityElement(children: .contain).accessibilityLabel("Replying to \(senderLabel(r))")
    }

    private var editBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil").foregroundStyle(BucksColor.primary)
            Muted("Editing").frame(maxWidth: .infinity, alignment: .leading)
            Button { editing = nil; text = "" } label: { Image(systemName: "xmark").foregroundStyle(BucksColor.onSurface).frame(width: 40, height: 40).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Cancel edit")
        }.padding(.horizontal, 16).padding(.vertical, 6).background(BucksColor.surfaceContainer)
    }

    private var composer: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Group {
            if recordingVoice {
                HStack(spacing: 10) {
                    Button {
                        #if os(iOS)
                        voiceRecorder.cancel()
                        #endif
                        recordingVoice = false
                        voiceElapsed = 0
                    } label: {
                        Image(systemName: "trash.fill").font(.system(size: 18)).foregroundStyle(BucksColor.bad)
                            .frame(width: 44, height: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Discard voice message")

                    HStack(spacing: 8) {
                        Circle().fill(BucksColor.bad).frame(width: 10, height: 10)
                        Text("Recording · \(formatVoiceClock(voiceElapsed))")
                            .bucks(.labelLarge).fontWeight(.bold).foregroundStyle(BucksColor.bad)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(Capsule().fill(BucksColor.badTint))

                    Button {
                        recordingVoice = false
                        voiceElapsed = 0
                        #if os(iOS)
                        if let clip = voiceRecorder.stopAndBuild() {
                            Task { if let m = await chat.sendFile(id, clip) { append(m) } }
                        } else {
                            session.toast("Recording too short.")
                        }
                        #endif
                    } label: {
                        Image(systemName: "paperplane.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onPrimary)
                            .frame(width: 48, height: 48).background(Circle().fill(BucksColor.primary))
                    }.buttonStyle(.plain).accessibilityLabel("Send voice message")
                }
            } else {
                HStack(alignment: .bottom, spacing: 6) {
                    Menu {
                        Button { pickPhoto = true } label: { Label("Photo or video", systemImage: "photo") }.disabled(NudityFlags.shared.blocked(kind))
                        Button { takePhoto = true } label: { Label("Take photo", systemImage: "camera") }.disabled(NudityFlags.shared.blocked(kind))
                        Button { recordVideo = true } label: { Label("Record video", systemImage: "video") }.disabled(NudityFlags.shared.blocked(kind))
                        Button { pickFile = true } label: { Label("Document or PDF", systemImage: "doc") }.disabled(NudityFlags.shared.blocked(kind))
                        if Features.shared.isOn(.chatPlans) && PlanRules.canPlan(kind) { Button { planSheet = true } label: { Label("Plan", systemImage: "calendar") } }
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.system(size: 28)).foregroundStyle(BucksColor.primary.opacity(chat.uploading || editing != nil ? 0.4 : 1))
                            .frame(width: 44, height: 48).contentShape(Rectangle())
                    }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().disabled(chat.uploading || editing != nil).accessibilityLabel("Attach")
                    TextField("", text: $text, prompt: Text("Message").foregroundStyle(BucksColor.onSurfaceVariant), axis: .vertical)
                        .textFieldStyle(.plain).lineLimit(1...5).font(.bucks(.bodyLarge)).foregroundStyle(BucksColor.onSurface).focused($composing)
                        .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(BucksColor.surfaceContainerHigh))
                    if empty && editing == nil {
                        Button {
                            #if os(iOS)
                            voiceRecorder.start { ok in
                                if ok {
                                    recordingVoice = true
                                    voiceElapsed = 0
                                } else {
                                    session.toast("Allow microphone permission to send voice messages.")
                                }
                            }
                            #else
                            session.toast("Voice recording is available on iPhone.")
                            #endif
                        } label: {
                            Image(systemName: "mic.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onPrimary)
                                .frame(width: 48, height: 48)
                                .background(Circle().fill(chat.uploading ? BucksColor.onSurface.opacity(0.12) : BucksColor.primary))
                        }.buttonStyle(.plain).disabled(chat.uploading).accessibilityLabel("Record voice message")
                    } else {
                        Button(action: sendTapped) {
                            Image(systemName: editing != nil ? "checkmark" : "paperplane.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onPrimary).frame(width: 48, height: 48)
                                .background(Circle().fill(empty || sending ? BucksColor.onSurface.opacity(0.12) : BucksColor.primary))
                        }.buttonStyle(.plain).disabled(empty || sending).accessibilityLabel(editing != nil ? "Save edit" : "Send")
                    }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
        .background(BucksColor.surfaceContainerLow.ignoresSafeArea(edges: .bottom))
        .task(id: recordingVoice) {
            while recordingVoice && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard recordingVoice && !Task.isCancelled else { break }
                voiceElapsed += 1
                if voiceElapsed >= 300 {
                    recordingVoice = false
                    voiceElapsed = 0
                    #if os(iOS)
                    if let clip = voiceRecorder.stopAndBuild() {
                        if let m = await chat.sendFile(id, clip) { append(m) }
                    }
                    #endif
                }
            }
        }
        .onDisappear {
            #if os(iOS)
            voiceRecorder.cancel()
            #endif
        }
    }

    // MARK: actions

    private func sendTapped() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !sending else { return }
        if let e = editing {
            let before = msgs.first { $0.id == e.id }
            chat.editMessage(e.id, body: t) { if let before { msgs = msgs.map { $0.id == before.id ? before : $0 } } }
            msgs = msgs.map { var m = $0; if m.id == e.id { m.body = t; m.editedAt = "now" }; return m }
            editing = nil; text = ""
            return
        }
        let reply = replyTo?.id
        sending = true
        Task {
            if let m = await chat.send(id, body: t, replyTo: reply) { append(m); text = ""; replyTo = nil }
            sending = false
        }
    }
    private func delete(_ m: MessageRow) {
        chat.deleteMessage(m.id) { msgs = msgs.map { $0.id == m.id ? m : $0 } }
        msgs = msgs.map { var x = $0; if x.id == m.id { x.body = ""; x.attachment = nil; x.deletedAt = "now" }; return x }
    }
    /// Photos and videos from the gallery or camera; a file that can't be read (or is over 25 MB) says so instead of doing nothing.
    private func sendPicked(_ f: Picked?) {
        guard let f else { session.toast("Couldn't open that file. Files up to 25 MB."); return }
        if f.data.count > 25 * 1024 * 1024 { session.toast("Files up to 25 MB."); return }
        if f.isImage || f.isVideo { preview = f; return }
        Task { if let m = await chat.sendFile(id, f) { append(m) } }
    }
    private func append(_ m: MessageRow) { if !msgs.contains(where: { $0.id == m.id }) { msgs.append(m) } }

    // MARK: live updates

    private func live() async {
        for await change in Backend.shared.changes(table: "messages", filter: "conversation_id=eq.\(id)", events: ["INSERT"]) {
            guard let data = change.record, let raw = Backend.shared.decodeRecord(MessageRow.self, from: data), !msgs.contains(where: { $0.id == raw.id }) else { continue }
            let m = await chat.reveal(raw)
            await session.social.namesFor([m.senderId])
            append(m)
            if m.senderId != meId { chat.markRead(id) }
        }
    }
    /// Realtime is a nudge; this keeps the chat right when it is slow, and picks up edits, deletes and receipts.
    private func poll() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if Task.isCancelled { return }
            if let r = await chat.receipts(id) { receipts = r }
            guard let rows = try? await chat.messages(id) else { continue }
            let newFromOthers = rows.contains { r in r.senderId != meId && !msgs.contains(where: { $0.id == r.id }) }
            // A message I sent or that Realtime delivered while this poll was on its way is newer than the page it fetched: keep it.
            let newest = rows.last?.createdAt ?? ""
            let late = msgs.filter { m in !rows.contains(where: { $0.id == m.id }) && m.createdAt > newest }
            let merged = rows + late
            if merged != msgs { msgs = merged }
            if newFromOthers { chat.markRead(id) }
        }
    }
}

// MARK: - Pieces

/// Title row for a group or listing chat: the title itself opens the members sheet or the listing.
private struct ChatTopBar<Actions: View>: View {
    let title: String
    let subtitle: String?
    var photoUrl: String? = nil
    var avatarIcon: String? = nil
    let onBack: () -> Void
    let onTitle: (() -> Void)?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onBack) { Image(systemName: "arrow.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Back")
            let label = HStack(spacing: 10) {
                if let avatarIcon { Avatar(systemImage: avatarIcon, size: 36) }
                else { Avatar(initials: initials(title.isEmpty ? "?" : title), size: 36, photoUrl: photoUrl) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    if let subtitle { Muted(subtitle, maxLines: 1) }
                }
            }.padding(.horizontal, 4).padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            if let onTitle { Button(action: onTitle) { label }.buttonStyle(.plain) } else { label }
            actions
        }.padding(.horizontal, 8).padding(.vertical, 6)
    }
}

/// Keeps a bubble as wide as its content, up to `maxWidth` (widthIn(max) in Compose).
private struct WrapMax: Layout {
    var maxWidth: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let v = subviews.first else { return .zero }
        return v.sizeThatFits(ProposedViewSize(width: min(proposal.width ?? maxWidth, maxWidth), height: proposal.height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}


private struct MessageBubble: View {
    let m: MessageRow
    let mine: Bool
    let first: Bool
    let last: Bool
    let showSender: Bool
    let sender: String
    var senderPhotoUrl: String? = nil
    let tick: Tick?
    let group: Bool
    let quote: ReplyPreview?
    var onQuote: (() -> Void)?
    var highlighted = false
    var onSender: (() -> Void)? = nil
    let onLongPress: () -> Void
    var onReply: (() -> Void)?
    let onOpen: (ChatAttachment) -> Void
    /// A shared post, page, product or job, and where its resolved state lives (social wave 1).
    var card: CardRef? = nil
    var cards: CardCache? = nil
    var onCardOpen: (Route) -> Void = { _ in }
    /// Plan cards (Brief 3) show the chat's PlanStore instead of the generic card.
    var plans: PlanStore? = nil
    var onPlanFocus: () -> Void = {}
    /// Swipe right to reply (ReplySwipe): the bubble follows the finger, a reply arrow shows behind it, and past `replyAt` a tap of
    /// haptics says letting go will reply. Scrolling and the back swipe from the left edge are left alone.
    @State private var swipe: CGFloat = 0
    @State private var armed = false
    private let replyAt: CGFloat = 60

    var body: some View {
        let fg = mine ? BucksColor.onPrimary : BucksColor.onSurface
        let accent = mine ? BucksColor.onPrimary : BucksColor.primary
        let attachment = m.deletedAt == nil ? ChatAttachment(m.attachment) : nil
        let shape = bubbleShape(mine: mine, first: first, last: last)
        // With a card, only the note shows: the last line (title and link) is for older builds.
        let shownBody = card.map { CardText.note(m.body, ref: $0) } ?? TranslateCenter.shared.shown(m.id, m.body).trimmingCharacters(in: .whitespacesAndNewlines) // Translate (wave 2)
        HStack(alignment: .bottom, spacing: 0) {
            if mine { Spacer(minLength: 40) }
            if !mine && group {
                if first {
                    Avatar(initials: initials(sender.isEmpty ? "?" : sender), size: 26, photoUrl: senderPhotoUrl)
                        .padding(.trailing, 6)
                        .onTapGesture { onSender?() }
                } else {
                    Spacer().frame(width: 32)
                }
            }
            WrapMax(maxWidth: 300) {
                VStack(alignment: .trailing, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        // Groups and listing inboxes have several people on the other side, so the first bubble of each run carries its sender.
                        if !mine && showSender {
                            Text(sender).bucks(.labelMedium).foregroundStyle(BucksColor.primary).padding(.horizontal, 9).padding(.top, 5).onTapGesture { onSender?() }.accessibilityAddTraits(.isButton).accessibilityHint("Opens \(sender)'s profile")
                        }
                        if let q = quote { ReplyQuote(q: q, fg: fg, accent: accent, onTap: onQuote).padding(.horizontal, 1).padding(.top, 1) }
                        if let a = attachment { attachmentView(a, fg) }
                        if let card {
                            if card.kind == "plan", Features.shared.isOn(.chatPlans), let plans { PlanCardView(store: plans, planId: card.id, fg: fg, onFocus: onPlanFocus).padding(2) }
                            // A plan card while chat_plans_on is 0 stays read-only; it is in this chat already, so tapping it only lights it up.
                            else { ChatCardView(ref: card, card: cards?.resolved[card], fg: fg, onOpen: card.kind == "plan" ? { _ in onPlanFocus() } : onCardOpen, onVoted: { cards?.refresh(card) }).padding(2) }
                        }
                        if m.deletedAt == nil, m.momentId != nil {
                            Text("Replied to a moment").bucks(.labelSmall).foregroundStyle(fg.opacity(0.75)).padding(.horizontal, 9).padding(.top, 5)
                        }
                        if m.deletedAt != nil {
                            Text("Message deleted").font(.bucks(.bodyMedium)).italic().foregroundStyle(fg.opacity(0.7)).padding(.horizontal, 9).padding(.vertical, 6)
                        } else if !shownBody.isEmpty {
                            Text(Links.attributed(shownBody, color: accent)).bucks(.bodyLarge).foregroundStyle(fg).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.horizontal, 9).padding(.top, m.momentId != nil ? 2 : 5)
                        }
                    }
                    // Time, "edited" and, on my messages, the ticks: bottom right of the bubble.
                    HStack(spacing: 4) {
                        Text([m.editedAt != nil ? "edited" : nil, chatClock(m.createdAt)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .bucks(.labelSmall).foregroundStyle(fg.opacity(0.7))
                        if let tick, m.deletedAt == nil { TickMark(tick: tick, fg: fg, group: group) }
                    }.padding(.leading, 9).padding(.trailing, 7).padding(.top, 1).padding(.bottom, 3)
                }
                .padding(3)
                .background(shape.fill(mine ? BucksColor.primary : BucksColor.surfaceContainerHigh))
                .contentShape(shape)
                .onLongPressGesture { onLongPress() }
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Reply") { onReply?() }
                .accessibilityAction(named: "More") { onLongPress() }
            }
            if !mine { Spacer(minLength: 40) }
        }
        .offset(x: swipe)
        .background(alignment: .leading) {
            Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(armed ? BucksColor.onPrimary : BucksColor.onSurface.opacity(0.7))
                .frame(width: 32, height: 32).background(Circle().fill(armed ? BucksColor.primary : BucksColor.surfaceContainerHigh))
                .scaleEffect(0.6 + 0.4 * min(swipe / replyAt, 1)).opacity(Double(min(swipe / replyAt, 1)))
                .padding(.leading, 4).accessibilityHidden(true)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(BucksColor.primary.opacity(highlighted ? 0.16 : 0)).padding(.horizontal, -6).padding(.vertical, -2))
        .animation(.easeOut(duration: 0.25), value: highlighted)
        .modifier(ReplySwipe(enabled: onReply != nil, swipe: $swipe, armed: $armed, replyAt: replyAt) { onReply?() })
    }

    @ViewBuilder private func attachmentView(_ a: ChatAttachment, _ fg: Color) -> some View {
        if a.isE2ee {
            NudityShield(m: m, mine: mine) { E2eeAttachmentView(a: a, fg: fg) }   // the blur and Report nudity cover encrypted files too
        } else if a.isImage {
            NudityShield(m: m, mine: mine) { SignedImage(bucket: "chat", path: a.path).frame(width: 240, height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle())
                .onTapGesture { onOpen(a) }.accessibilityLabel("Photo").accessibilityAddTraits(.isButton) }
        } else if a.isAudio {
            VoiceNoteBubble(a: a, fg: fg, accent: mine ? BucksColor.onPrimary : BucksColor.primary)
        } else if a.isPDF {
            PdfCard(a: a, fg: fg) { onOpen(a) }
        } else {
            NudityShield(m: m, mine: mine) { Button { onOpen(a) } label: {
                HStack(spacing: 10) {
                    Image(systemName: a.isVideo ? "play.circle.fill" : "doc.text").font(.system(size: 24)).foregroundStyle(fg)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(a.name).bucks(.titleSmall).foregroundStyle(fg).lineLimit(1)
                        Text(humanFileSize(a.size)).bucks(.labelSmall).foregroundStyle(fg.opacity(0.8))
                    }
                }
                .padding(12).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.10)))
            }.buttonStyle(.plain) }
        }
    }
}
