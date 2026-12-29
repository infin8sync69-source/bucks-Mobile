import SwiftUI
import BucksCore

/// Interactive Bucks AI sheet powered by `AssistantRouter`: rules on the phone, then Cloud AI (Gemini or Claude through the
/// `assistant` function) with consent and a daily quota. Spoken questions get spoken answers in the voice language.
/// Proposes rides or marketplace searches and lets the person confirm money-moving steps safely via `session.pendingAction`.
struct AskAiSheet: View {
    var initialQuery: String = ""
    /// The initial query was spoken: answer it aloud.
    var spokenQuery = false
    /// Opened from Home's mic: start listening straight away.
    var startListening = false
    @State private var recognizer = VoiceRecognizer()
    @State private var online = OnlineWatch()
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var assistant: AssistantRouter?
    @State private var input = ""
    @State private var seeded = false
    @State private var confirmingPending = false
    @FocusState private var focused: Bool
    @State private var speaker = Speaker.shared
    private var typing: Bool { assistant?.thinking == true && assistant?.streaming == nil }

    private let starters = ["Auto to MG Road", "Veg biryani under ₹200 nearby?", "ನನಗೆ ಪ್ಲಂಬರ್ ಬೇಕು", "Where is my order?", "Show my rides"]

    var body: some View {
        VStack(spacing: 0) {
            header
            // Offline: commands still work on the phone. Out of Claude questions (and no Gemini stand-in): say so up front.
            if !online.connected { note("You're offline. Commands still work on your phone; questions need a connection.") }
            else if let q = assistant?.cloud, q.usable, q.remaining <= 0, !q.gemini { note("Today's Claude questions are used up. Commands still work on your phone.") }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if (assistant?.messages ?? []).isEmpty { emptyState }
                        ForEach(assistant?.messages ?? []) { m in
                            VStack(alignment: .leading, spacing: 4) {
                                if !m.mine && !m.tier.isEmpty { tierBadge(m.tier) }
                                bubble(m)
                                if !m.mine && !m.text.isEmpty { replyActions(m.text) }
                            }.id(m.id)
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                        }
                        if let t = assistant?.streaming {
                            VStack(alignment: .leading, spacing: 4) { tierBadge("claude"); bubble(AgentMessage(mine: false, text: t)) }.id("streaming")
                        }
                        if typing { TypingBubble().id("typing") }
                        if let pending = session.pendingAction {
                            pendingCard(pending).id("pending-card")
                        }
                    }
                    .padding(Gutter)
                }
                .scrollDismissesKeyboard(.interactively)
                .animation(.snappy(duration: 0.25), value: assistant?.messages.count ?? 0)
                .onChange(of: assistant?.messages.count ?? 0) { _, _ in
                    if let last = assistant?.messages.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
                // Follow a reply while it streams in, and the typing dots (QA BUG-047).
                .onChange(of: assistant?.streaming?.count ?? 0) { _, _ in proxy.scrollTo("streaming", anchor: .bottom) }
                .onChange(of: typing) { _, on in if on { withAnimation { proxy.scrollTo("typing", anchor: .bottom) } } }
            }
            if speaker.speaking { speakingBar }
            if recognizer.listening { VoicePanel(recognizer: recognizer) }
            if !(assistant?.messages ?? []).isEmpty && assistant?.thinking != true && !recognizer.listening { quickAsks }
            // The composer stays in the tree while listening (its mic owns the capture), folded away under the voice panel.
            composer
                .frame(height: recognizer.listening ? 0 : nil).clipped().opacity(recognizer.listening ? 0 : 1)
                .allowsHitTesting(!recognizer.listening)
        }
        .bucksBackground()
        .task { await assistant?.refreshCloud() }
        .onChange(of: assistant?.speak) { _, text in
            if let text, let assistant { Speaker.shared.say(text, lang: VoiceSettings.shared.lang); assistant.spoken() }
        }
        .onAppear {
            if assistant == nil {
                assistant = AssistantRouter(session: session, router: router) { q in
                    dismiss()
                    session.discover.useService(nil)
                    session.discover.query = q
                    router.push(.search)
                }
            }
            let q = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if startListening, !seeded {
                seeded = true
                recognizer.toggle(lang: VoiceSettings.shared.lang, onResult: { heard in send(heard, spoken: true) }, onError: { session.toast($0) })
            } else if !seeded, !q.isEmpty, let assistant {
                seeded = true
                Task { await assistant.submit(q, spoken: spokenQuery) }
            } else if q.isEmpty {
                focused = true
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").font(.system(size: 16, weight: .bold)).foregroundStyle(BucksColor.primary)
            Text("Ask Bucks").glass(.section).foregroundStyle(BucksColor.onSurface)
            if let assistant {
                // "N of 5 left today" for Cloud AI; tap for the consent and quota screen.
                let q = assistant.cloud
                let label = q.map { !$0.enabled ? "On this phone" : !$0.consented ? "Cloud AI: off" : "Cloud AI: \($0.remaining) of \($0.limit) left today" } ?? "On this phone"
                let on = (q?.usable ?? false) && (q?.remaining ?? 0) > 0
                Button { if q?.enabled == true { dismiss(); router.push(.cloudAi) } } label: {
                    Text(label)
                        .font(.bucks(.labelSmall)).fontWeight(.bold)
                        .foregroundStyle(on ? BucksColor.good : BucksColor.onSurfaceVariant)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(on ? BucksColor.goodTint : BucksColor.glassWash))
                }.buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            if !(assistant?.messages ?? []).isEmpty {
                Button { assistant?.clear() } label: {
                    Text("Clear").font(.bucks(.labelMedium)).fontWeight(.semibold).foregroundStyle(BucksColor.onSurfaceVariant)
                        .padding(.horizontal, 10).frame(minHeight: 36)
                }
                .buttonStyle(.plain)
            }
            GlassIconButton("xmark", label: "Close") { dismiss() }
        }
        .padding(.horizontal, Gutter).padding(.vertical, 12)
        .background(BucksColor.background)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: BucksSpace.m) {
            Text("Book a ride, compare local shops, check your orders, or ask a question.")
                .glass(.body).foregroundStyle(BucksColor.onSurfaceVariant)
            GlassSectionLabel("Try asking")
            FlowLayout(spacing: 8) {
                ForEach(starters, id: \.self) { s in
                    BucksChip(s, selected: false, systemImage: "sparkles") { send(s) }
                }
            }
        }
        .padding(.top, 6)
    }

    private func bubble(_ m: AgentMessage) -> some View {
        HStack {
            if m.mine { Spacer(minLength: 48) }
            VStack(alignment: .leading, spacing: 8) {
                Text(m.text)
                    .font(.bucks(.bodyMedium))
                    .foregroundStyle(m.mine ? BucksColor.onPrimary : BucksColor.onSurface)
                if !m.actions.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(m.actions, id: \.self) { a in
                            BucksChip(a, selected: true) { send(a) }
                        }
                    }
                }
                ForEach(m.links) { l in
                    BucksCard(tint: true, onTap: { dismiss(); router.push(l.route) }, padding: 12) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l.title).font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                                if !l.detail.isEmpty { Muted(l.detail) }
                            }
                            Spacer(minLength: 0)
                            Text(l.cta).font(.bucks(.labelMedium)).fontWeight(.semibold).foregroundStyle(BucksColor.primary)
                        }
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(m.mine ? BucksColor.primary : BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(m.mine ? .clear : BucksColor.outlineVariant, lineWidth: 1))
            if !m.mine { Spacer(minLength: 32) }
        }
    }

    private func pendingCard(_ p: PendingAction) -> some View {
        BucksCard(tint: true) {
            VStack(alignment: .leading, spacing: 6) {
                Text(p.title).font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                Muted(p.summary)
                if p.needsBiometric {
                    Muted("Needs your fingerprint, face or device PIN.")
                }
                HStack(spacing: 8) {
                    SmallButton(p.needsBiometric ? "Confirm with biometrics" : "Confirm", enabled: !confirmingPending) {
                        confirmPending(p)
                    }.fixedSize()
                    SmallButton("Cancel", tonal: true, enabled: !confirmingPending) { session.cancelPendingAction() }.fixedSize()
                }
                .padding(.top, 4)
            }
        }
    }

    private func confirmPending(_ p: PendingAction) {
        guard p.needsBiometric else {
            session.confirmPendingAction(p)
            dismiss()
            return
        }
        guard DeviceAuth.canAuthenticate() else {
            session.toast("Set a screen lock (PIN, pattern or fingerprint) in Settings to confirm this.")
            return
        }
        confirmingPending = true
        Task {
            let failure = await DeviceAuth.authenticate(reason: "Confirm ₹\(p.amount) · \(p.title)")
            confirmingPending = false
            if let failure {
                session.toast("Not confirmed: \(failure)")
            } else {
                session.confirmPendingAction(p)
                dismiss()
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("", text: $input, prompt: Text("Ask for a ride, shop, or help…").foregroundStyle(BucksColor.onSurfaceVariant))
                .bucksFont(.bodyMedium).foregroundStyle(BucksColor.onSurface).focused($focused)
                .submitLabel(.send).onSubmit { send(input) }
                .padding(.horizontal, 14).frame(minHeight: 46)
                .background(Capsule().fill(BucksColor.surface))
                .overlay(Capsule().strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
            VoiceInputButton(recognizer: recognizer) { heard in send(heard, spoken: true) }
            Button { send(input) } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(BucksColor.onPrimary)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? BucksColor.outline : BucksColor.primary))
            }
            .buttonStyle(.plain)
            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, Gutter).padding(.vertical, 10)
        .background(BucksColor.background)
    }

    /// Every reply can be copied or read aloud (QA BUG-047).
    private func replyActions(_ text: String) -> some View {
        HStack(spacing: 0) {
            Button { copyToClipboard(text); session.toast("Copied.") } label: {
                Image(systemName: "doc.on.doc").font(.system(size: 14)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 40, height: 36).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Copy reply")
            Button { Speaker.shared.say(text, lang: VoiceSettings.shared.lang) } label: {
                Image(systemName: "speaker.wave.2").font(.system(size: 14)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 40, height: 36).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Read aloud")
        }
    }

    /// Reading a reply aloud: say so, with Stop (QA BUG-046).
    private var speakingBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.wave.2.fill").font(.system(size: 14)).foregroundStyle(BucksColor.onSurface)
            Text("Reading the reply aloud").font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurface)
            Spacer(minLength: 0)
            Button("Stop") { speaker.stop() }.font(.bucks(.labelLarge)).foregroundStyle(BucksColor.primary).frame(minHeight: 40)
        }
        .padding(.leading, 14).padding(.trailing, 8)
        .background(Capsule().fill(BucksColor.surface))
        .padding(.horizontal, Gutter).padding(.vertical, 4)
    }

    /// Quick asks above the composer once a conversation has started (QA BUG-047).
    private var quickAsks: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(starters, id: \.self) { s in BucksChip(s, selected: false) { send(s) } } }
                .padding(.horizontal, Gutter)
        }.padding(.vertical, 2)
    }

    /// Who answered a reply: this phone, Gemini or Claude.
    private func tierBadge(_ tier: String) -> some View {
        let (label, icon) = tier == "claude" ? ("Claude", "cloud") : tier == "gemini" ? ("Gemini", "cloud") : ("On this phone", "iphone")
        return Label(label, systemImage: icon).font(.bucks(.labelSmall)).foregroundStyle(BucksColor.onSurfaceVariant).padding(.leading, 4)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.bucks(.bodySmall)).foregroundStyle(BucksColor.onSurfaceVariant)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BucksColor.surfaceVariant))
            .padding(.horizontal, Gutter).padding(.bottom, 6)
    }

    private func send(_ raw: String, spoken: Bool = false) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let assistant else { return }
        input = ""
        Task { await assistant.submit(q, spoken: spoken) }
    }
}

/// Three dots that rise in turn while the assistant works on a reply (QA BUG-047). Still with Reduce Motion on.
private struct TypingBubble: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    let phase = (t * 2.7 - Double(i) * 0.9).truncatingRemainder(dividingBy: 3)
                    let lift = reduceMotion ? 0 : (phase >= 0 && phase < 1 ? sin(phase * .pi) : 0)
                    Circle().fill(BucksColor.onSurfaceVariant.opacity(0.45 + 0.55 * lift)).frame(width: 8, height: 8).offset(y: -5 * lift)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
        }
        .accessibilityElement().accessibilityLabel("Working on a reply")
    }
}

/// While listening: a pulsing orb, the words heard so far in large type, the language, Done and Cancel (QA BUG-046).
private struct VoicePanel: View {
    let recognizer: VoiceRecognizer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false
    private var language: String {
        let tag = VoiceSettings.shared.lang
        return (Locale(identifier: tag).localizedString(forIdentifier: tag) ?? tag).capitalized
    }
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(BucksColor.onSurface.opacity(0.08)).frame(width: 120, height: 120).scaleEffect(on ? 1 : 0.75)
                Circle().fill(BucksColor.onSurface.opacity(0.14)).frame(width: 88, height: 88).scaleEffect(on ? 0.95 : 0.85)
                Circle().fill(BucksColor.onSurface).frame(width: 64, height: 64)
                Image(systemName: "mic.fill").font(.system(size: 26, weight: .semibold)).foregroundStyle(BucksColor.surface)
            }
            .frame(width: 120, height: 120)
            .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true } } }
            .accessibilityHidden(true)
            Text(recognizer.partial.isEmpty ? "Listening…" : recognizer.partial)
                .font(.bucks(.headlineSmall)).multilineTextAlignment(.center)
                .foregroundStyle(recognizer.partial.isEmpty ? BucksColor.onSurfaceVariant : BucksColor.onSurface)
                .padding(.top, 14).frame(maxWidth: .infinity)
            Muted("Speak in \(language). Say where to go or what you need.").multilineTextAlignment(.center).padding(.top, 6)
            HStack(spacing: 10) {
                GhostButton("Cancel") { recognizer.cancel() }
                PrimaryButton("Done") { recognizer.stop() }
            }.padding(.top, 16)
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(BucksColor.surface))
        .padding(.horizontal, Gutter).padding(.vertical, 10)
    }
}
