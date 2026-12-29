import SwiftUI
import BucksCore

private enum ReferralPersona: String, CaseIterable, Identifiable {
    case friend = "Friend"
    case shop = "Shop / Service"
    case driver = "Auto / Cab"
    case delivery = "Delivery"
    var id: String { rawValue }
}

private func buildDraftMessage(persona: ReferralPersona, area: String, shortCode: String, uuid: String, includeUuid: Bool) -> String {
    let place = area.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } ?? "your area"
    let compactCode = shortCode.replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    let refToken = (includeUuid || compactCode.isEmpty) ? uuid : compactCode
    let link = BucksQr.referralUrl(refToken)
    let idLine = includeUuid ? "Referral ID: \(shortCode)\nUUID: \(uuid)" : "Referral ID: \(shortCode)"
    let lead: String = {
        switch persona {
        case .friend: return "Hey! I'm using Bucks for local shops, food & rides in \(place) — run by locals with 0% commission."
        case .shop: return "People in \(place) are searching on Bucks. List your shop or service free with 0% commission and keep 100% of orders."
        case .driver: return "Drive on Bucks in \(place) with 0% commission and direct UPI from riders."
        case .delivery: return "Earn 100% of delivery fees on Bucks near \(place) — go online anytime."
        }
    }()
    return "\(lead)\n\n\(idLine)\nJoin here: \(link)"
}

/// Secure Referral Hub (attribution only — no rewards active):
/// purple identity card with QR (`bucks:ref:<uuid>`), copyable Bucks ID, expandable full UUID,
/// 4-persona editable Draft Invite Composer (WhatsApp / Share / Copy), post-signup claim card, and safe recent list.
struct ReferralHubScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var hub: ReferralHub?
    @State private var showUuid = false
    @State private var showClaimSheet = false
    @State private var showScanner = false
    @State private var pendingRef = ""
    @State private var pendingSource = "MANUAL"
    @State private var persona: ReferralPersona = .friend
    @State private var includeUuid = false
    @State private var draft = ""
    @State private var refreshTick = 0

    private var myUuid: String {
        if let u = hub?.myUuid, !u.isEmpty { return u }
        return session.me?.id ?? ""
    }
    private var myCode: String {
        if let c = hub?.myShortCode, !c.isEmpty { return c }
        return session.me?.shortCode ?? ""
    }
    private var myArea: String { session.me?.area ?? "" }

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Refer & invite", onBack: { router.pop() }) {
                    #if os(iOS)
                    Button { showScanner = true } label: {
                        Image(systemName: "qrcode.viewfinder").font(.system(size: 19, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Scan referral QR")
                    #else
                    EmptyView()
                    #endif
                }
                if session.me == nil {
                    Muted("Sign in to view your referral ID and invite drafts.").padding(Gutter)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            identityCard
                            draftComposer
                            claimSection
                            recentList
                        }
                        .padding(.horizontal, Gutter)
                        .padding(.bottom, 28)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .task(id: "\(session.me?.id ?? "")|\(refreshTick)") {
            guard session.me != nil else { return }
            hub = await Backend.shared.myReferralHub()
            rebuildDraft()
            if let incoming = PendingReferral.shared.take() {
                pendingRef = incoming.ref
                pendingSource = "LINK"
                if hub?.alreadyClaimed != true && hub?.canClaim != false {
                    showClaimSheet = true
                } else {
                    switch incoming.role {
                    case "DRIVER", "RIDER": session.toast("Head to Vehicles to add your ride & go online.")
                    case "BUSINESS", "SERVICE": session.toast("Head to My listings to launch your shop free.")
                    default: session.toast("Welcome via referral link.")
                    }
                }
            }
        }
        .onChange(of: persona) { _, _ in rebuildDraft() }
        .onChange(of: includeUuid) { _, _ in rebuildDraft() }
        .sheet(isPresented: $showClaimSheet) {
            AddReferralSheet(initialRef: pendingRef, initialSource: pendingSource) {
                showClaimSheet = false
                refreshTick += 1
            }
        }
        #if os(iOS)
        .sheet(isPresented: $showScanner) {
            QRScannerSheet(onResult: handleScan, onUnavailable: { session.toast("The scanner isn't available on this phone yet. Type the ID instead.") })
        }
        #endif
    }

    private func rebuildDraft() {
        guard !myUuid.isEmpty else { return }
        draft = buildDraftMessage(persona: persona, area: myArea, shortCode: BucksIdCode.pretty(myCode), uuid: myUuid, includeUuid: includeUuid)
    }

    private func handleScan(_ raw: String) {
        switch BucksQr.parse(raw) {
        case .referral(let r): pendingRef = r; pendingSource = "QR"; showClaimSheet = true
        case .bucksId(let c): pendingRef = c; pendingSource = "QR"; showClaimSheet = true
        default:
            if BucksQr.looksLikeReferral(raw) { pendingRef = raw.trimmingCharacters(in: .whitespacesAndNewlines); pendingSource = "QR"; showClaimSheet = true }
            else { session.toast("That isn't a valid referral QR or ID.") }
        }
    }

    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("REFERRAL ID").font(.bucks(.labelSmall)).fontWeight(.heavy).tracking(0.8).foregroundStyle(Color.white.opacity(0.78))
                    HStack(spacing: 8) {
                        Text(BucksIdCode.pretty(myCode)).font(.bucks(.headlineSmall)).monospaced().fontWeight(.bold).foregroundStyle(.white)
                        Button { copyToClipboard(myCode); session.toast("Referral ID copied.") } label: {
                            Image(systemName: "doc.on.doc").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                        }.buttonStyle(.plain).accessibilityLabel("Copy referral ID")
                    }
                    Button {
                        if showUuid { copyToClipboard(myUuid); session.toast("UUID copied.") }
                        else { showUuid = true }
                    } label: {
                        Text(showUuid ? myUuid : "\(myUuid.prefix(8))…\(myUuid.suffix(4)) · Show UUID")
                            .font(.bucks(.labelSmall)).monospaced().foregroundStyle(Color.white.opacity(0.8))
                            .lineLimit(showUuid ? 2 : 1).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 8)
                QRBox(text: BucksQr.forReferral(myUuid), side: 86, label: "Referral QR code", padding: 5, bordered: false)
            }
            HStack(spacing: 10) {
                statBox("\(hub?.totalJoined ?? 0)", "Joined")
                statBox("\(hub?.totalQualified ?? 0)", "Completed 1st order")
            }
            Text("Secure attribution only · No rewards active right now.")
                .font(.bucks(.labelSmall)).foregroundStyle(Color.white.opacity(0.76))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [BucksColor.purple, Color(hex: 0x5B12C8), BucksColor.purpleDeep], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
    }

    private func statBox(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.bucks(.titleMedium)).fontWeight(.heavy).foregroundStyle(.white)
            Text(label).font(.bucks(.labelSmall)).foregroundStyle(Color.white.opacity(0.8)).lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.14)))
    }

    private var draftComposer: some View {
        BucksCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Draft invite message").bucks(.titleMedium).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ReferralPersona.allCases) { p in
                            BucksChip(p.rawValue, selected: persona == p) { persona = p }
                        }
                    }
                }
                TextEditor(text: Binding(get: { draft }, set: { draft = String($0.prefix(600)) }))
                    .font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurface)
                    .frame(minHeight: 112)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BucksColor.surfaceContainerLow))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                Toggle("Include full UUID in message", isOn: $includeUuid)
                    .font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurface)
                HStack(spacing: 8) {
                    PrimaryButton("WhatsApp") {
                        let encoded = draft.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                        openSystemURL("https://wa.me/?text=\(encoded)")
                    }
                    ShareLink(item: draft) {
                        Text("Share").font(.bucks(.labelMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSecondaryContainer)
                            .padding(.horizontal, 14).frame(minHeight: 38)
                            .background(Capsule().fill(BucksColor.secondaryContainer))
                    }.buttonStyle(.plain)
                    SmallButton("Copy", tonal: true) {
                        copyToClipboard(draft)
                        session.toast("Draft message copied.")
                    }
                }
            }
        }
    }

    @ViewBuilder private var claimSection: some View {
        if hub?.alreadyClaimed == true {
            BucksCard(padding: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield.fill").font(.system(size: 20)).foregroundStyle(BucksColor.good)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Referral recorded").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        let refLabel = [hub?.claimedByName, hub?.claimedByArea].compactMap { s in s?.isEmpty == false ? s : nil }.joined(separator: " · ")
                        Muted(refLabel.isEmpty ? "Linked to your account" : "Referred by \(refLabel)")
                    }
                    Spacer(minLength: 0)
                }
            }
        } else if hub?.canClaim != false {
            Button {
                pendingRef = ""; pendingSource = "MANUAL"; showClaimSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.badge.plus").font(.system(size: 20)).foregroundStyle(BucksColor.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Have a referral ID?").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        Muted("Enter a UUID, Bucks ID, or scan a friend's QR (within 7 days).")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BucksColor.surface))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var recentList: some View {
        let items = hub?.recent ?? []
        if !items.isEmpty {
            SectionTitle("Your referrals")
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, entry in
                    HStack(spacing: 12) {
                        Avatar(initials: initials(entry.displayName), size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.displayName).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                            let sub = [entry.area, feedAgo(entry.claimedAt)].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !sub.isEmpty { Muted(sub, maxLines: 1) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if entry.status == "QUALIFIED" { PillGood("1st order") } else { PillGrey("Joined") }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    if idx < items.count - 1 { BucksDivider() }
                }
            }
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
        }
    }
}

/// Privacy-safe modal sheet to enter or scan a referral UUID / Bucks ID / campaign code.
struct AddReferralSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let initialRef: String
    let initialSource: String
    var onClaimed: () -> Void

    @State private var input: String
    @State private var source: String
    @State private var preview: ReferralPreview?
    @State private var busy = false
    @State private var err: String?
    @State private var alsoSync: Bool
    @State private var scanning = false

    init(initialRef: String = "", initialSource: String = "MANUAL", onClaimed: @escaping () -> Void) {
        self.initialRef = initialRef
        self.initialSource = initialSource
        self.onClaimed = onClaimed
        _input = State(initialValue: initialRef)
        _source = State(initialValue: initialSource)
        _alsoSync = State(initialValue: initialSource == "QR")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Muted("Paste a UUID, type an 8-character Bucks ID, or scan a friend's referral QR.")
                    HStack(spacing: 8) {
                        BucksField(Binding(get: { input }, set: { input = String($0.prefix(160)); preview = nil; err = nil }), placeholder: "Referral UUID or ID")
                        #if os(iOS)
                        Button { scanning = true } label: {
                            Image(systemName: "qrcode.viewfinder").font(.system(size: 20, weight: .semibold)).foregroundStyle(BucksColor.onSecondaryContainer)
                                .frame(width: 52, height: 52).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(BucksColor.secondaryContainer))
                        }.buttonStyle(.plain).accessibilityLabel("Scan referral QR")
                        #endif
                    }
                    if preview == nil {
                        SmallButton(busy ? "Checking…" : "Verify ID", tonal: true, enabled: !busy && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                            Task { await lookup(input) }
                        }
                    }
                    if let err {
                        Text(err).font(.bucks(.bodySmall)).foregroundStyle(BucksColor.bad)
                    }
                    if let p = preview {
                        HStack(spacing: 12) {
                            Avatar(initials: initials(p.displayName ?? "?"), size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.displayName ?? "Bucks member").bucks(.titleSmall).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                                Muted([p.area.isEmpty ? nil : p.area, "Verified Bucks referrer"].compactMap { $0 }.joined(separator: " · "))
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(BucksColor.primary)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(BucksColor.primaryContainer.opacity(0.45)))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BucksColor.primary, lineWidth: 1))

                        Toggle("Also send a Sync request", isOn: $alsoSync)
                            .font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurface)

                        PrimaryButton(busy ? "Saving…" : "Apply referral ID", enabled: !busy) {
                            Task { await submit() }
                        }
                        Muted("One referral per account · Attribution only (no rewards active).", align: .center)
                    }
                }
                .padding(Gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add referral ID").bucksInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task {
                if !initialRef.isEmpty && BucksQr.looksLikeReferral(initialRef) { await lookup(initialRef) }
            }
            #if os(iOS)
            .sheet(isPresented: $scanning) {
                QRScannerSheet(onResult: { raw in
                    source = "QR"; alsoSync = true
                    let extracted: String
                    switch BucksQr.parse(raw) {
                    case .referral(let r): extracted = r
                    case .bucksId(let c): extracted = c
                    default: extracted = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    input = extracted
                    Task { await lookup(extracted) }
                }, onUnavailable: { session.toast("The scanner isn't available on this phone yet. Type the ID instead.") })
            }
            #endif
        }
        .presentationDetents([.large])
    }

    private func lookup(_ raw: String) async {
        guard BucksQr.looksLikeReferral(raw) else {
            preview = nil; err = "Enter a valid UUID, 8-char Bucks ID, or invite code."; return
        }
        busy = true; err = nil; defer { busy = false }
        do {
            let res = try await Backend.shared.previewReferral(raw)
            preview = res.valid ? res : nil
            err = res.valid ? nil : (res.reason ?? "Referral ID not found.")
        } catch {
            preview = nil
            err = friendlyError(error)
        }
    }

    private func submit() async {
        busy = true; err = nil; defer { busy = false }
        do {
            let res = try await Backend.shared.claimReferral(input, source: source)
            if alsoSync, let rid = res.referrerId, !rid.isEmpty {
                session.social.syncWith(rid, name: res.displayName ?? "")
            }
            session.toast(res.alreadyClaimed ? "Referral already recorded." : "Referral ID saved securely.")
            onClaimed()
        } catch {
            err = friendlyError(error)
        }
    }
}
