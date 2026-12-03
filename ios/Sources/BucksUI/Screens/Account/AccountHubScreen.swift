import SwiftUI
import BucksCore

/// The account hub (design board "You"), opened from my avatar at the top left of the You tab. The You tab itself stays my public
/// profile. Here: the Bucks Pro ID card, My listings / Orders / Payment QR, the things I run and add, then contacts, activity, safety
/// and help. Every row opens an existing screen.
struct AccountHubScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router

    /// Settings and Activity live behind the You tab's profile: go back to it and open that part.
    private func onTab(_ t: String) { router.accountTab = t; router.pop() }

    private var m: ListingsStore { session.listings }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GlassHeader("Your account", onBack: { router.pop() }) {
                    GlassIconButton("gearshape", label: "Settings") { onTab("settings") }
                }
                .padding(.horizontal, -Gutter)
                if let me = session.me { idCard(me) }
                quickTiles
                if !sortedListings.isEmpty {
                    group {
                        ForEach(Array(sortedListings.enumerated()), id: \.element.id) { i, l in
                            if i > 0 { divider }
                            listingRow(l)
                        }
                    }
                }
                group {
                    row("Add a vehicle", icon: "car") { router.push(.vehicles) }
                    divider
                    row("Add your skills", icon: "wrench.and.screwdriver") { router.push(.listingEdit(id: nil, kind: "SKILL", service: nil)) }
                    divider
                    row("Create a business profile", icon: "storefront") { router.push(.listingEdit(id: nil, kind: "BUSINESS", service: nil)) }
                    divider
                    row("List a space", icon: "building.2") { router.push(.listingEdit(id: nil, kind: "ASSET", service: "PROPERTIES")) }
                    divider
                    row("Jobs and applications", icon: "briefcase") { router.push(.myApplications) }
                    divider
                    row("Invites", icon: "envelope", count: m.pendingCount) { router.push(.invites) }
                    divider
                    row("Recommend a local", icon: "qrcode.viewfinder") { router.push(.recommendScan) }
                }
                group {
                    row("Contacts", icon: "person.2") { router.push(.contacts) }
                    divider
                    row("Synced people and requests", icon: "arrow.triangle.2.circlepath") { router.push(.sync) }
                    divider
                    row("Activity", icon: "clock") { onTab("activity") }
                    divider
                    row("Trip safety & trusted contacts", icon: "checkmark.shield") { router.push(.settingsSafety) }
                    divider
                    row("Help and support", icon: "questionmark.circle") { router.push(.help) }
                }
            }
            .padding(.horizontal, Gutter).padding(.bottom, BucksSpace.xl)
        }
        .background(BucksColor.surfaceVariant.ignoresSafeArea())
        .task { if session.me != nil { m.refresh() } }
    }

    private var sortedListings: [ListingRow] {
        m.listings.sorted { a, b in
            if (a.status == "LIVE") != (b.status == "LIVE") { return a.status == "LIVE" }
            return a.title.lowercased() < b.title.lowercased()
        }
    }

    /// The Bucks Pro ID on a dark card (the one dark surface of the tab), with Show QR. White on #1E1A26 in both appearances.
    private func idCard(_ me: ProfileRow) -> some View {
        let info = BucksIdCardInfo.of(me.idIssuedAt)
        let line: String = {
            guard let info else { return "Bucks Pro" }
            if info.expired { return "Expired on \(info.validTill)" }
            if info.renewable { return "Renew soon · valid till \(info.validTill)" }
            return "Valid till \(info.validTill)"
        }()
        return Button { router.push(.bucksId) } label: {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Text(initials(me.name).isEmpty ? "?" : initials(me.name)).font(.bucks(.titleLarge)).fontWeight(.heavy).foregroundStyle(BucksColor.ink)
                        .frame(width: 52, height: 52).background(Circle().fill(.white))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(me.name).font(.bucks(.titleLarge)).fontWeight(.heavy).lineLimit(2)
                        Text(line).font(.bucks(.bodySmall)).opacity(0.9)
                    }
                    Spacer(minLength: 0)
                }
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BUCKS PRO ID").font(.bucks(.labelSmall)).tracking(0.9).opacity(0.85)
                        Text(BucksIdCode.pretty(me.shortCode)).font(.system(size: 16, weight: .bold, design: .monospaced))
                    }
                    Spacer(minLength: 8)
                    Text("Show QR").font(.bucks(.labelMedium)).fontWeight(.heavy).foregroundStyle(BucksColor.ink)
                        .padding(.horizontal, 14).frame(minHeight: 36).background(Capsule().fill(.white))
                }
            }
            .foregroundStyle(.white)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.28), lineWidth: 1))
            .padding(12)
            .background(RoundedRectangle(cornerRadius: BucksRadius.sheet, style: .continuous).fill(Color(hex: 0x1E1A26)))
            .contentShape(RoundedRectangle(cornerRadius: BucksRadius.sheet, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bucks Pro ID \(me.shortCode), \(line). Show QR")
        .accessibilityAddTraits(.isButton)
    }

    private var quickTiles: some View {
        HStack(spacing: 10) {
            tile("My listings", "square.grid.2x2") { router.push(.myListings) }
            tile("Orders", "bag") { router.push(.myOrders) }
            tile("Payment QR", "qrcode") { router.push(.paymentQr) }
        }
    }

    private func tile(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium)).accessibilityHidden(true)
                Text(title).font(.bucks(.labelMedium)).fontWeight(.bold).lineLimit(2).multilineTextAlignment(.leading)
            }
            .foregroundStyle(BucksColor.onSurface)
            .padding(.horizontal, 12).padding(.vertical, 14).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous).fill(BucksColor.surface))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func group<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(BucksColor.surface))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var divider: some View { BucksDivider().padding(.leading, 16) }

    private func row(_ title: String, icon: String, count: Int = 0, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(BucksColor.onSurface).frame(width: 24).accessibilityHidden(true)
                Text(title).font(.bucks(.titleMedium)).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                if count > 0 {
                    Text("\(count)").font(.bucks(.labelMedium)).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface)
                        .padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(BucksColor.glassWash))
                } else {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "\(title), \(count) new" : title)
    }

    /// A listing I run: one tap to its dashboard, and its online switch here when it's live (as the side menu had).
    private func listingRow(_ l: ListingRow) -> some View {
        let status: String = l.status == "LIVE" ? Studio.onlineLabel(l.kind, l.online) : (l.status == "SUSPENDED" ? "Suspended" : "\(Studio.kindLabel(l.kind)) · not live yet")
        return HStack(spacing: 12) {
            Button { router.push(.studio(l.id)) } label: {
                HStack(spacing: 12) {
                    PhotoOrIcon(url: l.photoUrl ?? l.gallery.first?.url, systemImage: Studio.icon(l), size: 40)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(l.title).font(.bucks(.titleMedium)).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                        Text(status).font(.bucks(.bodySmall)).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if l.status == "LIVE" && m.canManage(l.id) {
                ListingSwitch(Binding(get: { l.online }, set: { m.setOnline(l.id, $0) })).accessibilityLabel("\(l.title) online")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 56)
    }
}
