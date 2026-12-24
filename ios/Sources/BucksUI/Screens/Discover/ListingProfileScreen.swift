import SwiftUI
import BucksCore

/// A business, skill, space or driver page on the universal profile (`UniversalProfile`, board "Universal profile system"): the shared
/// header (cover, photo, name and one line, "% recommend" with ↑ n / ↓ n on `rate_listing`, stats, Sync · Message · Share + one type
/// action), then the tabs from `ProfileTabs.of`: a business has Feed · About · Products · Services · Jobs · Recommendations (its photos at
/// the top of About, no Media tab), a skill page Feed · About · Services · Jobs · Recommendations (its photos at the end of About); a business's empty Products and Services are hidden. Recommendations is what others say (the ↑ / ↓ and comments that were the Reviews tab).
struct ListingProfileScreen: View {
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var selectedTab: String? = nil
    /// Recommend (1) / not recommend (-1) tapped: the comment sheet is open with that vote.
    @State private var rateVote: Int?

    private var d: DiscoverStore { session.discover }

    init(id: String) { self.id = id }

    var body: some View {
        Group {
            if let p = d.profiles[id] { profile(p) } else { ProfilePlaceholder(id: id) }
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        .task(id: id) { d.open(id) }
        // Commerce: asks "Start a new cart?" when an item from a second shop is added.
        .cartSwitchDialog()
    }

    private func tabs(_ p: ListingProfile) -> [(key: String, label: String)] {
        ProfileTabs.of(kind: p.listing.kind, hasProducts: !p.products.isEmpty, hasServices: !p.services.isEmpty, hasJobs: p.openJobs > 0)
    }

    private func profile(_ p: ListingProfile) -> some View {
        let l = p.listing
        let tabs = tabs(p)
        // Open on the first non-empty offering (products or services), else About (matching Android).
        let defaultTab = tabs.first { ($0.key == "products" && !p.products.isEmpty) || ($0.key == "services" && !p.services.isEmpty) }?.key
            ?? (tabs.contains { $0.key == "about" } ? "about" : tabs[0].key)
        let current = selectedTab.flatMap { k in tabs.contains { $0.key == k } ? k : nil } ?? defaultTab
        let cartCount = session.commerce.count
        let myDirect = p.reviews.first { $0.authorId == session.me?.id && !$0.verified }
        let synced = d.isSynced(l.id)
        let distance = p.at.map { formatDistance(Geo.distanceKm(session.here, $0) * 1000) }
        let square = l.kind == "BUSINESS" || l.kind == "ASSET"
        return ZStack(alignment: .bottom) {
            UniversalProfile(
                coverPhoto: l.gallery.first.flatMap { URL(string: $0.url) },
                onBack: { router.pop() },
                coverButtons: l.ownerId == session.me?.id ? [] : [ProfileCoverButton(systemImage: "flag", label: "Report this page") {
                    session.reportTarget = ReportTarget(kind: "LISTING", targetId: l.id, ownerId: l.ownerId, ownerName: l.title)
                }],
                initials: initials(l.title), photo: Backend.shared.listingPhoto(l.photoUrl), square: square,
                name: l.title,
                line: [l.category.isEmpty ? kindLabel(l.kind) : l.category, l.area.isEmpty ? nil : l.area, onlineText(l.kind, l.online), distance.map { "\($0) away" }]
                    .compactMap { $0 }.joined(separator: " · "),
                // Live AND recommended in person at least once: a page can go live during the pilot with none (QA BUG-016).
                verified: l.status == "LIVE" && p.recommendations > 0,
                trust: ProfileTrust(up: l.trustUp, down: l.trustDown, mine: myDirect?.vote, canVote: !p.mine, subject: l.title) { rateVote = $0 },
                stats: stats(p),
                actions: actions(p, synced: synced, cartCount: cartCount),
                tabs: tabs, tab: Binding(get: { current }, set: { selectedTab = $0 }),
                extra: { PageExtra(profile: p, synced: synced, onBook: { startRide(session, router, kind: $0) }) },
                content: { key in tabContent(key, p, myDirect: myDirect, cartCount: cartCount) })
            .sheet(isPresented: Binding(get: { rateVote != nil }, set: { if !$0 { rateVote = nil } })) {
                RecommendSheet(listing: l, mine: myDirect, initial: rateVote ?? 1) { rateVote = nil; selectedTab = "recommendations"; d.open(id) }
                    .bucksSheet(.medium)
            }
            if l.kind == "BUSINESS" && l.online && cartCount > 0 && current == "products" {
                DarkButton("View cart · \(plural(cartCount, "item"))") { router.push(.cart) }.padding(Gutter)
            }
        }
    }

    @ViewBuilder private func tabContent(_ key: String, _ p: ListingProfile, myDirect: ReviewRow?, cartCount: Int) -> some View {
        let l = p.listing
        switch key {
        case "products": StoreProducts(profile: p, onMessage: message, onCart: { router.push(.cart) }); Spacer().frame(height: cartCount > 0 ? 96 : 0)
        case "services": ServicesTab(profile: p) { line in d.startListingChat(id, firstLine: line) { router.push(.chat($0)) } }
        case "jobs":
            if l.kind == "SKILL" { SkillJobsTab(profile: p) { message() } } else { JobsTab(profile: p) { router.push(.listingJobs(id)) } }
        case "about":
            AboutTab(profile: p, onOpenListing: { router.push(.listing($0)) }).task(id: l.id) { session.services.loadBadges(l.id) }
            // A skill profile has no Media tab (QA BUG-060): its photos and what its posts carry close About.
            if l.kind == "SKILL" {
                SectionTitle("Photos and files").padding(.horizontal, Gutter).padding(.top, BucksSpace.m)
                if !l.gallery.isEmpty { GalleryTab(listing: l) }
                if l.gallery.isEmpty || p.posts.contains(where: { !$0.media.isEmpty }) {
                    AccountMediaTab(posts: p.posts, failed: false, emptyText: "\(l.title) hasn't added photos, videos or files yet.", part: .all)
                }
            }
        case "media":
            // Gallery (the page's own photos) first, then what its posts carry (matching Android Media tab).
            if !l.gallery.isEmpty { GalleryTab(listing: l).padding(.top, BucksSpace.m) }
            if l.gallery.isEmpty || p.posts.contains(where: { !$0.media.isEmpty }) {
                AccountMediaTab(posts: p.posts, failed: false, emptyText: "\(l.title) hasn't added photos, videos or files yet.", part: .all)
            }
        case "recommendations": ReviewsTab(profile: p, mine: myDirect) { rateVote = $0 }
        default: FeedTab(profile: p)
        }
    }

    /// Synced · posts · one type stat (products, services, or the recommendations).
    private func stats(_ p: ListingProfile) -> [ProfileStat] {
        let l = p.listing
        var out = [ProfileStat(value: p.syncs.formatted(), label: "synced"), ProfileStat(value: p.posts.count.formatted(), label: p.posts.count == 1 ? "post" : "posts", go: { selectedTab = "feed" })]
        if l.kind == "BUSINESS" && !p.products.isEmpty { out.append(ProfileStat(value: p.products.count.formatted(), label: "products", go: { selectedTab = "products" })) }
        else if l.kind == "SKILL" && !p.services.isEmpty { out.append(ProfileStat(value: p.services.count.formatted(), label: "services", go: { selectedTab = "services" })) }
        else { out.append(ProfileStat(value: l.trustUp.formatted(), label: "recommend", go: { selectedTab = "recommendations" })) }
        return out
    }

    /// Sync · Message · Share + one type action (Cart or Directions for a business, Enquire for a skill, Directions for a space).
    /// My own page: Share and Edit.
    private func actions(_ p: ListingProfile, synced: Bool, cartCount: Int) -> [ProfileAction] {
        let l = p.listing
        let share = ProfileAction(systemImage: "square.and.arrow.up", label: "Share", share: shareText(l))
        if p.mine { return [share, ProfileAction(systemImage: "square.and.pencil", label: "Edit") { router.push(.studio(l.id)) }] }
        let pending = d.pendingSyncs.contains(l.id)
        var out = [
            pending
                // Phase 1b (B4): this page approves syncs by hand and hasn't answered yet; tapping withdraws the request.
                ? ProfileAction(systemImage: "clock", label: "Requested", on: true, busy: d.syncing.contains(l.id)) { d.withdrawSyncRequest(l.id) }
                : ProfileAction(systemImage: synced ? "checkmark" : "arrow.triangle.2.circlepath", label: synced ? "Synced" : "Sync", on: synced, busy: d.syncing.contains(l.id)) {
                    d.syncListing(l.id, on: !synced)
                },
            ProfileAction(systemImage: "message", label: "Message", busy: d.chatStarting, action: message),
            share,
        ]
        switch l.kind {
        case "BUSINESS" where cartCount > 0 && l.online:
            out.append(ProfileAction(systemImage: "bag", label: "Cart · \(cartCount)", on: true) { router.push(.cart) })
        case "SKILL":
            out.append(ProfileAction(systemImage: "paperplane", label: "Enquire", busy: d.chatStarting) {
                d.startListingChat(l.id, firstLine: "Hi, I'd like to ask about your \(l.category.isEmpty ? "services" : l.category.lowercased()). Are you available?") { router.push(.chat($0)) }
            })
        default:
            if let at = p.at { out.append(ProfileAction(systemImage: "location", label: "Directions") { openMapsTo(router, name: l.title, detail: l.area, at: at) }) }
        }
        return out
    }

    private func message() { d.startListingChat(id) { router.push(.chat($0)) } }

    private func shareText(_ l: ListingRow) -> String {
        let extra = [l.category, l.area].filter { !$0.isEmpty }.joined(separator: ", ")
        return "\(l.title) on Bucks" + (extra.isEmpty ? "" : " · \(extra)") + ". Open Bucks and search \"\(l.title)\"."
    }
}

/// While the profile loads, when the listing isn't there (missing), or when the load itself failed (offline, server error).
private struct ProfilePlaceholder: View {
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    var body: some View {
        let d: DiscoverStore = session.discover
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Listing", onBack: { router.pop() })
                if !d.missing.contains(id) && !d.failed.contains(id) { ProfileSkeleton() } else { VStack(spacing: 0) {
                    if d.missing.contains(id) {
                        notice(icon: "magnifyingglass", title: "This listing isn't available", detail: "It may have been removed, or it isn't live yet.")
                    } else if d.failed.contains(id) {
                        notice(icon: "icloud.slash", title: "Couldn't load this listing", detail: "Check your connection and try again.")
                    }
                }.frame(maxWidth: .infinity).padding(Gutter).padding(.top, 48) }
            }.frame(maxHeight: .infinity, alignment: .top)
        }
    }
    @ViewBuilder private func notice(icon: String, title: String, detail: String) -> some View {
        Image(systemName: icon).font(.system(size: 36)).foregroundStyle(BucksColor.onSurfaceVariant)
        Text(title).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).padding(.top, 12)
        Muted(detail, align: .center).padding(.top, 6)
        SmallButton("Try again", tonal: true) { session.discover.open(id) }.fixedSize().padding(.top, 14)
        Button { router.pop() } label: { Text("Back").bucks(.labelLarge).foregroundStyle(BucksColor.primary).padding(12) }.buttonStyle(.plain)
    }
}

/// What a page shows under the shared header, by kind: its status, a space's price and safety line with Enquire, a driver's Book
/// button, the sync hint for a business, and the owner's note on their own page.
private struct PageExtra: View {
    let profile: ListingProfile
    let synced: Bool
    var onBook: (VehicleKind) -> Void
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router

    var body: some View {
        let p = profile, l = p.listing
        let d: DiscoverStore = session.discover
        let vk = l.kind == "DRIVER" ? driverKind(l.details, category: l.category) : nil
        VStack(alignment: .leading, spacing: BucksSpace.m) {
            OwnerLine(listing: l)
            switch l.status {
            case "PENDING": PillWarn("Not live yet")
            case "SUSPENDED": PillBad("Suspended")
            default: EmptyView()
            }
            if l.kind == "ASSET" {
                Text(assetPriceLine(l.details)).glass(.section).foregroundStyle(BucksColor.onSurface)
                if let by = spaceListedBy(l.details) { Text(by).glass(.caption).foregroundStyle(BucksColor.onSurfaceVariant) }
            }
            if !p.mine && l.kind == "BUSINESS" {
                Muted(synced ? "You're synced: \(l.title)'s posts show in your Feed and you'll get a notification when they post." : "Sync to see \(l.title)'s posts in your Feed and get notified.")
            }
            if p.mine {
                Notice("This is your page. Edit it, its products and its team from Edit, or from Menu > Bucks Pro.")
            }
            if l.kind == "ASSET" && !p.mine {
                // Board "Space listing": the safety line. "Book a visit" is not shown: there is no visit request on the server yet.
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "shield").font(.system(size: 14, weight: .medium)).foregroundStyle(BucksColor.onSurface).padding(.top, 2).accessibilityHidden(true)
                    Text("Never pay before you visit. Don't send a token amount to hold a space.").bucks(.bodySmall).foregroundStyle(BucksColor.onSurface)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12).background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.surface))
                .accessibilityElement(children: .combine)
                PrimaryButton(l.details.str("mode") == "SELL" ? "Enquire about buying" : "Enquire about renting", enabled: !d.chatStarting) {
                    d.startListingChat(l.id, firstLine: "Hi, I'm interested in \(l.title). Is it still available?") { router.push(.chat($0)) }
                }
            }
            if l.kind == "DRIVER" && !p.mine {
                if let vk, vk.carriesPassengers {
                    PrimaryButton("Book a \(vk.label.lowercased())") { onBook(vk) }
                    Muted("Bucks rings the nearest online \(vk.label.lowercased()) driver, so it may not be \(l.title.split(separator: " ").first.map(String.init) ?? l.title). Pay after the trip, cash or UPI.")
                } else {
                    Notice("Bike drivers carry parcels only, never passengers. Order from a shop nearby and a driver delivers it.")
                }
            }
        }
    }
}

/// Recommend / Not recommend inside the comment sheet (and the driver's end-of-trip choice): a 48 pt capsule with an arrow; my current
/// vote is ink with a filled arrow (shape, not colour alone). Pages themselves only show the compact ArrowVotes.
struct RateButton: View {
    let up: Bool; let mine: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: (up ? "arrowshape.up" : "arrowshape.down") + (mine ? ".fill" : "")).font(.system(size: 16, weight: .semibold)).accessibilityHidden(true)
                Text(up ? "Recommend" : "Not recommend").font(.bucks(.labelLarge)).fontWeight(.heavy).lineLimit(2).multilineTextAlignment(.center)
            }
            .foregroundStyle(mine ? BucksColor.onSecondary : BucksColor.onSurface).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 48)
            .background(Capsule().fill(mine ? BucksColor.secondary : BucksColor.surface))
            .overlay(Capsule().strokeBorder(mine ? Color.clear : BucksColor.outlineVariant, lineWidth: 1))
            .contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(mine ? .isSelected : [])
    }
}

/// Comment box that opens on a recommend / not recommend tap; the vote and comment land in the Reviews tab. Works for shops, pros, assets and drivers.
private struct RecommendSheet: View {
    let listing: ListingRow
    let mine: ReviewRow?
    let initial: Int
    var onDone: () -> Void
    @Environment(AppSession.self) private var session
    @State private var vote = 1
    @State private var text = ""
    @State private var busy = false

    /// Board: "Recommend X?" or "Why don't you recommend it?", an optional comment, the note, then Post.
    private var title: String {
        if mine != nil { return "Your recommendation for \(listing.title)" }
        return vote > 0 ? "Recommend \(listing.title)?" : "Why don't you recommend it?"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).glass(.section).foregroundStyle(BucksColor.onSurface).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    RateButton(up: true, mine: vote == 1) { vote = 1 }
                    RateButton(up: false, mine: vote == -1) { vote = -1 }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Add a comment (optional)").font(.bucks(.labelMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSurfaceVariant)
                    BucksField(Binding(get: { text }, set: { text = String($0.prefix(500)) }), placeholder: vote > 0 ? "What did you like?" : "What went wrong?", singleLine: false, minLines: 3)
                    HStack { Spacer(); Muted("\(text.count)/500").fixedSize() }
                }
                Muted("Shows on Reviews with your name. You can change or remove it any time.")
                PrimaryButton(busy ? "Posting…" : mine != nil ? "Update" : "Post", enabled: !busy) { submit() }
                if mine != nil {
                    Button("Remove mine") { remove() }.buttonStyle(.plain).font(.bucks(.labelLarge)).foregroundStyle(BucksColor.bad)
                        .frame(maxWidth: .infinity, minHeight: 44).disabled(busy)
                }
            }.padding(Gutter).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { vote = initial; text = mine?.comment ?? "" }
    }

    private func submit() {
        Task {
            busy = true; defer { busy = false }
            do { try await Backend.shared.rateListing(listing.id, vote: vote, comment: text.trimmingCharacters(in: .whitespacesAndNewlines)); session.toast("Thanks, your review is posted."); onDone() }
            catch { session.toast(friendlyError(error)) }
        }
    }
    private func remove() {
        Task {
            busy = true; defer { busy = false }
            do { try await Backend.shared.clearListingRating(listing.id); session.toast("Your review was removed."); onDone() }
            catch { session.toast(friendlyError(error)) }
        }
    }
}

/// "By <name>" with identity badge, matching Android `OwnerLine.kt`. Tapping opens the owner sheet with profile, other live pages & message.
private struct OwnerLine: View {
    let listing: ListingRow
    @Environment(AppSession.self) private var session
    @State private var owner: OwnerRow?
    @State private var open = false

    private var name: String {
        if let n = owner?.name, !n.isEmpty { return n }
        let cached = session.names[listing.ownerId] ?? ""
        return cached.isEmpty ? "Bucks member" : cached
    }

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 8) {
                Avatar(initials: initials(name), size: 28, photoUrl: owner?.photoUrl)
                Text("By \(name)").bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                if owner?.idChecked == true {
                    PillGood("ID checked")
                } else {
                    PillGrey("Phone verified")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: listing.id) { owner = try? await Backend.shared.listingOwner(listing.id) }
        .sheet(isPresented: $open) { OwnerSheet(listing: listing, owner: owner) { open = false }.bucksSheet(.medium) }
    }
}

private struct OwnerSheet: View {
    let listing: ListingRow
    let owner: OwnerRow?
    var onDismiss: () -> Void
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var pages: [ListingRow]?

    private var name: String {
        if let n = owner?.name, !n.isEmpty { return n }
        let cached = session.names[listing.ownerId] ?? ""
        return cached.isEmpty ? "Bucks member" : cached
    }

    var body: some View {
        SheetBody {
            Button {
                onDismiss()
                if listing.ownerId == session.me?.id { router.select(.account, accountTab: "profile") }
                else { router.push(.person(listing.ownerId)) }
            } label: {
                HStack(spacing: 12) {
                    Avatar(initials: initials(name), size: 52, photoUrl: owner?.photoUrl)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        let sub = [owner.flatMap { $0.shortCode.isEmpty ? nil : "Bucks ID \($0.shortCode)" }, owner?.area.isEmpty == false ? owner?.area : nil].compactMap { $0 }.joined(separator: " · ")
                        if !sub.isEmpty { Muted(sub, maxLines: 1) }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)

            HStack(spacing: 8) {
                if owner?.idChecked == true { PillGood("ID checked by Bucks") } else { PillGrey("Phone verified") }
                if let since = owner?.memberSince, since.count >= 4 { Muted("On Bucks since \(since.prefix(4))") }
            }.padding(.top, 10)

            Text("Pages run by \(name.split(separator: " ").first.map(String.init) ?? name)")
                .bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                .padding(.top, 14).padding(.bottom, 4)
            if let pages {
                if pages.isEmpty { Muted("Only this page") }
                ForEach(pages) { x in
                    Button {
                        onDismiss()
                        if x.id != listing.id { router.push(.listing(x.id)) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "storefront").font(.system(size: 16)).foregroundStyle(BucksColor.onSurfaceVariant)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(x.title).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                Muted(PageTypes.badge(kind: x.kind, typeKey: x.typeKey, ships: x.details["ships_india"]?.bool == true) + (x.id == listing.id ? " · This page" : ""))
                            }
                            Spacer(minLength: 0)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            } else {
                Muted("Loading…")
            }

            GhostButton("View profile") {
                onDismiss()
                if listing.ownerId == session.me?.id { router.select(.account, accountTab: "profile") }
                else { router.push(.person(listing.ownerId)) }
            }.padding(.top, 12)

            if let me = session.me?.id, me != listing.ownerId {
                PrimaryButton("Message \(name.split(separator: " ").first.map(String.init) ?? name)") {
                    onDismiss()
                    Task { if let c = await session.chat.openDirect(listing.ownerId) { router.push(.chat(c)) } }
                }.padding(.top, 8)
            }
        }
        .task(id: listing.ownerId) { pages = (try? await Backend.shared.livePagesOf(listing.ownerId)) ?? [] }
    }
}
