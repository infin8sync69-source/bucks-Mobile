import SwiftUI
import BucksCore

/// Reusable empty-state / gap card offering optional "Notify me" (existing `want_notify` RPC)
/// paired with a contextual Invite CTA that opens `ContextualInviteSheet`.
struct SearchGapInviteCard: View {
    let gap: SearchGap
    var showHeadline: Bool = true
    var onNotify: (() -> Void)? = nil
    var notifying: Bool = false
    var notified: Bool = false
    let onInvite: () -> Void

    var body: some View {
        BucksCard {
            VStack(alignment: showHeadline ? .center : .leading, spacing: 8) {
                if showHeadline {
                    Text(gap.headline)
                        .bucks(.titleSmall).fontWeight(.bold)
                        .foregroundStyle(BucksColor.onSurface)
                        .multilineTextAlignment(.center)
                }
                Muted(gap.subtitle, align: showHeadline ? .center : .leading, maxLines: 3)
                HStack(spacing: 8) {
                    if let onNotify, gap.canNotify {
                        SmallButton(
                            notified ? "We'll notify you" : (notifying ? "Saving…" : "Notify me"),
                            tonal: true,
                            enabled: !notifying && !notified,
                            action: onNotify
                        )
                    }
                    SmallButton(
                        gap.ctaLabel,
                        tonal: onNotify != nil && gap.canNotify && !notified,
                        action: onInvite
                    )
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: showHeadline ? .center : .leading)
        }
    }
}

/// Editable contextual invite composer sheet.
/// Pre-fills role- and area-specific copy, attaches an attribution-only referral link
/// (`?ref=<shortCode_or_uuid>&role=<ROLE>&area=<area>`), keeps full UUID off by default,
/// and lets the user tweak the message before sharing via WhatsApp, ShareLink, or Copy.
struct ContextualInviteSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let gap: SearchGap

    @State private var includeUuid = false
    @State private var lang: InviteLang = .en
    @State private var draft = ""

    private var myCode: String { session.me?.shortCode ?? "" }
    private var myUuid: String { session.me?.id ?? "" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "person.badge.plus")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(BucksColor.primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(gap.ctaLabel).bucks(.titleMedium).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                            Muted(gap.headline, maxLines: 2)
                        }
                        Spacer(minLength: 0)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(InviteLang.allCases) { option in
                                BucksChip(option.rawValue, selected: lang == option) { lang = option }
                            }
                        }
                    }
                    TextEditor(text: Binding(get: { draft }, set: { draft = String($0.prefix(600)) }))
                        .font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurface)
                        .frame(minHeight: 128)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(BucksColor.surfaceContainerLow))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                    if !myUuid.isEmpty {
                        Toggle("Include full UUID in message", isOn: $includeUuid)
                            .font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurface)
                    }
                    HStack(spacing: 8) {
                        PrimaryButton("WhatsApp") {
                            let encoded = draft.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                            openSystemURL("https://wa.me/?text=\(encoded)")
                        }
                        ShareLink(item: draft) {
                            Text("Share")
                                .font(.bucks(.labelMedium)).fontWeight(.bold)
                                .foregroundStyle(BucksColor.onSecondaryContainer)
                                .padding(.horizontal, 14).frame(minHeight: 38)
                                .background(Capsule().fill(BucksColor.secondaryContainer))
                        }.buttonStyle(.plain)
                        SmallButton("Copy", tonal: true) {
                            copyToClipboard(draft)
                            session.toast("Invite message copied.")
                        }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 13))
                            .foregroundStyle(BucksColor.onSurfaceVariant)
                        Muted("Only your first name and coarse area appear if they join.")
                    }
                }
                .padding(.horizontal, Gutter)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Invite")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear { rebuild() }
        .onChange(of: includeUuid) { _, _ in rebuild() }
        .onChange(of: lang) { _, _ in rebuild() }
        .presentationDetents([.medium, .large])
    }

    private func rebuild() {
        draft = SearchGapClassifier.buildDraft(
            gap: gap,
            shortCode: myCode,
            uuid: myUuid,
            includeUuid: includeUuid,
            fallbackUrl: Invite.link,
            lang: lang
        )
    }
}
