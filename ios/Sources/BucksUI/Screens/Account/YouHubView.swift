import SwiftUI
import BucksCore

/// Stitch "You" hub: Bucks Pro ID card with scannable QR and public-profile switch, 3-tile quick grid (My listings, Orders,
/// Payment QR), "Earn with 0% commission" Pro onboarding card, and grouped shortcuts for vehicles, skills, business, jobs,
/// invites, local recommendations, and account activity.
struct YouHubView: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    var onBack: (() -> Void)? = nil
    var onPublicProfile: () -> Void
    var onActivity: () -> Void
    var onSettings: () -> Void

    @State private var licences: [LicenceRow] = []
    @State private var logoutAsk = false
    @State private var showQrSheet = false
    @State private var qrSheetScanTab = false

    private var name: String {
        session.me.flatMap { $0.name.isEmpty ? nil : $0.name } ?? session.user?.name ?? "You"
    }
    private var area: String {
        session.me.flatMap { $0.area.isEmpty ? nil : $0.area } ?? session.user?.area ?? ""
    }
    /// I run a page or a vehicle, or hold a licence: the "become a Pro" card gives way to my licence.
    private var onboarded: Bool { !session.listings.listings.isEmpty || !session.listings.vehicles.isEmpty || !licences.isEmpty }
    /// The licence that needs me soonest: paused, then lapsed, then the one that ends first.
    private var upfrontLicence: LicenceRow? {
        licences.min { a, b in
            let ra = a.state == "EXPIRED" ? 0 : a.state == "GRACE" ? 1 : 2, rb = b.state == "EXPIRED" ? 0 : b.state == "GRACE" ? 1 : 2
            return ra != rb ? ra < rb : (a.validTill ?? "9") < (b.validTill ?? "9")
        }
    }

    private func licenceCard(_ lic: LicenceRow) -> some View {
        Button { router.push(.bucksId) } label: {
            HStack(spacing: 12) {
                Image(systemName: "rosette").font(.system(size: 20)).foregroundStyle(BucksColor.primary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Pro licence").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        licencePill(lic)
                    }
                    Muted([lic.subject.isEmpty ? lic.planLabel : lic.subject, licenceLine(lic)].joined(separator: " · ") + (licences.count > 1 ? " · and \(licences.count - 1) more" : ""))
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint("Opens your Bucks ID with all your licences")
    }

    private var primaryLicence: LicenceRow? {
        licences.first { !$0.lapsed } ?? licences.first
    }

    var body: some View {
        ScrollView {
            ContentColumn {
                VStack(alignment: .leading, spacing: BucksSpace.m) {
                    header
                    if let me = session.me { licenceCardUpfront(me) }
                    quickTiles
                    if !onboarded { earnCard }
                    menuList
                    accountFooter
                }
                .padding(.horizontal, Gutter)
                .padding(.top, BucksSpace.s)
                .padding(.bottom, 28)
            }
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        .task(id: session.me?.id) {
            guard session.me != nil else { return }
            if session.listings.listings.isEmpty && session.listings.vehicles.isEmpty { session.listings.refresh() }
            await session.refreshProStatus()
            licences = (try? await Backend.shared.myLicences()) ?? licences
        }
        .sheet(isPresented: $showQrSheet) {
            if let me = session.me {
                YouHubQrSheet(me: me, startOnScan: qrSheetScanTab)
            }
        }
        .bucksConfirm(isPresented: $logoutAsk, title: "Log out?", message: "You can sign back in any time with your mobile number.", confirmTitle: "Log out") {
            Task { await session.logout() }
        }
    }

    private var header: some View {
        HStack(spacing: BucksSpace.s) {
            if let onBack { GlassIconButton("arrow.left", label: "Back", action: onBack) }
            Text("You Hub").glass(.title).foregroundStyle(BucksColor.onSurface)
            Spacer(minLength: 0)
            GlassIconButton("qrcode.viewfinder", label: "Scan or show QR") {
                qrSheetScanTab = true
                showQrSheet = true
            }
        }
    }

    private func licenceCardUpfront(_ me: ProfileRow) -> some View {
        let lic = upfrontLicence ?? primaryLicence
        let extraCount = max(0, licences.count - 1)
        let pro = session.proAccess
        let limit = max(pro.freeOrdersLimit, 1)
        let remaining = max(0, pro.ordersRemaining)
        let remainingFraction = min(max(Double(remaining) / Double(limit), 0), 1)
        let statusText: String = {
            if pro.paidActive { return "Active · \(session.proStatus?.planLabel ?? "Bucks Pro")" }
            if pro.subscriptionRequired { return "0 left · Renewal notice" }
            if let lic { return "\(lic.planLabel) · \(lic.state.capitalized)" }
            return "\(remaining) left · Active"
        }()
        let validityValue: String = {
            if pro.paidActive, let till = session.proStatus?.validTill { return "Till \(LicenceRow.day(till))" }
            return "\(remaining) / \(limit) orders"
        }()
        let sub: String = {
            if let lic {
                let base = lic.subject.isEmpty ? lic.planLabel : lic.subject
                return "\(base) · \(lic.prettyCode)" + (extraCount > 0 ? " +\(extraCount)" : "")
            }
            if pro.paidActive { return "Bucks Pro Licence" }
            return area.isEmpty ? "Starter Licence" : "Starter Licence · \(area)"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "rosette").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color(hex: 0xFDE047))
                Text("BUCKS LICENCE").font(.bucks(.labelSmall)).fontWeight(.heavy).tracking(0.8).foregroundStyle(Color.white.opacity(0.88))
                Spacer(minLength: 8)
                Text(statusText)
                    .font(.bucks(.labelSmall)).fontWeight(.bold)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.18)))
            }

            HStack(alignment: .center, spacing: 12) {
                Avatar(initials: initials(name).isEmpty ? "?" : initials(name), size: 48, photoUrl: me.photoUrl)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.bucks(.titleMedium)).fontWeight(.bold).foregroundStyle(.white).lineLimit(1)
                    Text(sub).font(.bucks(.bodySmall)).foregroundStyle(Color.white.opacity(0.82)).lineLimit(2)
                }
                Spacer(minLength: 8)
                Button {
                    qrSheetScanTab = false
                    showQrSheet = true
                } label: {
                    VStack(spacing: 2) {
                        QRBox(text: BucksQr.forBucksId(me.shortCode), side: 64, label: "Sync QR code", padding: 5, bordered: false)
                        Text("Sync QR").font(.bucks(.labelSmall)).fontWeight(.semibold).foregroundStyle(Color.white.opacity(0.9))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show Sync QR code")
            }

            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("LICENCE ID").font(.bucks(.labelSmall)).tracking(0.8).foregroundStyle(Color.white.opacity(0.68))
                    Text(BucksIdCode.pretty(me.shortCode)).font(.bucks(.titleSmall)).monospaced().foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("VALIDITY").font(.bucks(.labelSmall)).tracking(0.8).foregroundStyle(Color.white.opacity(0.68))
                    Text(validityValue).font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(.white)
                }
                Spacer(minLength: 0)
            }

            if !pro.paidActive {
                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.22)).frame(height: 6)
                            Capsule()
                                .fill(remaining > 0 ? Color(hex: 0x86EFAC) : Color(hex: 0xFCA5A5))
                                .frame(width: max(0, geo.size.width * remainingFraction), height: 6)
                        }
                    }
                    .frame(height: 6)
                    Text(
                        pro.subscriptionRequired
                            ? "100 successful orders used · Tap to check licence status"
                            : "Auto-deducts 1 on each successful order (\(pro.ordersUsed) completed)"
                    )
                    .font(.bucks(.labelSmall)).foregroundStyle(Color.white.opacity(0.78))
                }
            }

            HStack(spacing: 8) {
                Button {
                    qrSheetScanTab = false
                    showQrSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "qrcode.viewfinder").font(.system(size: 14, weight: .semibold))
                        Text("Scan / QR").font(.bucks(.labelLarge)).fontWeight(.semibold)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(minHeight: 36)
                    .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
                Spacer(minLength: 8)
                Button(action: onPublicProfile) {
                    Text("Public profile")
                        .font(.bucks(.labelLarge)).fontWeight(.bold)
                        .foregroundStyle(BucksColor.purpleDeep)
                        .padding(.horizontal, 16).frame(minHeight: 36)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [BucksColor.purple, Color(hex: 0x5B12C8), BucksColor.purpleDeep], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture { router.push(.bucksId) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bucks Licence card for \(name)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens your Bucks ID and full licence status")
    }

    private var quickTiles: some View {
        let openCount = activityItems(session).count
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                quickTile("storefront", "My Business") { router.push(.myListings) }
                quickTile("bicycle", "Vehicle Hub") { router.push(.vehicles) }
            }
            HStack(spacing: 10) {
                quickTile("bag", openCount > 0 ? "Activity (\(openCount))" : "Activity", action: onActivity)
                quickTile("qrcode", "Payment QR", subtitle: "Receive UPI") { router.push(.paymentQr) }
            }
        }
    }

    private func quickTile(_ icon: String, _ title: String, subtitle: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: subtitle == nil ? 10 : 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                Text(title).font(.bucks(.labelLarge)).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.bucks(.labelSmall)).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var earnCard: some View {
        let pro = session.proAccess
        return BucksCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(pro.subscriptionRequired ? "\(pro.freeOrdersLimit) orders milestone" : "Earn with 0% commission")
                        .font(.bucks(.titleMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    Spacer(minLength: 8)
                    Text(pro.subscriptionRequired ? "Notice" : "Suggested")
                        .font(.bucks(.labelSmall)).fontWeight(.bold)
                        .foregroundStyle(pro.subscriptionRequired ? BucksColor.warn : BucksColor.good)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(pro.subscriptionRequired ? BucksColor.warnTint : BucksColor.goodTint))
                }
                Text(
                    pro.subscriptionRequired
                        ? "You have completed \(pro.ordersUsed) orders on Bucks. Your Bucks Pro milestone notification applies from here."
                        : "Create a business page for your products or services in under a minute."
                )
                    .font(.bucks(.bodySmall)).foregroundStyle(BucksColor.onSurfaceVariant)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button { router.push(.proOnboard) } label: {
                            Text("Create business")
                                .font(.bucks(.labelMedium)).fontWeight(.bold)
                                .foregroundStyle(BucksColor.onPrimary)
                                .padding(.horizontal, 14).frame(minHeight: 38)
                                .background(Capsule().fill(BucksColor.primary))
                        }.buttonStyle(.plain)
                        earnChip("Products") { router.push(.listingEdit(id: nil, kind: "BUSINESS", service: "SHOPPING", type: "RETAIL_SHOP")) }
                        earnChip("Services") { router.push(.listingEdit(id: nil, kind: "BUSINESS", service: "LOCAL_SERVICES", type: "LOCAL_SERVICE")) }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func earnChip(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.bucks(.labelMedium)).fontWeight(.semibold)
                .foregroundStyle(BucksColor.onSurface)
                .padding(.horizontal, 14).frame(minHeight: 38)
                .background(Capsule().fill(BucksColor.glassWash))
        }
        .buttonStyle(.plain)
    }

    private var menuList: some View {
        VStack(spacing: 0) {
            hubRow("My Pro profile (CV)", badge: "Work & skills") { router.push(.proProfile) }
            BucksDivider()
            if onboarded {
                hubRow("Create a business", badge: "Products & Services") { router.push(.proOnboard) }
                BucksDivider()
            }
            hubRow("Attach vehicle", badge: "Delivery · Rides") { router.push(.vehicleEdit(nil)) }
            BucksDivider()
            hubRow("Pro licence & status", badge: primaryLicence?.planLabel, badgeGood: true) { router.push(.bucksId) }
            BucksDivider()
            hubRow("Jobs and applications") { router.push(.myApplications) }
            // Posts saved from the share drawer (social wave 1), once Save is switched on.
            if Features.shared.isOn(.postSaves) { BucksDivider(); hubRow("Saved", icon: "bookmark") { router.push(.saved) } }
            BucksDivider()
            hubRow("Invites", count: session.listings.pendingCount) { router.push(.invites) }
            BucksDivider()
            hubRow("Refer & invite", icon: "person.badge.plus") { router.push(.referrals) }
            BucksDivider()
            hubRow("Recommend a local") { router.push(.recommendScan) }
        }
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(BucksColor.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
    }

    private var accountFooter: some View {
        VStack(spacing: 0) {
            hubRow("Account settings", action: onSettings)
            BucksDivider()
            hubRow("Help and support") { router.push(.help) }
            BucksDivider()
            Button { logoutAsk = true } label: {
                HStack(spacing: 10) {
                    Text("Log out").font(.bucks(.bodyLarge)).fontWeight(.medium).foregroundStyle(BucksColor.bad)
                    Spacer(minLength: 8)
                    Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(BucksColor.bad)
                }
                .padding(.horizontal, 16).frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(BucksColor.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
    }

    private func hubRow(_ title: String, badge: String? = nil, badgeGood: Bool = false, count: Int = 0, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(BucksColor.primary) }
                Text(title).font(.bucks(.bodyLarge)).fontWeight(.medium).foregroundStyle(BucksColor.onSurface)
                Spacer(minLength: 8)
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.bucks(.labelSmall)).fontWeight(.bold)
                        .foregroundStyle(badgeGood ? BucksColor.good : BucksColor.onSurfaceVariant)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(badgeGood ? BucksColor.goodTint : BucksColor.glassWash))
                } else if count > 0 {
                    Text("\(count)")
                        .font(.bucks(.labelSmall)).fontWeight(.bold)
                        .foregroundStyle(BucksColor.onSurface)
                        .frame(minWidth: 24, minHeight: 24)
                        .padding(.horizontal, 6)
                        .background(Capsule().fill(BucksColor.glassWash))
                }
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(.horizontal, 16).frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct YouHubQrSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    let me: ProfileRow
    @State private var scanTab: Bool
    @State private var typedCode = ""
    @State private var scanning = false

    init(me: ProfileRow, startOnScan: Bool) {
        self.me = me
        _scanTab = State(initialValue: startOnScan)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Mode", selection: $scanTab) {
                        Text("My QR").tag(false)
                        Text("Scan QR").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if !scanTab {
                        QRBox(text: BucksQr.forBucksId(me.shortCode), side: 210, label: "Bucks ID QR code", padding: 10, bordered: false)
                        Group {
                            if let bar = bucksBarcodeImage(BucksQr.forBucksId(me.shortCode)) {
                                bar.resizable().frame(height: 54).accessibilityLabel("Bucks ID barcode")
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                        Text(BucksIdCode.pretty(me.shortCode))
                            .font(.bucks(.headlineSmall)).monospaced().fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                        Muted("Show this QR or barcode so someone nearby can scan and sync with you.", align: .center)
                        HStack(spacing: 8) {
                            SmallButton("Copy ID", tonal: true) {
                                copyToClipboard(me.shortCode)
                                session.toast("Bucks ID copied.")
                            }.frame(maxWidth: .infinity)
                            ShareLink(item: session.shareTextForBucksId(me.shortCode)) {
                                Text("Share").font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSecondaryContainer)
                                    .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 38)
                                    .background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.secondaryContainer))
                            }.buttonStyle(.plain).frame(maxWidth: .infinity)
                        }
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(BucksColor.primaryContainer)
                            Image(systemName: "qrcode.viewfinder").font(.system(size: 40, weight: .semibold)).foregroundStyle(BucksColor.onPrimaryContainer)
                        }
                        .frame(width: 84, height: 84)
                        Muted("Scan a friend's Bucks ID QR or barcode to sync instantly.", align: .center)
                        PrimaryButton("Open scanner") {
                            #if os(iOS)
                            scanning = true
                            #else
                            session.toast("The scanner isn't available on this device. Type the code instead.")
                            #endif
                        }
                        BucksField(
                            Binding(
                                get: { typedCode },
                                set: { typedCode = String($0.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(8)) }
                            ),
                            placeholder: "Bucks ID"
                        )
                        .bucksAutocapCharacters()
                        HStack(spacing: 8) {
                            SmallButton("Sync", enabled: BucksQr.looksLikeBucksId(typedCode)) {
                                session.social.syncWithCode(typedCode)
                                dismiss()
                            }.frame(maxWidth: .infinity)
                            SmallButton("Open Sync page", tonal: true) {
                                dismiss()
                                router.push(.sync)
                            }.frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(Gutter)
            }
            .navigationTitle("Scan or get scanned").bucksInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            #if os(iOS)
            .sheet(isPresented: $scanning) {
                QRScannerSheet(onResult: handleScan, onUnavailable: { session.toast("The scanner isn't available on this phone yet. Type the code instead.") })
            }
            #endif
        }
        .presentationDetents([.large])
    }

    private func handleScan(_ raw: String) {
        switch BucksQr.parse(raw) {
        case .bucksId(let code):
            session.social.syncWithCode(code)
            dismiss()
        case .referral:
            dismiss()
            router.push(.referrals)
        case .recommendation:
            dismiss()
            router.push(.recommendScan)
        default:
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if BucksQr.looksLikeBucksId(cleaned) {
                session.social.syncWithCode(cleaned)
                dismiss()
            } else {
                session.toast("That isn't a Bucks ID code.")
            }
        }
    }
}
