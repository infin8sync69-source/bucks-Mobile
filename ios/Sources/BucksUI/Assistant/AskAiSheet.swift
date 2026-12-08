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
    @FocusState private var focused: Bool

    private let starters = ["Auto to MG Road", "Veg biryani under ₹200 nearby?", "ನನಗೆ ಪ್ಲಂಬರ್ ಬೇಕು", "Where is my order?", "Show my rides"]

    var body: some View {
        VStack(spacing: 0) {
            header
            // Offline: commands still work on the phone. Out of Claude questions (and no Gemini stand-in): say so up front.
            if !online.connected { note("You're offline. Commands still work on your phone; questions need a connection.") }
            else if let q = assistant?.cloud, q.usable, q.remaining <= 0, !q.gemini { note("Today's Claude questions are used up. Commands still work on your phone.") }
            if assistant?.thinking == true && assistant?.streaming == nil {
                ProgressView().progressViewStyle(.linear).tint(BucksColor.primary)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if (assistant?.messages ?? []).isEmpty { emptyState }
                        ForEach(assistant?.messages ?? []) { m in
                            VStack(alignment: .leading, spacing: 4) {
                                if !m.mine && !m.tier.isEmpty { tierBadge(m.tier) }
                                bubble(m)
                            }.id(m.id)
                        }
                        if let t = assistant?.streaming {
                            VStack(alignment: .leading, spacing: 4) { tierBadge("claude"); bubble(AgentMessage(mine: false, text: t)) }.id("streaming")
                        }
                        if let pending = session.pendingAction {
                            pendingCard(pending).id("pending-card")
                        }
                    }
                    .padding(Gutter)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: assistant?.messages.count ?? 0) { _, _ in
                    if let last = assistant?.messages.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            composer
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
            Text("Ask Bucks AI").glass(.section).foregroundStyle(BucksColor.onSurface)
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
                HStack(spacing: 8) {
                    SmallButton("Confirm") {
                        session.confirmPendingAction(p)
                        dismiss()
                    }.fixedSize()
                    SmallButton("Cancel", tonal: true) { session.cancelPendingAction() }.fixedSize()
                }
                .padding(.top, 4)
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
