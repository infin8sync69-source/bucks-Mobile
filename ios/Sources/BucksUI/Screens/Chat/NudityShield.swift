import SwiftUI
import BucksCore
#if canImport(SensitiveContentAnalysis)
import SensitiveContentAnalysis
#endif

// Chat screen pieces for nudity reports and chat media bans (BucksCore/NudityFlags.swift). The chat screen calls each in a line:
// NudityShield around a photo or video, NudityUi.canReport for the long-press menu, and NudityChatHost above the composer.
// Android's ui/social/NudityShield.kt is the same screen with its own blur rule (docs/PARITY.md).

private struct NudityChatKindKey: EnvironmentKey { static let defaultValue = "DIRECT" }
extension EnvironmentValues {
    /// The open chat's kind (DIRECT, GROUP or LISTING), for the bubbles' NudityShield.
    var nudityChatKind: String { get { self[NudityChatKindKey.self] } set { self[NudityChatKindKey.self] = newValue } }
}

@MainActor enum NudityUi {
    static func canReport(_ m: MessageRow, chatKind: String, me: String?) -> Bool {
        NudityRules.canReport(on: NudityFlags.shared.on, mine: m.senderId == me, deleted: m.deletedAt != nil, chatKind: chatKind, mime: ChatAttachment(m.attachment)?.mime)
    }
}

/// Apple's on-device check (SensitiveContentAnalysis). It answers only when the person turned on Sensitive Content Warning in Settings
/// (or Communication Safety applies); otherwise the policy is `.disabled` and nothing is blurred. The file and the answer stay on the phone.
/// Needs the app's com.apple.developer.sensitivecontentanalysis.client entitlement; without it the policy reads as disabled.
@MainActor enum NudityCheck {
    private static var answers: [String: Bool] = [:]
    static var active: Bool {
        #if canImport(SensitiveContentAnalysis)
        SCSensitivityAnalyzer().analysisPolicy != .disabled
        #else
        false
        #endif
    }
    static func known(_ path: String) -> Bool? { answers[path] }
    static func sensitive(path: String, video: Bool) async -> Bool {
        if let a = answers[path] { return a }
        #if canImport(SensitiveContentAnalysis)
        let analyzer = SCSensitivityAnalyzer()
        guard analyzer.analysisPolicy != .disabled,
              let url = try? await Backend.shared.signedURL(bucket: "chat", path: path),
              let (tmp, _) = try? await URLSession.shared.download(from: url) else { return false }
        let ext = path.split(separator: ".").last.map(String.init) ?? (video ? "mp4" : "jpg")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("nf-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: tmp) }
        guard (try? FileManager.default.moveItem(at: tmp, to: file)) != nil else { return false }
        let hit: Bool
        if video { hit = (try? await analyzer.videoAnalysis(forFileAt: file).hasSensitiveContent().isSensitive) ?? false }
        else { hit = (try? await analyzer.analyzeImage(at: file).isSensitive) ?? false }
        answers[path] = hit
        return hit
        #else
        return false
        #endif
    }
}

/// An incoming photo or video in a direct or group chat that Apple's check finds sensitive stays blurred until tapped, with "Report nudity"
/// on it. While the check runs, the photo waits behind the same cover.
struct NudityShield<Content: View>: View {
    @Environment(\.nudityChatKind) private var chatKind
    @Environment(AppSession.self) private var session
    let m: MessageRow
    let mine: Bool
    @ViewBuilder let content: () -> Content
    @State private var verdict: Bool?
    @State private var shown = false

    var body: some View {
        let a = ChatAttachment(m.attachment)
        let flags = NudityFlags.shared
        let candidate = NudityRules.blur(on: flags.on, mine: mine, chatKind: chatKind, mime: a?.mime, sensitive: true) && NudityCheck.active
        let covered = candidate && !shown && (verdict ?? NudityCheck.known(a?.path ?? "") ?? true)
        content()
            .blur(radius: covered ? 40 : 0)
            .overlay { if covered { cover } }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .task(id: "\(a?.path ?? "")/\(candidate)") {
                guard candidate, let a else { return }
                verdict = await NudityCheck.sensitive(path: a.path, video: a.isVideo)
            }
    }

    private var cover: some View {
        VStack(spacing: 4) {
            Image(systemName: "eye.slash").font(.system(size: 20)).foregroundStyle(BucksColor.onSurface)
            Text("Tap to view").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
            Text("May contain nudity").bucks(.labelSmall).foregroundStyle(BucksColor.onSurfaceVariant).multilineTextAlignment(.center)
            if NudityUi.canReport(m, chatKind: chatKind, me: session.me?.id) {
                Button { NudityFlags.shared.asking = m } label: { Text("Report nudity").bucks(.labelLarge).foregroundStyle(BucksColor.error) }.buttonStyle(.plain).padding(.top, 4)
            }
        }
        .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BucksColor.surfaceContainerHigh.opacity(0.55))
        .contentShape(Rectangle()).onTapGesture { shown = true }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isButton).accessibilityLabel("Tap to view")
    }
}

/// Above the composer: my ban notice (with why, and how to ask for a review), and the Report nudity confirmation.
struct NudityChatHost: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    let chatKind: String
    @State private var why = false

    var body: some View {
        let flags = NudityFlags.shared
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)   // keeps the host in the layout so its confirmation can show when there is no ban notice
            if flags.blocked(chatKind), let until = flags.banUntil {
                HStack(spacing: 10) {
                    Image(systemName: "nosign").font(.system(size: 15)).foregroundStyle(BucksColor.error)
                    Text(NudityRules.bannedText(until)).bucks(.bodySmall).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                    Button { why = true } label: { Text("Why?").bucks(.labelLarge).foregroundStyle(BucksColor.primary).frame(minHeight: 40) }.buttonStyle(.plain)
                }
                .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 4).background(BucksColor.badTint)
                .alert("Photos and videos are paused", isPresented: $why) {
                    Button("Help and support") { router.push(.help) }
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("People you chat with reported photos or videos you sent as nudity. Until \(NudityRules.dateText(until)) you can't send photos, videos or files in chats. Text, voice notes and calls still work, and shop chats aren't affected.\n\nIf you think this is a mistake, ask for a review in Help and support.")
                }
            }
        }
        .confirmationDialog("Report nudity?", isPresented: asking, titleVisibility: .visible, presenting: flags.asking) { m in
            let name = sender(m)
            Button("Report", role: .destructive) { send(m, block: false) }
            Button("Report and block \(name)", role: .destructive) { send(m, block: true) }
            Button("Cancel", role: .cancel) {}
        } message: { m in
            Text("We'll review this photo or video. \(sender(m)) won't be told who reported it.")
        }
        .task(id: flags.on) { await flags.refresh() }
    }

    private var asking: Binding<Bool> { Binding(get: { NudityFlags.shared.asking != nil }, set: { if !$0 { NudityFlags.shared.asking = nil } }) }
    private func sender(_ m: MessageRow) -> String { let n = session.social.nameOf(m.senderId); return n.isEmpty ? "The sender" : n }
    private func send(_ m: MessageRow, block: Bool) {
        NudityFlags.shared.asking = nil
        Task {
            // Report first, then block: the block must not come before the report it follows from.
            do {
                try await NudityFlags.shared.report(messageId: m.id, mediaPath: ChatAttachment(m.attachment)?.path ?? "")
                session.toast("Thanks for reporting. We'll review it.")
                if block { session.social.block(m.senderId) }
            } catch { session.toast(friendlyError(error, fallback: "Couldn't send your report. Try again.")) }
        }
    }
}
