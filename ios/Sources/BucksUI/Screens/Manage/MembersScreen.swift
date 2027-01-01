import SwiftUI
import BucksCore

/// Who runs a listing (owner, admins, store riders) or drives a vehicle (id "v:<vehicleId>", owner and drivers).
/// The owner invites by Bucks ID and removes people; anyone else can only leave.
struct MembersScreen: View {
    let id: String
    var body: some View {
        if id.hasPrefix("v:") { VehicleDriversScreen(vehicleId: String(id.dropFirst(2))) }
        else { ListingMembersScreen(listingId: id) }
    }
}

private struct ListingMembersScreen: View {
    let listingId: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var store = ManageStore()
    @State private var code = ""
    @State private var role = "ADMIN"
    @State private var selectedPerson: PersonHit?
    @State private var matches: [PersonHit] = []
    @State private var searchingPeople = false
    @State private var removeFor: MemberRow?
    @State private var scanning = false
    @State private var sending = false

    private var cleanInput: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var looksDirectRef: Bool {
        let c = cleanInput
        if BucksQr.looksLikeBucksId(c) { return true }
        if c.range(of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#, options: .regularExpression) != nil { return true }
        let low = c.lowercased()
        return low.hasPrefix("bucks:") || low.contains("?ref=")
    }

    private var meId: String? { session.me?.id }
    private var listing: ListingRow? { store.listings[listingId] }
    private var owner: Bool { listing?.ownerId == meId && meId != nil }
    private var title: String { listing?.title ?? "…" }
    private func name(_ pid: String) -> String { store.names[pid] ?? session.names[pid] ?? "" }
    private static let order = ["OWNER": 0, "ADMIN": 1, "STORE_RIDER": 2]

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Members", onBack: { router.pop() })
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                        Muted("The owner, admins who help run it, and the store's own delivery drivers.")
                        // Who gets told about a new order, and how (QA BUG-068).
                        BucksCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("How your team hears about orders").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                                Muted("Owner and admins: every new order rings their phones and waits under Orders with a 5-minute countdown. Any of them can accept or reject; the first answer counts. They also hear when a driver takes the delivery, or when nobody does.")
                                Muted("Store drivers: rung for this shop's deliveries once an order is accepted (cash orders go only to them).")
                                Muted("Each person needs \"New orders for my businesses\" turned on in Settings > Notifications.")
                            }
                        }.padding(.top, 14)
                        SectionTitle("People").padding(.top, 20).padding(.bottom, 4)
                        people
                        if owner { invite } else { Notice("Only the owner can invite or remove people.").padding(.top, 20) }
                    }.padding(Gutter).padding(.bottom, 16)
                }.scrollDismissesKeyboard(.interactively)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .task {
            await store.loadListing(listingId)
            await store.loadMembers(listingId, me: meId, toast: session.toast)
        }
        .manageQrScanner(isPresented: $scanning, onResult: { raw in
            switch BucksQr.parse(raw) {
            case .bucksId(let c): code = c; selectedPerson = nil
            case .referral(let r): code = r; selectedPerson = nil
            default:
                if BucksQr.looksLikeReferral(raw) { code = raw.trimmingCharacters(in: .whitespacesAndNewlines); selectedPerson = nil }
                else { session.toast("That isn't a Bucks ID or referral QR code.") }
            }
        }, onError: { session.toast($0) })
        .task(id: "\(code)|\(selectedPerson?.id ?? "")") {
            guard selectedPerson == nil, session.me != nil, cleanInput.count >= 2, !looksDirectRef else {
                matches = []; searchingPeople = false; return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            searchingPeople = true; defer { searchingPeople = false }
            let found = (try? await Backend.shared.searchPeople(cleanInput)) ?? []
            if Task.isCancelled { return }
            matches = Array(found.filter { $0.id != meId }.prefix(5))
        }
        .bucksConfirm(isPresented: Binding(get: { removeFor != nil }, set: { if !$0 { removeFor = nil } }),
                      title: removeTitle, message: removeMessage, confirmTitle: removeFor?.profileId == meId ? "Leave" : "Remove", destructive: true) {
            if let m = removeFor { Task { if await store.removeMember(listingId: listingId, profileId: m.profileId, me: meId, toast: session.toast) { session.listings.refresh(); router.pop() } } }
        }
    }

    @ViewBuilder private var people: some View {
        if let rows = store.members[listingId] {
            if rows.isEmpty { Muted("Only you so far.") }
            ForEach(rows.sorted { (Self.order[$0.role] ?? 9, name($0.profileId).lowercased()) < (Self.order[$1.role] ?? 9, name($1.profileId).lowercased()) }, id: \.profileId) { m in
                HStack(spacing: 12) {
                    Avatar(initials: initials(name(m.profileId).isEmpty ? "?" : name(m.profileId)), size: 40, photoUrl: session.social.photoOf(m.profileId)).opensProfile(m.profileId, name: name(m.profileId))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name(m.profileId) + (m.profileId == meId ? " (you)" : "")).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).opensProfile(m.profileId, name: name(m.profileId))
                        Muted(roleLabel(m.role, vehicle: false) + " · " + roleExplain(m.role, vehicle: false), maxLines: 2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if owner && m.role != "OWNER" {
                        Button { removeFor = m } label: { Image(systemName: "person.fill.xmark").foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Remove")
                    } else if m.profileId == meId && m.role != "OWNER" { SmallButton("Leave", tonal: true) { removeFor = m } }
                }.padding(.vertical, 8)
                BucksDivider()
            }
        } else { BucksLoader().frame(maxWidth: .infinity).padding(40) }
    }

    @ViewBuilder private var invite: some View {
        SectionTitle("Invite someone").padding(.top, 24).padding(.bottom, 4)
        Muted("Search by name, paste a full UUID, enter an 8-char Bucks ID, or scan a QR.").padding(.bottom, 10)
        HStack(spacing: 8) {
            BucksField(Binding(get: { code }, set: { code = String($0.prefix(160)); selectedPerson = nil }), placeholder: "Name, Bucks ID, or UUID")
            IconAction("qrcode.viewfinder", "Scan a Bucks ID or referral QR") { scanning = true }
        }
        if searchingPeople { ProgressView().progressViewStyle(.linear).padding(.top, 4) }
        if let p = selectedPerson {
            BucksCard(tint: true, padding: 10) {
                HStack(spacing: 10) {
                    Avatar(initials: initials(p.name.isEmpty ? "?" : p.name), size: 34)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(p.name).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        Muted([p.area.isEmpty ? nil : p.area, p.shortCode.isEmpty ? nil : p.shortCode].compactMap { $0 }.joined(separator: " · "), maxLines: 1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button { selectedPerson = nil; code = "" } label: { Image(systemName: "xmark").foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 32, height: 32) }.buttonStyle(.plain).accessibilityLabel("Clear")
                }
            }.padding(.top, 6)
        } else if !matches.isEmpty {
            BucksCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { idx, p in
                        Button {
                            selectedPerson = p; code = p.name
                        } label: {
                            HStack(spacing: 10) {
                                Avatar(initials: initials(p.name.isEmpty ? "?" : p.name), size: 36)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(p.name).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                    Muted([p.area.isEmpty ? nil : p.area, p.shortCode.isEmpty ? nil : p.shortCode].compactMap { $0 }.joined(separator: " · "), maxLines: 1)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Text("Select").font(.bucks(.labelLarge)).foregroundStyle(BucksColor.primary)
                            }.padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if idx < matches.count - 1 { BucksDivider() }
                    }
                }
            }.padding(.top, 6)
        }
        FieldLabel("Role")
        HStack(spacing: 8) {
            BucksChip("Admin", selected: role == "ADMIN") { role = "ADMIN" }
            BucksChip("Store driver", selected: role == "STORE_RIDER") { role = "STORE_RIDER" }
            Spacer(minLength: 0)
        }
        Muted(roleExplain(role, vehicle: false)).padding(.top, 6)
        // What a store rider still has to do before an order can ring them, and the app for one who isn't on Bucks yet.
        if role == "STORE_RIDER" {
            Muted(storeRiderNeeds(session.commerce.deliveryRadiusLabel)).padding(.top, 6)
                .task { await session.commerce.loadDeliveryRadius() }
            ShareSmallButton(title: "Send them the Bucks app", text: Invite.shareText(Invite.storeRider(shop: title)), tonal: true).fixedSize().padding(.top, 8)
        }
        PrimaryButton("Send invite", enabled: (selectedPerson != nil || looksDirectRef) && !sending) { Task { await send() } }.padding(.top, 14)
        let pending = store.sentInvites[listingId] ?? []
        if !pending.isEmpty {
            SectionTitle("Invites sent").padding(.top, 24).padding(.bottom, 4)
            ForEach(pending) { i in
                HStack(spacing: 12) {
                    Avatar(initials: initials(name(i.inviteeId).isEmpty ? "?" : name(i.inviteeId)), size: 40, photoUrl: session.social.photoOf(i.inviteeId))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name(i.inviteeId)).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                        Muted("Invited as \(roleLabel(i.role, vehicle: false).lowercased()) · waiting for their answer")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button("Cancel") { Task { await store.revoke(listingId: listingId, invite: i, toast: session.toast) } }
                        .buttonStyle(.plain).font(.bucks(.labelLarge)).foregroundStyle(BucksColor.primary)
                }.padding(.vertical, 8)
                BucksDivider()
            }
        }
    }

    private var removeTitle: String {
        guard let m = removeFor else { return "" }
        return m.profileId == meId ? "Leave \(title)?" : "Remove \(name(m.profileId))?"
    }
    private var removeMessage: String {
        guard let m = removeFor else { return "" }
        return m.profileId == meId ? "You'll no longer be able to manage this listing or take its orders. The owner can invite you again."
            : "\(name(m.profileId)) will no longer be \(roleLabel(m.role, vehicle: false).lowercased()) here. You can invite them again later."
    }

    private func send() async {
        sending = true; defer { sending = false }
        let chosen = selectedPerson
        let targetRef = (chosen?.shortCode.isEmpty == false ? chosen?.shortCode : nil) ?? chosen?.id ?? cleanInput
        if await store.invite(listingId: listingId, bucksId: targetRef, role: role, displayLabel: chosen?.name, toast: session.toast) {
            code = ""; selectedPerson = nil; matches = []
        }
    }
}
