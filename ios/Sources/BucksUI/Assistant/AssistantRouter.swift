import SwiftUI
import BucksCore

private func cloudTier(provider: String?, route: String) -> String {
    switch provider?.lowercased() {
    case "gemini": return "gemini"
    case "anthropic", "claude": return "anthropic"
    default: return route == "lite" ? "gemini" : "cloud"
    }
}

/// One line of the assistant conversation (AgentMessage on Android); `actions` are suggestion chips that submit as typed text.
public struct AgentMessage: Identifiable, Equatable {
    public let id = UUID()
    public var mine: Bool
    public var text: String
    public var actions: [String] = []
    /// Cards that open a screen (AgentCard on Android): the Cloud AI consent, a listing the cloud found.
    public var links: [AgentLink] = []
    /// Who answered, for the badge: "phone" (the rules), "gemini", "anthropic", or "cloud"; "" for notes.
    public var tier = ""
    public init(mine: Bool, text: String, actions: [String] = [], links: [AgentLink] = [], tier: String = "") {
        self.mine = mine; self.text = text; self.actions = actions; self.links = links; self.tier = tier
    }
}

/// A card under an assistant reply (AgentCard + AgentAction.Open on Android).
public struct AgentLink: Identifiable, Equatable {
    public var id: String { "\(title)|\(cta)" }
    public var title: String
    public var detail: String
    public var cta: String
    public var route: Route
}

/// How the assistant ordered results the last time it was asked to (SortMode on Android).
public enum AssistantSort: String { case trust = "TRUST", near = "NEAR", price = "PRICE"
    public var label: String { switch self { case .trust: "Most recommended"; case .near: "Nearest"; case .price: "Lowest price" } }
}

/// What `submit` did with the text.
public enum AssistantOutcome: Equatable {
    /// Not a command: the caller should run a normal search for this text.
    case search(String)
    /// The assistant answered (the text is also appended to `messages`).
    case replied(AgentMessage)
}

/// Turns typed or spoken text into app actions: BucksViewModel.submitQuery + execute on Android.
/// The intent engine (rules) only proposes a tool; this validates it, proposes money-moving steps through the
/// confirmation gate (`session.confirmAction`/`requestRide`) and never books anything itself.
@MainActor @Observable
public final class AssistantRouter {
    public private(set) var thinking = false
    /// The cloud's switch, consent and today's quota; nil until read or offline.
    public private(set) var cloud: CloudQuota?
    /// A reply to read aloud after a spoken question; the sheet speaks it and calls `spoken()`.
    public private(set) var speak: String?
    /// The cloud reply arriving word by word; nil once the finished message is in `messages`.
    public private(set) var streaming: String?
    /// Who is producing the streaming reply, updated from the server's `provider` field.
    public private(set) var streamingTier: String = "cloud"
    public func spoken() { speak = nil }
    /// Cloud AI is on and agreed to.
    public var cloudEnabled: Bool { cloud?.usable ?? false }
    public func refreshCloud() async { if CloudAssistant.available, let q = await CloudAssistant.quota() { cloud = q } }
    /// The conversation, newest last, capped at 14 lines like Android.
    public private(set) var messages: [AgentMessage] = []
    public var sort: AssistantSort = .trust
    /// What "post a request for …" asked for; the new-post screen can start from it.
    public var postDraft = ""

    private unowned let session: AppSession
    private unowned let router: Router
    private let intents: IntentRouter
    private let openSearch: (String) -> Void

    /// - Parameter onSearch: runs a marketplace search for a term (Home's "Search shops, pros and drivers for …").
    public init(session: AppSession, router: Router, intents: IntentRouter = IntentRouter(), onSearch: @escaping (String) -> Void) {
        self.session = session; self.router = router; self.intents = intents; self.openSearch = onSearch
    }

    public func clear() { messages = [] }

    /// Every typed or spoken command enters here. Plain words that aren't a command are handed back as `.search`.
    @discardableResult
    /// `spoken`: it came from the mic, so the reply is read aloud in the voice language.
    /// `panel`: typed in the assistant itself, so every line stays in the conversation (no hand-off to plain search for short words).
    public func submit(_ raw: String, spoken: Bool = false, panel: Bool = true) async -> AssistantOutcome {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return .search("") }
        if !panel && !isAgentQuery(q) && session.pendingAction == nil { openSearch(q); return .search(q) }
        append(AgentMessage(mine: true, text: q))
        thinking = true
        let ctx = "user area=\(session.me?.area ?? ""); pending=\(session.pendingAction?.title ?? "none"); online riders=\(session.dispatch.drivers.filter(\.online).count)"
        let intent = await intents.parse(q, context: ctx)
        // The cloud: Claude for questions, several steps, price or time limits; Gemini for lines the phone couldn't place (Indian
        // languages first). Offline, switched off or out of questions: the phone's own answer below.
        let lang = VoiceSettings.shared.lang
        let shown = messages.count
        if session.pendingAction == nil, let route = CloudGate.route(q, local: intent, lang: lang),
           let answer = await askCloud(q, route: route, spoken: spoken, lang: lang) {
            let (reply, then) = answer
            thinking = false; append(reply); if spoken { speak = reply.text }
            if let then { try? await Task.sleep(nanoseconds: 700_000_000); then() }
            return .replied(reply)
        }
        // Nothing understood a line that only reached the assistant by its length or script: the plain search, as before.
        if !panel && CloudGate.isClassicSearch(intent) && session.pendingAction == nil && messages.count == shown {
            thinking = false; messages.removeLast(); openSearch(q); return .search(q)
        }
        var (reply, then) = execute(intent, raw: q, spoken: spoken)
        reply.tier = "phone"
        thinking = false
        append(reply); if spoken { speak = reply.text }
        if let then { try? await Task.sleep(nanoseconds: 700_000_000); then() }
        return .replied(reply)
    }

    /// Asks the cloud (BucksViewModel.askCloud). Nil: carry on with the phone's answer. Missing consent or a used-up quota adds a
    /// note with the consent or upgrade card first. A proposal is checked (CloudAssistant.accept) and runs through `execute`, so money
    /// still moves only through the confirmation step.
    private func askCloud(_ q: String, route: CloudRoute, spoken: Bool, lang: String) async -> (AgentMessage, (() -> Void)?)? {
        guard CloudAssistant.available else { return nil }
        if cloud == nil { await refreshCloud() }
        guard let quota = cloud, quota.enabled, quota.adult else { return nil }
        if !quota.consented {
            append(AgentMessage(mine: false, text: "I can answer this better with Cloud AI. Meanwhile, here is what I can do on your phone.",
                                links: [AgentLink(title: "Cloud AI", detail: "Read what is sent and turn it on", cta: "Turn on", route: .cloudAi)]))
            return nil
        }
        guard quota.canAsk(route) else { if route == .reason { append(quotaOut(quota, gemini: false)) }; return nil }
        defer { streaming = nil; streamingTier = "cloud" }
        streamingTier = route == .lite ? "gemini" : "cloud"
        var extraCtx: [String: String] = ["active_role": "CONSUMER"]
        if session.commerce.count > 0 {
            extraCtx["cart_summary"] = "\(session.commerce.count) items totaling ₹\(session.commerce.subtotal)"
        }
        if let oid = session.commerce.myOrders.first?.id { extraCtx["last_order_id"] = oid }
        if let lastPrompt = messages.last(where: { !$0.mine })?.text, !lastPrompt.isEmpty {
            extraCtx["pending_slot_prompt"] = String(lastPrompt.prefix(120))
        }
        let routeName = route.rawValue
        let r0 = await CloudAssistant.ask(
            q, route: route, voice: spoken, area: session.me?.area,
            at: session.hereKnown ? session.here : nil,
            pending: session.pendingAction?.title, lang: lang, extraContext: extraCtx,
            onProvider: { [weak self] p in
                Task { @MainActor in self?.streamingTier = cloudTier(provider: p, route: routeName) }
            },
            onDelta: { [weak self] t in
                Task { @MainActor in self?.streaming = t }
            }
        )
        guard let r = r0 else { return nil }
        let tier = cloudTier(provider: r.provider, route: r.route)
        if let left = r.remaining { cloud?.remaining = left; if let l = r.limit { cloud?.limit = l }; if let p = r.pro { cloud?.pro = p } }
        if r.quotaOut && route == .reason && !messages.contains(where: { $0.text.hasPrefix("You've used today's") }) { append(quotaOut(quota, gemini: true)) }
        switch r.status {
        case "ok":
            if let a = r.action, let extra = executeExtraConsumerTool(a, cloudText: r.text, choices: r.choices, tier: tier) {
                return extra
            }
            if let a = r.action.flatMap(CloudAssistant.accept) {
                let (m, then) = execute(a, raw: q, spoken: spoken)
                let mergedActions = m.actions + r.choices.filter { !m.actions.contains($0) }
                return (AgentMessage(mine: false, text: r.text.isEmpty ? m.text : r.text + "\n\n" + m.text, actions: mergedActions, links: m.links, tier: tier), then)
            }
            let links = r.cards.map { AgentLink(title: $0.title, detail: $0.detail, cta: "Open", route: .listing($0.id)) }
            return (AgentMessage(mine: false, text: r.text.isEmpty ? "Here is what I found nearby." : r.text, actions: r.choices, links: links, tier: tier), nil)
        case "blocked":
            return (AgentMessage(mine: false, text: r.text.isEmpty ? "I can't help with that on Bucks." : r.text, tier: tier), nil)
        case "quota":
            append(quotaOut(quota, gemini: false))
            return nil
        case "consent":
            cloud?.consented = false
            append(AgentMessage(mine: false, text: "Turn on Cloud AI in Settings to use cloud answers.",
                                links: [AgentLink(title: "Voice & Cloud AI", detail: "Read what is sent and turn it on", cta: "Open settings", route: .cloudAi)]))
            return nil
        case "slow":
            append(AgentMessage(mine: false, text: r.text.isEmpty ? "Too many requests — wait a moment and try again. Checking on your phone instead." : r.text))
            return nil
        case "busy":
            append(AgentMessage(mine: false, text: r.text.isEmpty ? "Cloud AI is busy right now. Try again in a moment." : r.text))
            return nil
        case "off":
            cloud?.enabled = false
            append(AgentMessage(mine: false, text: r.text.isEmpty ? "Cloud AI is turned off right now. Commands still work on your phone." : r.text))
            return nil
        case "unauthorized":
            append(AgentMessage(mine: false, text: r.text.isEmpty ? "Please sign in again to use Cloud AI." : r.text))
            return nil
        case "unavailable":
            append(AgentMessage(mine: false, text: r.text.isEmpty ? "Cloud AI isn't available right now. Here is what I can do on your phone." : r.text))
            return nil
        default:
            append(AgentMessage(mine: false, text: r.text.isEmpty ? "Cloud AI isn't available right now. Here is what I can do on your phone." : r.text))
            return nil
        }
    }

    private func quotaOut(_ q: CloudQuota, gemini: Bool) -> AgentMessage {
        let text = gemini
            ? "You've used today's \(q.limit) Cloud AI questions, so a lighter assistant answered this one. They reset at midnight."
            : "You've used today's \(q.limit) Cloud AI questions. They reset at midnight. Meanwhile, here is what I can do on your phone."
        return AgentMessage(mine: false, text: text)
    }

    /// Routes extra consumer tools proposed by Gemini Flash lite without ever auto-confirming T2 money writes.
    private func executeExtraConsumerTool(_ i: ParsedIntent, cloudText: String, choices: [String], tier: String) -> (AgentMessage, (() -> Void)?)? {
        func card(_ fallback: String, _ cta: String, _ route: Route) -> AgentMessage {
            AgentMessage(mine: false, text: cloudText.isEmpty ? fallback : cloudText, actions: choices,
                         links: [AgentLink(title: cta, detail: fallback, cta: cta, route: route)], tier: tier)
        }
        switch i.tool {
        case "set_location": return (card("Pick or confirm your location on the map.", "Set location", .destination), nil)
        case "save_named_address": return (card("Save your preferred address.", "Open map", .destination), nil)
        case "add_to_cart":
            let q = (i.args["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (card(q.isEmpty ? "Browse shops to add items." : "Browse \"\(q)\" and tap Add to cart.", "Search", .search), q.isEmpty ? nil : { [openSearch] in openSearch(q) })
        case "stage_checkout": return (card("Review your cart and tap Place order to confirm.", "Review cart", .cart), nil)
        case "reorder_last": return (card("Open your past orders to repeat an order at live prices.", "My orders", .myOrders), nil)
        case "check_order_status": return (card("Check live status of your orders.", "View orders", .myOrders), nil)
        case "order_issue_action": return (card("Open your order to report or resolve an issue.", "Open orders", .myOrders), nil)
        case "want_notify_alert": return (card("Search nearby and tap Notify me when available.", "Open search", .search), nil)
        case "send_contextual_invite": return (card("Share an invite link for missing shops or drivers.", "Invite", .referrals), nil)
        default: return nil
        }
    }

    /// Fire-and-forget form for button handlers.
    public func send(_ raw: String, spoken: Bool = false) { Task { await submit(raw, spoken: spoken) } }

    private func append(_ m: AgentMessage) { messages = Array((messages + [m]).suffix(14)) }

    /// The known place a destination word names: the whole name, or one that contains its first word.
    static func place(named d: String) -> (name: String, at: LatLng)? {
        let head = d.lowercased().components(separatedBy: " ")[0]
        return Geo.places.first { $0.name.caseInsensitiveCompare(d) == .orderedSame || $0.name.lowercased().contains(head) }
    }

    private func execute(_ i: ParsedIntent, raw: String, spoken: Bool = false) -> (AgentMessage, (() -> Void)?) {
        let via = ""
        func say(_ t: String, _ actions: [String] = []) -> AgentMessage { AgentMessage(mine: false, text: t, actions: actions) }
        switch i.tool {
        case Tools.confirm:
            guard let p = session.pendingAction else { return (say("Nothing is waiting for confirmation."), nil) }
            if p.needsBiometric {
                return (say("This one needs your fingerprint, face or device PIN — please tap Confirm on the card to continue."), nil)
            }
            return (say("For safety, please tap Confirm on the card to continue."), nil)
        case Tools.cancel:
            session.cancelPendingAction()
            return (say("Cancelled."), nil)
        case Tools.showMap:
            return (say("Opening the ride screen."), { [session, router] in session.cancelPendingAction(); router.push(.chooseRide) })
        case Tools.ride:
            return rideReply(i, via: via)
        case Tools.compare, Tools.search:
            let q = (i.args["query"]).flatMap { $0.isEmpty ? nil : $0 } ?? raw
            let lead = i.tool == Tools.compare ? "Ranked by community trust, then price for" : "Here's who people nearby recommend for"
            return (say("\(lead) “\(q)”:\(via)"), { [openSearch] in openSearch(q) })
        case Tools.sort:
            sort = AssistantSort(rawValue: i.args["by"] ?? "TRUST") ?? .trust
            return (say("Sorted by \(sort.label.lowercased()). Type a search term and I'll show results that way."), nil)
        case Tools.activity:
            return (say("Opening your orders and rides."), { [router] in router.select(.account, accountTab: "activity") })
        case Tools.postRequest:
            let what = (i.args["what"]).flatMap { $0.isEmpty ? nil : $0 } ?? raw
            postDraft = "Looking for \(what) near \(session.me?.area ?? ""). Any recommendations?"
            return (say("Let's post that to your neighbourhood feed."), { [router] in router.push(.createPost) })
        case Tools.goOnline:
            return (say("Putting you online with your checked vehicle."), { [session, router] in router.select(.home); Task { await session.setOnline(true) } })
        case Tools.becomePro:
            return (say("Let's set up your pro profile."), { [router] in router.push(.myListings) })
        default:
            let tries = ["Auto to MG Road", "Order sugar", "Find a doctor", "Compare biriyani", "Show my orders"]
            if let reply = i.args["reply"], !reply.isEmpty { return (say(reply, tries), nil) }
            return (say("I didn't get that. Try 'auto to MG Road', 'order sugar' or 'compare biriyani'.", tries), nil)
        }
    }

    private func rideReply(_ i: ParsedIntent, via: String) -> (AgentMessage, (() -> Void)?) {
        func say(_ t: String, _ actions: [String] = []) -> AgentMessage { AgentMessage(mine: false, text: t, actions: actions) }
        // The model may say anything; only a passenger vehicle is booked, and an unknown word means an auto.
        let kind = VehicleKind(rawValue: i.args["vehicle"] ?? "AUTO").flatMap { $0.carriesPassengers ? $0 : nil } ?? .auto
        session.rideKind = kind
        if session.mockLocation { return (say("Mock location is on, so I can't book a ride. Turn it off in developer settings."), nil) }
        let n = session.onlineCount(kind), noun = "\(kind.label.lowercased()) rider\(n == 1 ? "" : "s")"
        guard let d = i.args["destination"], !d.isEmpty, let p = Self.place(named: d) else {
            return (say("Where to? \(n) \(kind.label.lowercased()) riders are online near you.", Geo.places.prefix(3).map { "\(kind.label) to \($0.name.components(separatedBy: ",")[0])" }), nil)
        }
        session.chooseDestPlace(p.name, at: p.at)
        let km = session.rideDest?.km ?? 0
        session.requestRide()
        return (say("\(n) \(noun) within 5 km. \(kind.label) to \(p.name), about ₹\(session.fare(kind, km: km)), cash or UPI after the trip. Confirm?\(via)", ["Yes, ring them", "Show the map first", "Cancel"]), nil)
    }
}
