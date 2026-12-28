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
                    if let me = session.me { idCard(me) }
                    // My Pro licence up front (QA BUG-057) once I run a page or a vehicle; until then the way in to becoming a Pro.
                    if let lic = upfrontLicence { licenceCard(lic) }
                    quickTiles
                    if !onboarded { earnCard }
                    menuList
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
        .bucksConfirm(isPresented: $logoutAsk, title: "Log out?", message: "You can sign back in any time with your mobile number.", confirmTitle: "Log out") {
            Task { await session.logout() }
        }
    }

    private var header: some View {
        HStack(spacing: BucksSpace.s) {
            if let onBack { GlassIconButton("arrow.left", label: "Back", action: onBack) }
            Text("Bucks Pro").glass(.title).foregroundStyle(BucksColor.onSurface)
            Spacer(minLength: 0)
            GlassIconButton("qrcode", label: "Bucks ID QR") { router.push(.bucksId) }
        }
    }

    private func idCard(_ me: ProfileRow) -> some View {
        let info = BucksIdCardInfo.of(me.idIssuedAt)
        let expired = info?.expired == true
        let pro = session.proAccess
        let statusText: String = {
            if pro.paidActive { return "Bucks Pro · Active" }
            if pro.subscriptionRequired { return "100 orders · Notice" }
            if let lic = primaryLicence { return "\(lic.planLabel) · \(lic.state.capitalized)" }
            if expired { return "Expired" }
            if info?.renewable == true { return "Renew soon" }
            return "Active"
        }()
        let validText: String = {
            if pro.paidActive, let till = session.proStatus?.validTill { return LicenceRow.day(till) }
            return primaryLicence.map { LicenceRow.day($0.validTill) } ?? info?.validTill ?? "–"
        }()
        let sub: String = {
            if pro.paidActive { return "Bucks Pro · \(area.isEmpty ? "Active" : area)" }
            return primaryLicence.map { "\($0.planLabel) · \(area.isEmpty ? "Bucks Pro" : area)" }
                ?? (area.isEmpty ? "Bucks ID" : area)
        }()

        return VStack(alignment: .leading, spacing: BucksSpace.m) {
                HStack(alignment: .top, spacing: 12) {
                    Avatar(initials: initials(name).isEmpty ? "?" : initials(name), size: 46, photoUrl: me.photoUrl)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.bucks(.titleMedium)).fontWeight(.bold).foregroundStyle(.white).lineLimit(1)
                        Text(sub).font(.bucks(.bodySmall)).foregroundStyle(Color.white.opacity(0.74)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    QRBox(text: BucksQr.forBucksId(me.shortCode), side: 56, label: "Bucks ID QR", padding: 4, bordered: false)
                }

                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BUCKS PRO ID").font(.bucks(.labelSmall)).tracking(0.8).foregroundStyle(Color.white.opacity(0.62))
                        Text(BucksIdCode.pretty(me.shortCode)).font(.bucks(.titleSmall)).monospaced().foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("VALID UNTIL").font(.bucks(.labelSmall)).tracking(0.8).foregroundStyle(Color.white.opacity(0.62))
                        Text(validText).font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(.white)
                    }
                    Spacer(minLength: 0)
                }

                HStack {
                    Text(statusText)
                        .font(.bucks(.labelMedium)).fontWeight(.semibold)
                        .foregroundStyle(Color.white.opacity(0.92))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                    Spacer(minLength: 8)
                    Button(action: onPublicProfile) {
                        Text("Public profile")
                            .font(.bucks(.labelLarge)).fontWeight(.bold)
                            .foregroundStyle(BucksColor.ink)
                            .padding(.horizontal, 16).frame(minHeight: 36)
                            .background(Capsule().fill(Color.white))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(BucksColor.ink))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .onTapGesture { router.push(.bucksId) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Bucks Pro ID card for \(name)")
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens your Bucks ID and QR")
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
            if let myId = session.me?.id {
                BucksDivider()
                hubRow("My moments", icon: "sparkles") { router.push(.moments(myId)) }
            }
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
            BucksDivider()
            hubRow("Invites", count: session.listings.pendingCount) { router.push(.invites) }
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
