import SwiftUI
import BucksCore

/// Phase 1b (B4, D1): sync auto-accept and personalised order, in Settings › Privacy. Only with the sync_v2 switch.
/// Under-18s (`canChange` false) see both off and locked: the server refuses to turn either on for them.
struct SocialPrefsSection: View {
    @Environment(AppSession.self) private var session
    @State private var prefs: SocialPrefs?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let p = prefs {
                SectionTitle("Sync and suggestions").padding(.top, 20).padding(.bottom, 4)
                SettingsToggleRow("Accept sync requests automatically",
                                  detail: "On: people who ask to sync are accepted at once. Requests from under-18s always wait for you.",
                                  on: Binding(get: { p.syncAutoAccept }, set: { v in save(autoAccept: v) }))
                    .disabled(!p.canChange || saving)
                SettingsToggleRow("Personalised order",
                                  detail: "On: pages the people you sync with recommend come a little higher in search and Explore. Off: the same order as everyone else.",
                                  on: Binding(get: { p.personalise }, set: { v in save(personalise: v) }))
                    .disabled(!p.canChange || saving)
                if !p.canChange {
                    Muted("These stay off for people under 18.").padding(.top, 8)
                }
            }
        }
        .task(id: session.me?.id) {
            guard Features.shared.isOn(.syncV2) else { return }
            prefs = try? await Backend.shared.mySocialPrefs()
        }
    }

    private func save(autoAccept: Bool? = nil, personalise: Bool? = nil) {
        guard prefs?.canChange == true else { return }
        saving = true
        Task {
            defer { saving = false }
            do { if let p = try await Backend.shared.setSocialPrefs(autoAccept: autoAccept, personalise: personalise) { prefs = p } }
            catch { session.toast(friendlyError(error)) }
        }
    }
}

/// Phase 1b (B4): a page's sync approval, on its dashboard for the owner and admins. Automatic is today's behaviour; By hand
/// lists who is waiting, with Accept and Decline. Only with the sync_v2 switch.
struct PageSyncApprovalCard: View {
    let listingId: String
    @Environment(AppSession.self) private var session
    @State private var manual: Bool?
    @State private var waiting: [PageSyncRequester] = []
    @State private var busy = false

    private struct Mode: Decodable { var syncApproval: String? }

    var body: some View {
        BucksCard {
            Text("Sync requests").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
            if let m = manual {
                SegmentedControl([(value: false, label: "Automatic"), (value: true, label: "By hand")],
                                 selection: Binding(get: { m }, set: { v in setMode(v) }))
                    .padding(.top, 8).disabled(busy)
                Muted(m ? "People who ask to sync wait until you or an admin accepts them." : "Anyone can sync with this page at once, as today.").padding(.top, 6)
                if m {
                    if waiting.isEmpty { Muted("Nobody is waiting.").padding(.top, 8) }
                    ForEach(waiting) { r in
                        HStack(spacing: 10) {
                            RowInitials(r.name)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(r.name.isEmpty ? "Bucks member" : r.name).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                                if !r.area.isEmpty { Muted(r.area, maxLines: 1) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            SmallButton("Accept") { respond(r, true) }.fixedSize()
                            SmallButton("Decline", tonal: true) { respond(r, false) }.fixedSize()
                        }.padding(.top, 10)
                    }
                }
            } else {
                Muted("Loading…").padding(.top, 6)
            }
        }
        .task(id: listingId) { await load() }
    }

    private func load() async {
        if let row: Mode = try? await Backend.shared.selectOne("listings", columns: "sync_approval", filters: [.eq("id", listingId)]) {
            manual = row.syncApproval == "MANUAL"
        } else { manual = false }
        waiting = (try? await Backend.shared.pageSyncRequests(listingId)) ?? []
    }

    private func setMode(_ m: Bool) {
        busy = true
        Task {
            defer { busy = false }
            do { let r = try await Backend.shared.setPageSyncApproval(listingId, manual: m); manual = r == "MANUAL"; await load() }
            catch { session.toast(friendlyError(error)) }
        }
    }

    private func respond(_ r: PageSyncRequester, _ accept: Bool) {
        Task {
            do { _ = try await Backend.shared.respondPageSync(listingId, profile: r.profileId, accept: accept); waiting.removeAll { $0.profileId == r.profileId } }
            catch { session.toast(friendlyError(error)) }
        }
    }
}

/// Phase 1b (B5): someone's "N% recommend", only when the server says it may be shown (`shown`: enough votes, never from under-18s).
/// Only with the person_trust switch; otherwise nothing is fetched or shown.
@MainActor func loadPersonTrust(_ id: String) async -> PersonTrust? {
    guard Features.shared.isOn(.personTrust) else { return nil }
    do { return try await Backend.shared.personTrust(id) } catch {
        if Features.isMissingFunction(error) { Features.shared.set(.personTrust, false) }
        return nil
    }
}
