import SwiftUI
import BucksCore

/// Interactive Bucks AI sheet powered by `AssistantRouter` (on-device rules + authenticated `ai-assist` / `gemini-flash-latest`).
/// Proposes rides or marketplace searches and lets the person confirm money-moving steps safely via `session.pendingAction`.
struct AskAiSheet: View {
    var initialQuery: String = ""
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var assistant: AssistantRouter?
    @State private var input = ""
    @State private var seeded = false
    @FocusState private var focused: Bool

    private let starters = ["Auto to MG Road", "Order sugar", "Compare biriyani", "Where is my order?", "Show my rides"]

    var body: some View {
        VStack(spacing: 0) {
            header
            if assistant?.thinking == true {
                ProgressView().progressViewStyle(.linear).tint(BucksColor.primary)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if (assistant?.messages ?? []).isEmpty { emptyState }
                        ForEach(assistant?.messages ?? []) { m in
                            bubble(m).id(m.id)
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
            if !seeded, !q.isEmpty, let assistant {
                seeded = true
                Task { await assistant.submit(q) }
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
                Text(assistant.cloudEnabled ? "Gemini" : "Offline rules")
                    .font(.bucks(.labelSmall)).fontWeight(.bold)
                    .foregroundStyle(assistant.cloudEnabled ? BucksColor.good : BucksColor.onSurfaceVariant)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(assistant.cloudEnabled ? BucksColor.goodTint : BucksColor.glassWash))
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

    private func send(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let assistant else { return }
        input = ""
        Task { await assistant.submit(q) }
    }
}
