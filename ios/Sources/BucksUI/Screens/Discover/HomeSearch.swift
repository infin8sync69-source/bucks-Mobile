import SwiftUI
import BucksCore

/// People in Search, by name or Bucks ID, as cards with their quick actions; a tap opens the profile.
/// (Home used to type its search inline; the glass Home opens Search instead, and this part moved here.)
struct PeopleResults: View {
    let query: String
    /// The people found (Search orders its groups by how well they match).
    var onLoaded: ([PersonHit]) -> Void = { _ in }
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var people: [PersonHit] = []
    @State private var allPeople = false
    @State private var sent: Set<String> = []
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if failed {
                HStack(spacing: 10) {
                    Text("Couldn't load people.").bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                    Button("Try again") { retry += 1 }.buttonStyle(.plain).bucksFont(.labelLarge).foregroundStyle(BucksColor.primary)
                }
                .padding(.vertical, 6)
            } else if !people.isEmpty {
                GlassSectionLabel("People")
                ForEach(Array((allPeople ? people : Array(people.prefix(3))).enumerated()), id: \.element.id) { i, h in
                    PersonResultCard(hit: h, state: syncState(h), onOpen: { router.push(.person(h.id)) },
                                     onSync: { if syncState(h) == "INCOMING" { session.social.acceptSync(h.id) } else { sent.insert(h.id); session.social.syncWith(h.id, name: h.name) } },
                                     onMessage: { Task { if let c = await session.chat.openDirect(h.id) { router.push(.chat(c)) } } })
                        .enterStagger(index: min(i, 6))
                }
                if !allPeople && people.count > 3 {
                    let more = people.count - 3
                    GhostButton(more == 1 ? "Show 1 more person" : "Show \(more) more people") { allPeople = true }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(query)|\(session.me?.id ?? "")|\(retry)") { await findPeople() }
    }

    private func syncState(_ h: PersonHit) -> String {
        if h.synced || session.social.synced.contains(where: { $0.id == h.id }) { return "SYNCED" }
        if session.social.incoming.contains(where: { $0.id == h.id }) { return "INCOMING" }
        return sent.contains(h.id) ? "SENT" : "NONE"
    }

    private func findPeople() async {
        allPeople = false; failed = false
        let t = peopleQuery(query)
        guard t.count >= 2, session.me != nil else { people = []; onLoaded([]); return }
        try? await Task.sleep(nanoseconds: 300_000_000)
        if Task.isCancelled { return }
        do {
            let found = try await Backend.shared.searchPeople(t)
            if Task.isCancelled { return }
            people = found
            onLoaded(found)
            if !found.isEmpty {
                await session.social.namesFor(found.map(\.id))
                session.social.refreshSyncs()
            }
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled { return }
            people = []; failed = true; onLoaded([])
        }
    }
}
