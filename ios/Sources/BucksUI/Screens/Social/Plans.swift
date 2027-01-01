import SwiftUI
import BucksCore

// Social wave 1, Brief 3: Plans in a chat (docs/SOCIAL_WAVE.md). The data and rules are in BucksCore/Plans.swift; this file is the
// chat's plan store, the plan card, the sheet that makes one, the screen a plan link opens, and "Book auto there". ChatScreen only
// hooks these in. Same screens and words as Android's ui/social/Plans.kt.

/// The plans of one chat, loaded with plan_view as their card messages arrive and kept fresh by realtime.
@MainActor @Observable
final class PlanStore {
    private(set) var plans: [String: PlanView] = [:]
    /// Plans I can't see (any more): left the chat, its message removed, a block. The card says "No longer available".
    private(set) var gone: Set<String> = []
    private(set) var busy: Set<String> = []
    @ObservationIgnored private var known = Set<String>()

    func has(_ id: String) -> Bool { known.contains(id.lowercased()) }
    /// The plan cards among a chat's messages.
    func want(_ msgs: [MessageRow]) {
        let ids = msgs.filter { $0.deletedAt == nil }.compactMap { CardRef($0.card) }.filter { $0.kind == "plan" }.map(\.id)
        for id in ids { ensure(id) }
    }
    /// Loads a plan the first time a card asks for it.
    func ensure(_ id: String) { if known.insert(id.lowercased()).inserted { load(id.lowercased()) } }

    /// Loads a plan again, and puts its reminder where the plan now says (or takes it away). A failed call changes nothing.
    func load(_ id: String) {
        Task {
            do {
                if let p = try await Backend.shared.planView(id) { plans[id] = p; gone.remove(id); PlanReminders.sync(p) }
                else { plans[id] = nil; gone.insert(id); PlanReminders.cancel(id) }
            } catch {}
        }
    }

    func reply(_ id: String, _ choice: Int, session: AppSession) {
        guard !busy.contains(id) else { return }
        busy.insert(id)
        Task {
            do { try await Backend.shared.replyPlan(id, choice: choice) } catch { session.toast(friendlyError(error)) }
            busy.remove(id); load(id)
        }
    }

    func cancel(_ id: String, session: AppSession) {
        guard !busy.contains(id) else { return }
        busy.insert(id)
        Task {
            do { try await Backend.shared.cancelPlan(id); session.toast("Plan cancelled.") } catch { session.toast(friendlyError(error)) }
            busy.remove(id); load(id)
        }
    }

    /// Listens to chat_plans and chat_plan_replies while the chat is open. A change to a plan this chat doesn't show (or a DELETE,
    /// which carries only ids) is ignored or only reloads that plan.
    func live(conversation: String) async {
        await withTaskGroup(of: Void.self) { g in
            g.addTask { @MainActor in
                for await c in Backend.shared.changes(table: "chat_plans", filter: "conversation_id=eq.\(conversation)") {
                    if let id = planIdOf(c, key: "id"), self.has(id) { self.load(id) }
                }
            }
            g.addTask { @MainActor in
                for await c in Backend.shared.changes(table: "chat_plan_replies") {
                    if let id = planIdOf(c, key: "plan_id"), self.has(id) { self.load(id) }
                }
            }
        }
    }
}

// MARK: the card

/// A plan in its chat, from plan_view: the title, each option with its time and how many picked it (a count, never who), my pick,
/// "Can't", and Cancel for the person who made it. Tapping the title lights the card up (`onFocus`); it never opens the chat again.
/// Shown while chat_plans_on is 1; at 0 the chat shows the read-only card from resolve_cards instead.
struct PlanCardView: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    let store: PlanStore
    let planId: String
    let fg: Color
    var onFocus: () -> Void = {}
    @State private var confirmCancel = false

    var body: some View {
        let plan = store.plans[planId], gone = store.gone.contains(planId), busy = store.busy.contains(planId)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "calendar").font(.system(size: 11, weight: .semibold))
                Text("Plan").bucks(.labelSmall)
                if plan?.cancelled == true && !gone {
                    Text("Cancelled").bucks(.labelSmall).foregroundStyle(fg).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(fg.opacity(0.16))).padding(.leading, 4)
                }
            }.foregroundStyle(fg.opacity(0.75))
            if gone {
                Text("No longer available").bucks(.titleSmall).foregroundStyle(fg.opacity(0.8)).padding(.top, 4)
            } else if let plan {
                let open = !plan.cancelled, counts = plan.counts
                Text(plan.title).bucks(.titleSmall).fontWeight(.semibold).foregroundStyle(fg).lineLimit(3).padding(.top, 4).padding(.bottom, 6)
                    .onTapGesture(perform: onFocus)
                ForEach(Array(plan.options.enumerated()), id: \.offset) { i, o in
                    option(i, o, mine: plan.myChoice == i, count: i < counts.count ? counts[i] : 0, open: open, busy: busy)
                }
                if open {
                    let cant = plan.myChoice == -1
                    HStack {
                        Button { store.reply(planId, -1, session: session) } label: {
                            Text(cant ? "You can't make it" : "Can't").bucks(.labelLarge).fontWeight(cant ? .bold : .regular).foregroundStyle(fg)
                                .padding(.horizontal, 10).padding(.vertical, 6).background(Capsule().fill(cant ? fg.opacity(0.18) : .clear))
                        }.buttonStyle(.plain).disabled(busy).accessibilityAddTraits(cant ? .isSelected : [])
                        Spacer(minLength: 0)
                        if plan.createdBy == session.me?.id {
                            Button { confirmCancel = true } label: {
                                Text("Cancel plan").bucks(.labelLarge).foregroundStyle(fg).padding(.horizontal, 10).padding(.vertical, 6)
                            }.buttonStyle(.plain).disabled(busy)
                        }
                    }.padding(.top, 6)
                }
            } else {
                Text("…").bucks(.titleSmall).foregroundStyle(fg).padding(.top, 4)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(minWidth: 220, maxWidth: 280, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.10)))
        .onAppear { store.ensure(planId) }
        .confirmationDialog("Cancel this plan?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Cancel plan", role: .destructive) { store.cancel(planId, session: session) }
            Button("Keep plan", role: .cancel) {}
        } message: { Text("Everyone in the chat will see it's cancelled.") }
    }

    private func option(_ i: Int, _ o: PlanOption, mine: Bool, count: Int, open: Bool, busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if o.listingId != nil { Image(systemName: "storefront").font(.system(size: 11)).foregroundStyle(fg.opacity(0.8)) }
                Text(o.place).bucks(.bodyMedium).fontWeight(.semibold).foregroundStyle(fg.opacity(open ? 1 : 0.7)).lineLimit(2)
                Spacer(minLength: 0)
                if mine { Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(fg).accessibilityLabel("Your pick") }
            }
            if let d = o.date { Text(PlanRules.whenText(d)).bucks(.bodySmall).foregroundStyle(fg.opacity(0.8)) }
            HStack {
                Text(["\(count) picked", mine ? "Your pick" : nil].compactMap { $0 }.joined(separator: " · ")).bucks(.labelSmall).foregroundStyle(fg.opacity(0.75))
                Spacer(minLength: 0)
                if open {
                    Button { bookAutoThere(session, router, o) } label: {
                        HStack(spacing: 3) { Image(systemName: "car.fill").font(.system(size: 11)); Text("Book auto there").bucks(.labelMedium).fontWeight(.semibold) }
                            .foregroundStyle(fg).padding(.horizontal, 6).padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fg.opacity(mine ? 0.22 : 0.06)))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture { if open && !busy { store.reply(planId, i, session: session) } }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(mine ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: Book auto there

/// "Book auto there": only fills in the ride screen's destination for me. With the place's position (the option's, or the Bucks page's
/// own stored one) it opens Choose ride on it; otherwise the destination search with the place's name typed in. The person still
/// chooses, confirms the pick-up and taps to book: nothing is requested here.
@MainActor func bookAutoThere(_ session: AppSession, _ router: Router, _ o: PlanOption) {
    Task {
        var at: LatLng?
        if let lat = o.lat, let lng = o.lng { at = LatLng(lat, lng) } else if let l = o.listingId { at = try? await Backend.shared.listingPoint(l) }
        session.setRideKind(.auto); session.startRide()
        if let at { session.chooseDestPlace(o.place, at: at); router.push(.chooseRide) }
        else { PlanRide.offer(o.place); router.push(.destination) }
    }
}

// MARK: making a plan

/// The sheet behind "Plan": a title and one to three options, each a place (typed, or a Bucks page from search_listings) and a date and
/// time still to come. It never reads where the phone is: a page brings its own stored position, a typed place none. create_plan posts
/// the card; `onCreated` lets the chat pick the message up at once.
struct PlanSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let conversationId: String
    var onCreated: () -> Void = {}
    @State private var title = ""
    @State private var options = [PlanDraftOption()]
    @State private var problem: PlanProblem?
    @State private var sending = false
    @State private var searchFor: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Make a plan").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).padding(.bottom, 12)
                BucksField(Binding(get: { title }, set: { title = String($0.prefix(PlanRules.titleMax)); problem = nil }), placeholder: "What's the plan?")
                ForEach($options) { $o in optionEditor($o) }
                if options.count < PlanRules.maxOptions {
                    Button { options.append(PlanDraftOption()); problem = nil } label: { Text("Add another option").bucks(.labelLarge).foregroundStyle(BucksColor.primary) }
                        .buttonStyle(.plain).padding(.vertical, 8)
                }
                Muted("Plans share a place and a time, never where you are.").padding(.vertical, 8)
                if let problem { Text(problem.message).bucks(.bodyMedium).foregroundStyle(BucksColor.bad).padding(.bottom, 8) }
                PrimaryButton("Post plan", enabled: !sending) { submit() }
            }.padding(20)
        }
        .bucksBackground()
        .presentationDetents([.large]).presentationDragIndicator(.visible)
    }

    @ViewBuilder private func optionEditor(_ o: Binding<PlanDraftOption>) -> some View {
        let index = (options.firstIndex { $0.id == o.wrappedValue.id } ?? 0) + 1
        HStack {
            Text("Option \(index)").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
            Spacer()
            if options.count > 1 {
                Button { let id = o.wrappedValue.id; options.removeAll { $0.id == id }; if searchFor == id { searchFor = nil }; problem = nil } label: {
                    Image(systemName: "xmark").foregroundStyle(BucksColor.onSurface).frame(width: 40, height: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Remove option")
            }
        }
        if o.wrappedValue.listingId != nil {
            HStack(spacing: 8) {
                Image(systemName: "storefront").foregroundStyle(BucksColor.primary)
                Text("Bucks page · \(o.wrappedValue.listingTitle ?? o.wrappedValue.place)").bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                Spacer(minLength: 0)
                Button { o.wrappedValue = PlanDraftOption(at: o.wrappedValue.at) } label: {
                    Image(systemName: "xmark").foregroundStyle(BucksColor.onSurface).frame(width: 40, height: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Clear page")
            }
            .padding(.leading, 12).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BucksColor.surfaceContainerHigh)).padding(.bottom, 10)
        } else {
            BucksField(Binding(get: { o.wrappedValue.place }, set: { o.wrappedValue.place = String($0.prefix(PlanRules.placeMax)); problem = nil }), placeholder: "Place")
            if searchFor == o.wrappedValue.id {
                PageSearch { hit in
                    searchFor = nil
                    let id = o.wrappedValue.id
                    o.wrappedValue.place = String(hit.title.prefix(PlanRules.placeMax)); o.wrappedValue.listingId = hit.id; o.wrappedValue.listingTitle = hit.title
                    o.wrappedValue.lat = nil; o.wrappedValue.lng = nil
                    // The page's own stored position, when there is one; never the phone's.
                    Task {
                        if let p = try? await Backend.shared.listingPoint(hit.id), let k = options.firstIndex(where: { $0.id == id && $0.listingId == hit.id }) {
                            options[k].lat = p.lat; options[k].lng = p.lng
                        }
                    }
                }
            } else {
                Button { searchFor = o.wrappedValue.id } label: {
                    Label("Pick a Bucks page", systemImage: "storefront").font(.bucks(.labelLarge)).foregroundStyle(BucksColor.primary)
                }.buttonStyle(.plain).padding(.bottom, 10)
            }
        }
        if let at = o.wrappedValue.at {
            DatePicker("Date and time", selection: Binding(get: { at }, set: { o.wrappedValue.at = $0; problem = nil }),
                       in: Date()...Date().addingTimeInterval(364 * 86_400), displayedComponents: [.date, .hourAndMinute])
                .font(.bucks(.bodyLarge)).foregroundStyle(BucksColor.onSurface).padding(.bottom, 14)
        } else {
            GhostButton("Pick date and time") {
                let next = Date().addingTimeInterval(3600)
                o.wrappedValue.at = Date(timeIntervalSince1970: (next.timeIntervalSince1970 / 900).rounded(.up) * 900); problem = nil
            }.padding(.bottom, 14)
        }
    }

    private func submit() {
        guard !sending else { return }
        if let p = PlanRules.problem(title: title, options: options, now: Date()) { problem = p; return }
        let opts = options.map(\.option)
        sending = true
        Task {
            do {
                _ = try await Backend.shared.createPlan(conversationId, title: title, options: opts, fallback: PlanRules.fallback(opts))
                onCreated(); dismiss()
            } catch { session.toast(friendlyError(error)) }
            sending = false
        }
    }
}

/// Bucks pages to meet at, from search_listings around the area the app already searches in (the Home search's point).
private struct PageSearch: View {
    @Environment(AppSession.self) private var session
    let onPick: (SearchHit) -> Void
    @State private var q = ""
    @State private var hits: [SearchHit] = []
    @State private var searched = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BucksField(Binding(get: { q }, set: { q = String($0.prefix(60)) }), placeholder: "Search Bucks pages")
            if searched && hits.isEmpty { Muted("No pages match.").padding(.bottom, 8) }
            ForEach(hits) { h in
                Button { onPick(h) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "storefront").foregroundStyle(BucksColor.primary)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(h.title).bucks(.bodyMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                            if !h.area.isEmpty { Muted(h.area, maxLines: 1) }
                        }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 8).padding(.vertical, 10).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(.bottom, 8)
        .task(id: q) {
            let t = q.trimmingCharacters(in: .whitespaces)
            guard t.count >= 2 else { hits = []; searched = false; return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            let center = session.hereKnown ? session.mePos : Geo.center
            hits = Array(((try? await Backend.shared.search(t, at: center, radiusM: 50_000, kinds: ["BUSINESS"])) ?? []).prefix(6)); searched = true
        }
    }
}

// MARK: bucks.app/plan/<id>

/// A plan link (or a reminder) lands here: plan_view names the plan's chat, the chat opens scrolled to the plan, and this screen goes
/// away. When that chat is the screen underneath, it goes back to it instead of opening it twice. Someone who can't see the plan is
/// told so and sent back.
struct PlanLinkScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    let planId: String

    var body: some View {
        VStack(spacing: 12) { ProgressView(); Muted("Opening the plan…", align: .center) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .bucksBackground().bucksHideNavigationBar()
            .task(id: planId) { await open() }
    }

    private func open() async {
        do {
            guard let p = try await Backend.shared.planView(planId.lowercased()) else { session.toast("This plan is no longer available."); leave(); return }
            PlanFocus.shared.open(conversation: p.conversationId, plan: p.id)
            var path = router.path
            guard path.last == .plan(planId) else { return }
            path.removeLast()
            if path.last != .chat(p.conversationId) { path.append(.chat(p.conversationId)) }
            router.path = path
        } catch { session.toast(friendlyError(error)); leave() }
    }
    private func leave() { if router.path.last == .plan(planId) { router.pop() } }
}
