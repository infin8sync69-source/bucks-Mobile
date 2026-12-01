import SwiftUI
import BucksCore

/// The universal public profile of a listing: the same header for a shop, a pro and a driver, then tabs by kind (glass boards
/// "Business page with recommend" and "Skill page with recommend": page-level Recommend / Not recommend with a comment sheet and the
/// "% recommend" badge, all on the existing `rate_listing`; per-product and per-service votes are Phase 2 and not shown).
/// BUSINESS: About, Products, Posts, Jobs, Reviews (opens on Products when it has any). SKILL: Services, Portfolio, Posts, About, Reviews.
/// DRIVER: About, Photos, Reviews, plus Book. Anyone but the owner can recommend or not recommend it with a comment.
struct ListingProfileScreen: View {
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var tab: String?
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

    private func tabs(_ l: ListingRow) -> [(key: String, label: String)] {
        let photos = !l.gallery.isEmpty
        switch l.kind {
        // A business reads like a page: what it posts, who it is (photos live in About), what it sells, who it hires, what people say.
        case "BUSINESS": return [("about", "About"), ("products", "Products"), ("feed", "Posts"), ("jobs", "Jobs"), ("reviews", "Reviews")]
        case "SKILL": return [("services", "Services")] + (photos ? [("photos", "Portfolio")] : []) + [("feed", "Posts"), ("about", "About"), ("reviews", "Reviews")]
        case "ASSET": return [("about", "Details")] + (photos ? [("photos", "Photos")] : []) + [("reviews", "Reviews")]
        default: return [("about", "About")] + (photos ? [("photos", "Photos")] : []) + [("reviews", "Reviews")]
        }
    }

    private func profile(_ p: ListingProfile) -> some View {
        let l = p.listing
        let tabs = tabs(l)
        // A shop with products opens on them; the Feed is often still empty.
        let initial = l.kind == "BUSINESS" && !p.products.isEmpty ? "products" : tabs[0].key
        let current = tabs.contains { $0.key == tab } ? (tab ?? initial) : initial
        let cartCount = session.commerce.count
        let myDirect = p.reviews.first { $0.authorId == session.me?.id && !$0.verified }
        return GeometryReader { geo in ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 0) {
                    ProfileCover(listing: l, top: geo.safeAreaInsets.top, onBack: { router.pop() }, shareText: shareText(l))
                    ProfileHeader(profile: p, cartHere: cartCount > 0, myVote: myDirect?.vote, shareText: shareText(l), onMessage: message, onBook: { startRide(session, router, kind: $0) },
                                  onCart: { router.push(.cart) }, onTab: { tab = $0 }, onRate: { rateVote = $0 })
                    TabStrip(tabs: tabs, current: current) { tab = $0 }
                    switch current {
                    case "products": StoreProducts(profile: p, onMessage: message, onCart: { router.push(.cart) }); Spacer().frame(height: cartCount > 0 ? 96 : 24)
                    case "jobs": JobsTab(profile: p) { router.push(.listingJobs(id)) }
                    case "services": ServicesTab(profile: p) { line in session.discover.startListingChat(id, firstLine: line) { router.push(.chat($0)) } }
                    case "feed": FeedTab(profile: p)
                    case "photos": GalleryTab(listing: l)
                    case "about":
                        AboutTab(profile: p, onOpenListing: { router.push(.listing($0)) }).task(id: l.id) { session.services.loadBadges(l.id) }
                        if l.kind == "BUSINESS" && !l.gallery.isEmpty {
                            SectionTitle("Photos").padding(.horizontal, Gutter).padding(.top, 8)
                            GalleryTab(listing: l)
                        }
                    case "reviews": ReviewsTab(profile: p, mine: myDirect) { rateVote = $0 }
                    default: EmptyView()
                    }
                    Spacer().frame(height: l.kind == "SKILL" && !p.mine ? 110 : 24)
                }
            }
            .background(BucksColor.surfaceVariant)
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea(edges: .top)
            .sheet(isPresented: Binding(get: { rateVote != nil }, set: { if !$0 { rateVote = nil } })) {
                RecommendSheet(listing: l, mine: myDirect, initial: rateVote ?? 1) { rateVote = nil; tab = "reviews"; d.open(id) }
                    .bucksSheet(.medium)
            }
            if l.kind == "BUSINESS" && l.online && cartCount > 0 && current == "products" {
                DarkButton("View cart · \(plural(cartCount, "item"))") { router.push(.cart) }.padding(Gutter)
            }
            if l.kind == "SKILL" && !p.mine {
                // Skill board: Message and Enquire pinned on glass, Enquire (the commit button) twice as wide. Both open the existing chat.
                HStack(spacing: 10) {
                    Button(action: message) {
                        Text("Message").font(.bucks(.labelLarge)).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface).lineLimit(2).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 56).background(Capsule().fill(BucksColor.surfaceVariant)).contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(d.chatStarting)
                    PrimaryButton("Enquire", enabled: !d.chatStarting) {
                        d.startListingChat(id, firstLine: "Hi, I'd like to ask about your \(l.category.isEmpty ? "services" : l.category.lowercased()). Are you available?") { router.push(.chat($0)) }
                    }
                    .frame(maxWidth: .infinity).layoutPriority(1)
                }
                .padding(12).bucksGlass(.thick, in: RoundedRectangle(cornerRadius: BucksCorner.sheet, style: .continuous))
                .padding(.horizontal, BucksSpace.s).padding(.bottom, BucksSpace.s)
            }
        } }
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
                        notice(icon: "magnifyingglass", title: "This listing isn't available", detail: "It may have been removed, or it isn't live yet. A listing goes live once 7 people nearby recommend it in person.")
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

/// Cover band (neutral, or the first photo), back and share on top, the photo or initials overlapping the bottom edge.
private struct ProfileCover: View {
    @Environment(AppSession.self) private var session
    let listing: ListingRow
    /// The status bar's height: the band runs under it.
    let top: CGFloat
    var onBack: () -> Void
    let shareText: String

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack(alignment: .top) {
                // Neutral band (no brand colour); a photo, when there is one, fills it.
                LinearGradient(colors: [BucksColor.surfaceContainerHigh, BucksColor.surfaceVariant], startPoint: .topLeading, endPoint: .bottomTrailing)
                // The first gallery photo fills the band, darkened at the top so back and share stay readable.
                if let g = listing.gallery.first, let url = URL(string: g.url) {
                    RemotePhoto(url: url) { Color.clear }.frame(maxWidth: .infinity).frame(height: 140 + top).clipped()
                    LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom).frame(height: 140 + top)
                }
            }
            .frame(height: 140 + top).frame(maxHeight: .infinity, alignment: .top).clipped()
            HStack {
                coverButton("chevron.left", "Back", onBack)
                Spacer()
                if listing.ownerId != session.me?.id {
                    coverButton("flag", "Report this page") { session.reportTarget = ReportTarget(kind: "LISTING", targetId: listing.id, ownerId: listing.ownerId, ownerName: listing.title) }
                }
                ShareLink(item: shareText) { coverIcon("square.and.arrow.up") }.buttonStyle(.plain).accessibilityLabel("Share")
            }.padding(8).padding(.top, top).frame(maxHeight: .infinity, alignment: .top)
            // Boards: a business is a rounded square, a person (skill, driver) a circle; ink with white initials when there's no photo.
            let shape = RoundedRectangle(cornerRadius: listing.kind == "BUSINESS" || listing.kind == "ASSET" ? 22 : 48, style: .continuous)
            ZStack {
                shape.fill(BucksColor.ink)
                if let url = Backend.shared.listingPhoto(listing.photoUrl) {
                    RemotePhoto(url: url) { initialsFace }.clipShape(shape)
                } else { initialsFace }
            }
            .frame(width: 80, height: 80)
            .padding(4).background(shape.fill(BucksColor.surfaceVariant)).padding(.leading, Gutter)
            .accessibilityHidden(true)
        }
        .frame(height: 170 + top)
        .accessibilityElement(children: .contain)
    }
    private var initialsFace: some View {
        Text(initials(listing.title).isEmpty ? "?" : initials(listing.title)).font(.bucks(.headlineSmall)).fontWeight(.heavy).foregroundStyle(.white)
    }
    /// Round Regular-glass buttons over the photo, as on the Space listing board.
    private func coverIcon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 18, weight: .medium)).foregroundStyle(BucksColor.glassInk)
            .frame(width: 44, height: 44).bucksGlass(.regular, in: Circle()).padding(2).contentShape(Rectangle())
    }
    private func coverButton(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { coverIcon(name) }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// Name, badges, status line, trust, counts and the action row (Message, Sync, Share, Directions, cart) or the Book / Enquire button.
private struct ProfileHeader: View {
    let profile: ListingProfile
    let cartHere: Bool
    /// My own direct recommendation of this listing (1 / -1), if I gave one.
    let myVote: Int?
    let shareText: String
    var onMessage: () -> Void
    var onBook: (VehicleKind) -> Void
    var onCart: () -> Void
    var onTab: (String) -> Void
    var onRate: (Int) -> Void
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router

    var body: some View {
        let p = profile, l = p.listing
        let d: DiscoverStore = session.discover
        let vk = l.kind == "DRIVER" ? driverKind(l.details, category: l.category) : nil
        let distance = p.at.map { formatDistance(Geo.distanceKm(session.here, $0) * 1000) }
        let synced = d.isSynced(l.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(l.title).glass(.section).foregroundStyle(BucksColor.onSurface).lineLimit(2).accessibilityAddTraits(.isHeader)
                // Green is kept for verified: a live page was vouched for in person by locals.
                if l.status == "LIVE" { Image(systemName: "checkmark.seal.fill").font(.system(size: 20)).foregroundStyle(BucksColor.good).accessibilityLabel("Verified by locals") }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                KindBadge(kind: l.kind)
                if !l.category.isEmpty { Muted(l.category, maxLines: 1) }
                switch l.status { case "PENDING": PillWarn("Not live yet"); case "SUSPENDED": PillBad("Suspended"); default: EmptyView() }
            }.padding(.top, 6)
            HStack(spacing: 6) {
                OnlineDot(online: l.online)
                Muted([onlineText(l.kind, l.online), distance.map { "\($0) away" }, l.area.isEmpty ? nil : l.area].compactMap { $0 }.joined(separator: " · "), maxLines: 1)
            }.padding(.top, 6)
            if l.kind == "ASSET" {
                Text(assetPriceLine(l.details)).glass(.section).foregroundStyle(BucksColor.onSurface).padding(.top, 8)
            }
            // Boards: the "% recommend" badge, then the plain counts, then Recommend / Not recommend (opens the comment sheet).
            HStack(spacing: 10) {
                TrustBadge(up: l.trustUp, down: l.trustDown, compact: true)
                if l.trustUp + l.trustDown > 0 {
                    Text("\(l.trustUp) recommend · \(l.trustDown) don't").glass(.caption).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2)
                }
                Spacer(minLength: 0)
            }.padding(.top, 10)
            if !p.mine {
                HStack(spacing: 8) {
                    RateButton(up: true, mine: myVote == 1) { onRate(1) }
                    RateButton(up: false, mine: myVote == -1) { onRate(-1) }
                }.padding(.top, 12)
            }
            StatsRow(stats: stats(p)).padding(.top, 12)
            if !p.mine && l.kind == "BUSINESS" {
                Muted(synced ? "You're synced: \(l.title)'s posts show in your Feed and you'll get a notification when they post." : "Sync to see \(l.title)'s posts in your Feed and get notified.").padding(.top, 6)
            }
            if p.mine {
                Notice("This is your listing. Edit it, its products and its team from Menu > Bucks Pro.").padding(.top, 12)
            } else {
                // Board: equal tiles, icon over label (labels wrap to two lines). Sync stays: it is how a page's posts reach the Feed.
                HStack(spacing: 8) {
                    // A skill page has Message pinned at the bottom instead.
                    if l.kind != "SKILL" { ActionTile(systemImage: "message", label: "Message", busy: d.chatStarting, action: onMessage) }
                    ActionTile(systemImage: synced ? "checkmark" : "arrow.triangle.2.circlepath", label: synced ? "Synced" : "Sync", on: synced, busy: d.syncing.contains(l.id)) { d.syncListing(l.id, on: !synced) }
                    if let at = p.at { ActionTile(systemImage: "location", label: "Directions") { openMapsTo(router, name: l.title, detail: l.area, at: at) } }
                    ShareLink(item: shareText) { ActionTileFace(systemImage: "square.and.arrow.up", label: "Share") }.buttonStyle(.plain)
                    if l.kind == "BUSINESS" && cartHere && l.online {
                        ActionTile(systemImage: "bag", label: "Cart · \(session.commerce.count)", on: true, action: onCart)
                    }
                }.padding(.top, 12)
            }
            if l.kind == "ASSET" && !p.mine {
                // Board "Space listing": the safety line. "Book a visit" is not shown: there is no visit request on the server yet.
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "shield").font(.system(size: 14, weight: .medium)).foregroundStyle(BucksColor.onSurface).padding(.top, 2).accessibilityHidden(true)
                    Text("Never pay before you visit. Don't send a token amount to hold a space.").bucks(.bodySmall).foregroundStyle(BucksColor.onSurface)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12).background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.surfaceVariant)).padding(.top, 12)
                .accessibilityElement(children: .combine)
                PrimaryButton(l.details.str("mode") == "SELL" ? "Enquire about buying" : "Enquire about renting", enabled: !d.chatStarting) {
                    d.startListingChat(l.id, firstLine: "Hi, I'm interested in \(l.title). Is it still available?") { router.push(.chat($0)) }
                }.padding(.top, 12)
            }
            if l.kind == "DRIVER" && !p.mine {
                if let vk, vk.carriesPassengers {
                    PrimaryButton("Book a \(vk.label.lowercased())") { onBook(vk) }.padding(.top, 12)
                    Muted("Bucks rings the nearest online \(vk.label.lowercased()) driver, so it may not be \(l.title.split(separator: " ").first.map(String.init) ?? l.title). Pay after the trip, cash or UPI.").padding(.top, 6)
                } else {
                    Notice("Bike drivers carry parcels only, never passengers. Order from a shop nearby and a driver delivers it.").padding(.top, 12)
                }
            }
        }
        .padding(.horizontal, Gutter).padding(.vertical, 8)
    }

    private func stats(_ p: ListingProfile) -> [StatsRow.Stat] {
        let l = p.listing
        var out = [StatsRow.Stat(n: p.syncs, label: "Synced", go: nil)]
        if l.kind == "BUSINESS" && !p.products.isEmpty { out.append(StatsRow.Stat(n: p.products.count, label: "Products", go: { onTab("products") })) }
        out.append(StatsRow.Stat(n: l.trustUp, label: "Recommendations", go: { onTab("reviews") }))
        if p.members > 1 { out.append(StatsRow.Stat(n: p.members, label: "Team", go: nil)) }
        return out
    }
}

/// One of the header's action tiles (board: Message · Directions · Share · Cart): icon over a label, white on the page, ink when `on`.
private struct ActionTileFace: View {
    let systemImage: String; let label: String; var on = false; var busy = false
    var body: some View {
        VStack(spacing: 3) {
            if busy { ProgressView().controlSize(.small).frame(height: 18) }
            else { Image(systemName: systemImage).font(.system(size: 17, weight: .medium)).frame(height: 18).accessibilityHidden(true) }
            Text(label).font(.bucks(.labelSmall)).fontWeight(.bold).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
        }
        .foregroundStyle(on ? Color.white : BucksColor.onSurface)
        .padding(.horizontal, 4).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 56)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? BucksColor.ink : BucksColor.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? Color.clear : BucksColor.outlineVariant, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
private struct ActionTile: View {
    let systemImage: String; let label: String; var on = false; var busy = false; var action: () -> Void
    var body: some View {
        Button(action: action) { ActionTileFace(systemImage: systemImage, label: label, on: on, busy: busy) }
            .buttonStyle(.plain).disabled(busy).accessibilityLabel(label)
    }
}

/// Page tabs (boards: About · Products · Posts · Jobs · Reviews): left-aligned, scroll sideways when they don't fit, the open one heavier
/// with a 2 pt ink line under it.
private struct TabStrip: View {
    let tabs: [(key: String, label: String)]
    let current: String
    var onSelect: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                ForEach(tabs, id: \.key) { t in
                    let on = t.key == current
                    Button { onSelect(t.key) } label: {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Text(t.label).font(.bucks(.labelLarge)).fontWeight(on ? .heavy : .semibold).foregroundStyle(on ? BucksColor.onSurface : BucksColor.onSurfaceVariant).lineLimit(1)
                            Spacer(minLength: 0)
                            Rectangle().fill(on ? BucksColor.onSurface : .clear).frame(height: 2)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, Gutter)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(BucksColor.outlineVariant).frame(height: 1) }
    }
}

/// Numbers under the name: synced, products, recommendations (opens Reviews) and team size. A stat with an action is tappable.
private struct StatsRow: View {
    struct Stat { var n: Int; var label: String; var go: (() -> Void)? }
    let stats: [Stat]
    var body: some View {
        HStack(spacing: 20) {
            ForEach(Array(stats.enumerated()), id: \.offset) { _, s in
                if let go = s.go {
                    Button(action: go) { face(s).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("\(s.n) \(s.label)").accessibilityHint("See \(s.label)")
                } else { face(s).accessibilityElement(children: .ignore).accessibilityLabel("\(s.n) \(s.label)") }
            }
            Spacer(minLength: 0)
        }
    }
    private func face(_ s: Stat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(s.n.formatted()).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            Muted(s.label, maxLines: 1).fixedSize()
        }
    }
}

/// Recommend / Not recommend (boards): a 48 pt capsule with a thumb; my current vote is ink with a filled thumb (shape, not colour alone).
struct RateButton: View {
    let up: Bool; let mine: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: (up ? "hand.thumbsup" : "hand.thumbsdown") + (mine ? ".fill" : "")).font(.system(size: 16, weight: .semibold)).accessibilityHidden(true)
                Text(up ? "Recommend" : "Not recommend").font(.bucks(.labelLarge)).fontWeight(.heavy).lineLimit(2).multilineTextAlignment(.center)
            }
            .foregroundStyle(mine ? Color.white : BucksColor.onSurface).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 48)
            .background(Capsule().fill(mine ? BucksColor.ink : BucksColor.surface))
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
