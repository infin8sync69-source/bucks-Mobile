import SwiftUI
import Network
import BucksCore
#if canImport(Translation)
import Translation
#endif

/// Social wave 2, Translate: "Translate" on posts, comments and chat messages, with "Show original" one tap away. Everything runs on
/// this phone with Apple's Translation framework (iOS 18 / macOS 15; hidden on older systems), only when tapped, and only for
/// switched-on languages (`Translate` in BucksCore). Same screens and copy as Android (ui/social/Translate.kt).
enum TranslateState: Equatable {
    case working(String)
    case shown(String, from: String)
    case failed(String)
}

/// Shared by every translatable text on screen. Cleared when the last of them goes away; the framework closes its sessions with them.
@MainActor @Observable
final class TranslateCenter {
    static let shared = TranslateCenter()
    struct Ask: Equatable { var key: String; var text: String; var src: String; var tgt: String }
    /// The translation a host view runs through `.translationTask`. `prepare` downloads the languages first (after the person agreed).
    struct Job: Equatable { var key: String; var text: String; var src: String; var tgt: String; var prepare: Bool; var nonce = UUID() }

    private(set) var states: [String: TranslateState] = [:]
    /// key -> detected source language, only for texts Translate can be offered on.
    private(set) var sources: [String: String] = [:]
    var asking: Ask?
    private(set) var job: Job?
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var path: NWPathMonitor?

    /// True where the programmatic Translation session exists. Elsewhere Translate isn't shown at all.
    nonisolated static var supported: Bool {
        #if canImport(Translation)
        if #available(iOS 18, macOS 15, *) { return true }
        #endif
        return false
    }

    /// One key per text, so an edited post or message is detected and translated again.
    func key(_ id: String, _ text: String) -> String { "\(id):\(text.hashValue)" }

    func attach() {
        users += 1
        if path == nil { let p = NWPathMonitor(); p.start(queue: .main); path = p }
    }
    func detach() {
        users -= 1
        guard users <= 0 else { return }
        users = 0; states = [:]; sources = [:]; asking = nil; job = nil
        path?.cancel(); path = nil
    }

    /// The phone's language (iOS has no in-app language choice); nil when that one is switched off or unsupported.
    func target() -> String? { Translate.target(app: nil, device: Locale.preferredLanguages.first, on: Features.shared.onNames) }

    /// The text to show: the translation while it is on, else `text`.
    func shown(_ id: String, _ text: String) -> String {
        if case .shown(let t, _)? = states[key(id, text)] { return t }
        return text
    }
    func canOffer(_ id: String, _ text: String) -> Bool { sources[key(id, text)] != nil }
    func isShown(_ id: String, _ text: String) -> Bool { if case .shown? = states[key(id, text)] { return true }; return false }
    func showOriginal(_ id: String, _ text: String) { states[key(id, text)] = nil }

    func detect(_ id: String, _ text: String, eligible: Bool) {
        let k = key(id, text)
        let tgt = eligible && Self.supported ? target() : nil
        let src = tgt != nil ? Translate.detect(text) : nil
        if Translate.canOffer(text: text, source: src, target: tgt, on: Features.shared.onNames), let src { sources[k] = src } else { sources[k] = nil }
    }

    /// Tapped Translate: asks to download the languages first when they aren't on the phone, else translates.
    func translate(_ id: String, _ text: String) {
        let k = key(id, text)
        guard let src = sources[k], let tgt = target() else { return }
        if let done = Translate.cached(src, tgt, text) { states[k] = .shown(done, from: src); return }
        states[k] = .working("Translating…")
        Task {
            switch await Self.status(src, tgt) {
            case .installed?: job = Job(key: k, text: text, src: src, tgt: tgt, prepare: false)
            case .supported?: states[k] = nil; asking = Ask(key: k, text: text, src: src, tgt: tgt)
            case nil: states[k] = .failed("Couldn't translate this. Try again.")
            }
        }
    }

    /// The person agreed to the download. On mobile data it waits unless they allowed it.
    func download(_ a: Ask, mobileData: Bool) {
        asking = nil
        if !mobileData, path?.currentPath.isExpensive ?? false { states[a.key] = .failed("Connect to Wi-Fi to download, or allow mobile data."); return }
        states[a.key] = .working("Downloading…")
        job = Job(key: a.key, text: a.text, src: a.src, tgt: a.tgt, prepare: true)
    }

    func finish(_ j: Job, _ out: String?) {
        guard job == j else { return }
        job = nil
        if let out { Translate.keep(j.src, j.tgt, j.text, out); states[j.key] = .shown(out, from: j.src) }
        else { states[j.key] = .failed(j.prepare ? "Couldn't download. Try again." : "Couldn't translate this. Try again.") }
    }

    private enum Status { case installed, supported }
    private static func status(_ src: String, _ tgt: String) async -> Status? {
        #if canImport(Translation)
        if #available(iOS 18, macOS 15, *) {
            switch await LanguageAvailability().status(from: Locale.Language(identifier: src), to: Locale.Language(identifier: tgt)) {
            case .installed: return .installed
            case .supported: return .supported
            default: return nil
            }
        }
        #endif
        return nil
    }
}

/// For a chat message's long-press menu: "Translate" or "Show original" and what it does, or nil when neither applies.
@MainActor func translateAction(_ id: String, _ text: String) -> (label: String, run: () -> Void)? {
    let c = TranslateCenter.shared
    if c.isShown(id, text) { return ("Show original", { c.showOriginal(id, text) }) }
    if c.canOffer(id, text) { return ("Translate", { c.translate(id, text) }) }
    return nil
}

/// A post's or comment's text with a small "Translate" link under it, when it can be translated.
struct TranslatableText<Content: View>: View {
    let id: String
    let text: String
    @ViewBuilder var content: (String) -> Content

    var body: some View {
        if TranslateCenter.supported, Features.shared.isOn(.translate) {
            VStack(alignment: .leading, spacing: 0) {
                content(TranslateCenter.shared.shown(id, text))
                TranslateLine(id: id, text: text, offer: true)
            }.modifier(TranslateWatch(id: id, text: text, eligible: true))
        } else {
            content(text)
        }
    }
}

/// Under a chat bubble: "Translated from Hindi · Show original", progress or an error. Translate itself is in the long-press menu.
struct TranslateNote: View {
    let id: String
    let text: String
    let eligible: Bool
    let mine: Bool
    var indent = false

    var body: some View {
        if TranslateCenter.supported, Features.shared.isOn(.translate), eligible {
            HStack(spacing: 0) {
                if mine { Spacer(minLength: 40) }
                TranslateLine(id: id, text: text, offer: false)
                if !mine { Spacer(minLength: 40) }
            }
            .padding(.leading, indent && !mine ? 32 : 4).padding(.trailing, 4)
            .frame(minHeight: 0)
            .modifier(TranslateWatch(id: id, text: text, eligible: eligible))
        }
    }
}

/// Detects the text's language while Translate is on, keeps the shared state while this is on screen, and runs this text's translation.
private struct TranslateWatch: ViewModifier {
    let id: String
    let text: String
    let eligible: Bool

    func body(content: Content) -> some View {
        let c = TranslateCenter.shared
        let runner = content
            .onAppear { c.attach() }
            .onDisappear { c.detach() }
            .task(id: "\(c.key(id, text))|\(Features.shared.onNames.sorted())") { c.detect(id, text, eligible: eligible) }
        #if canImport(Translation)
        if #available(iOS 18, macOS 15, *) { runner.modifier(TranslateRunner(key: c.key(id, text))) } else { runner }
        #else
        runner
        #endif
    }
}

#if canImport(Translation)
@available(iOS 18, macOS 15, *)
private struct TranslateRunner: ViewModifier {
    let key: String
    @State private var config: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        let c = TranslateCenter.shared
        content
            .onChange(of: c.job) { _, j in
                guard let j, j.key == key else { return }
                let next = TranslationSession.Configuration(source: Locale.Language(identifier: j.src), target: Locale.Language(identifier: j.tgt))
                if config?.source == next.source, config?.target == next.target { config?.invalidate() } else { config = next }
            }
            .translationTask(config) { session in
                guard let j = c.job, j.key == key else { return }
                var out: String?
                do {
                    if j.prepare { try await session.prepareTranslation() }
                    out = try await session.translate(j.text).targetText
                } catch { out = nil }
                c.finish(j, out)
            }
    }
}
#endif

private struct TranslateLine: View {
    let id: String
    let text: String
    let offer: Bool

    var body: some View {
        let c = TranslateCenter.shared
        let k = c.key(id, text)
        Group {
            switch c.states[k] {
            case .shown(_, let from)?:
                HStack(spacing: 0) {
                    Text("Translated from \(Translate.name(from))  ·  ").foregroundStyle(BucksColor.onSurfaceVariant)
                    Button("Show original") { c.showOriginal(id, text) }.foregroundStyle(BucksColor.primary)
                }
            case .working(let msg)?:
                Text(msg).foregroundStyle(BucksColor.onSurfaceVariant)
            case .failed(let msg)?:
                HStack(spacing: 0) {
                    Text(msg + "  ").foregroundStyle(BucksColor.error)
                    Button("Translate") { c.translate(id, text) }.foregroundStyle(BucksColor.primary)
                }
            case nil:
                if offer, c.canOffer(id, text) { Button("Translate") { c.translate(id, text) }.foregroundStyle(BucksColor.primary) }
            }
        }
        .font(.bucks(.labelMedium)).buttonStyle(.plain).padding(.top, 4).padding(.bottom, 2)
        .sheet(isPresented: Binding(get: { c.asking?.key == k }, set: { if !$0, c.asking?.key == k { c.asking = nil } })) {
            if let a = c.asking { TranslateDownloadSheet(ask: a).presentationDetents([.medium]).presentationDragIndicator(.visible) }
        }
    }
}

/// Asked before any language is downloaded: what, how big, and Wi-Fi only unless mobile data is allowed.
private struct TranslateDownloadSheet: View {
    let ask: TranslateCenter.Ask
    @State private var mobileData = false

    var body: some View {
        // English is usually on the phone already; name the other language, or both when neither is English.
        let langs = [ask.src, ask.tgt].filter { $0 != "en" }
        let names = (langs.isEmpty ? [ask.src, ask.tgt] : langs).map(Translate.name).joined(separator: " and ")
        let mb = Translate.modelMB * max(langs.count, 1)
        SheetBody {
            Text("Translate on this phone").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
            Text("Bucks needs to download \(names) first, about \(mb) MB. Translation then happens on your phone: the text never leaves it.")
                .bucks(.bodyMedium).foregroundStyle(BucksColor.onSurfaceVariant).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            Toggle(isOn: $mobileData) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use mobile data").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    Text("Off: downloads on Wi-Fi only.").bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                }
            }.padding(.top, 16)
            PrimaryButton("Download") { TranslateCenter.shared.download(ask, mobileData: mobileData) }.padding(.top, 20)
            GhostButton("Not now") { TranslateCenter.shared.asking = nil }.padding(.top, 8)
        }
    }
}
