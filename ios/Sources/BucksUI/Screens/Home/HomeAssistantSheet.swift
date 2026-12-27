import SwiftUI
import BucksCore

private let handsFreeKey = "bucks.handsFree"
private let assistantRideRegex = try? NSRegularExpression(pattern: "\\b(auto|cab|taxi|ride|rickshaw|bike|scooter|commute|vehicle|tempo|van)\\b", options: .caseInsensitive)

private struct HomeAssistantTurn: Identifiable {
    let id = UUID()
    let fromUser: Bool
    let text: String
    var listings: [SearchHit] = []
    var points: [String: LatLng] = [:]
    var vehicles: [RideOption] = []
    var places: [MapServices.PlaceHit] = []
    var showActivityLink = false
}

/// Zero-click Voice + Interactive Chat Assistant docked to Home's map search bar.
/// When Hands-free is enabled, opening via the mic starts listening automatically, speaks concise answers aloud,
/// syncs matching pins onto the live Home map, and re-arms the microphone until two consecutive silences.
struct HomeAssistantSheet: View {
    var startListening: Bool = false
    var initialQuery: String = ""
    var onMapResults: ([SearchHit], [String: LatLng]) -> Void
    var onDismiss: () -> Void

    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router

    @State private var recognizer = VoiceRecognizer()
    @State private var speaker = Speaker.shared
    @State private var handsFree = UserDefaults.standard.bool(forKey: handsFreeKey)
    @State private var input = ""
    @State private var busy = false
    @State private var turns: [HomeAssistantTurn] = []
    @State private var silenceErrors = 0
    @State private var wasSpeaking = false
    @State private var didSeed = false
    @FocusState private var focused: Bool

    private let starters = ["Nearby open shops", "Book an auto", "Online services", "My orders", "Food near me"]

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if turns.isEmpty { introCard }
                        ForEach(turns) { t in turnView(t).id(t.id) }
                        if busy {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Muted("Searching nearby…")
                            }
                            .padding(.vertical, 4).id("busy")
                        }
                    }
                    .padding(Gutter)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: turns.count) { _, _ in
                    if let last = turns.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            if recognizer.listening { liveVoiceBar }
            composer
        }
        .bucksBackground()
        .onAppear {
            guard !didSeed else { return }
            didSeed = true
            let q = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                Task { await handle(q, spoken: false) }
            } else if startListening || handsFree {
                beginListening()
            } else {
                focused = true
            }
        }
        .onDisappear {
            recognizer.cancel()
            speaker.stop()
        }
        .onChange(of: speaker.speaking) { _, nowSpeaking in
            if nowSpeaking {
                wasSpeaking = true
            } else if wasSpeaking {
                wasSpeaking = false
                if handsFree && silenceErrors < 2 && !busy {
                    Task {
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        guard !Task.isCancelled, handsFree, !recognizer.listening, !speaker.speaking else { return }
                        beginListening()
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { onDismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                    .frame(width: 40, height: 40).background(Circle().fill(BucksColor.surfaceContainer))
            }.buttonStyle(.plain).accessibilityLabel("Close")
            VStack(alignment: .leading, spacing: 1) {
                Text("Bucks Assistant").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                Text(recognizer.listening ? "Listening…" : (handsFree ? "Hands-free voice on" : "Voice & live search"))
                    .bucks(.bodySmall).foregroundStyle(recognizer.listening ? BucksColor.primary : BucksColor.onSurfaceVariant)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button {
                handsFree.toggle()
                UserDefaults.standard.set(handsFree, forKey: handsFreeKey)
                silenceErrors = 0
                if handsFree && !recognizer.listening && !speaker.speaking { beginListening() }
                if !handsFree && recognizer.listening { recognizer.cancel() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: handsFree ? "waveform.circle.fill" : "waveform.circle")
                    Text("Hands-free").bucks(.labelMedium).fontWeight(.bold)
                }
                .foregroundStyle(handsFree ? BucksColor.onPrimary : BucksColor.onSurface)
                .padding(.horizontal, 12).frame(height: 36)
                .background(Capsule().fill(handsFree ? BucksColor.primary : BucksColor.surfaceContainer))
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, Gutter).padding(.vertical, 12)
        .overlay(alignment: .bottom) { BucksDivider() }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ask for anything nearby").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            Muted("Speak or type to find online shops, services, live auto/cab/bike pricing, directions, or your active orders. Results pin straight onto the map.")
            FlowLayout(spacing: 8) {
                ForEach(starters, id: \.self) { s in
                    BucksChip(s, selected: false) { Task { await handle(s, spoken: false) } }
                }
            }
            VoiceLanguageChips().padding(.top, 4)
        }
    }

    private func turnView(_ t: HomeAssistantTurn) -> some View {
        VStack(alignment: t.fromUser ? .trailing : .leading, spacing: 8) {
            Text(t.text)
                .bucks(.bodyMedium)
                .foregroundStyle(t.fromUser ? BucksColor.onPrimary : BucksColor.onSurface)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(t.fromUser ? BucksColor.primary : BucksColor.surfaceContainer))
                .frame(maxWidth: .infinity, alignment: t.fromUser ? .trailing : .leading)

            if !t.vehicles.isEmpty {
                VStack(spacing: 6) {
                    ForEach(t.vehicles.prefix(5)) { o in
                        HStack(spacing: 10) {
                            Image(systemName: o.vehicle.systemImage).foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.02)).frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(o.model.isEmpty ? o.vehicle.label : o.model) · \(o.plate)").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                Text("₹\(o.base) + ₹\(o.perKm)/km · \(o.distanceText)").bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            SmallButton("Book") {
                                session.setRideKind(o.vehicle)
                                session.startRide()
                                session.dispatch.selectOnly(o.pick)
                                onDismiss()
                                router.push(.destination)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(BucksColor.surface))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                    }
                    SmallButton("Ring all nearby · First to accept", tonal: true) {
                        session.dispatch.clearPicks()
                        session.startRide()
                        onDismiss()
                        router.push(.destination)
                    }
                }
            }

            if !t.listings.isEmpty {
                VStack(spacing: 6) {
                    ForEach(t.listings.prefix(6)) { h in
                        let isService = h.kind == "SKILL" || h.kind == "SERVICE"
                        let accent = isService ? Color(red: 0.31, green: 0.27, blue: 0.90) : Color(red: 0.086, green: 0.639, blue: 0.290)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Circle().fill(h.online ? accent : BucksColor.outline).frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(h.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                    Muted([h.category, h.online ? "Online" : "", formatDistance(h.distanceM)].filter { !$0.isEmpty }.joined(separator: " · "), maxLines: 1)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            HStack(spacing: 8) {
                                SmallButton("Open") { onDismiss(); router.push(.listing(h.id)) }
                                if let pt = t.points[h.id] {
                                    SmallButton("Route", tonal: true) {
                                        onDismiss()
                                        openMapsTo(router, name: h.title, detail: h.area, at: pt)
                                    }
                                    SmallButton("On map", tonal: true) {
                                        onMapResults(t.listings, t.points)
                                        onDismiss()
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(BucksColor.surface))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                    }
                }
            }

            if !t.places.isEmpty {
                VStack(spacing: 6) {
                    ForEach(t.places.prefix(4), id: \.self) { p in
                        HStack(spacing: 10) {
                            Image(systemName: "mappin.and.ellipse").foregroundStyle(BucksColor.primary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                if !p.detail.isEmpty { Muted(p.detail, maxLines: 1) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            SmallButton("Route", tonal: true) {
                                onDismiss()
                                openMapsTo(router, name: p.name, detail: p.detail, at: p.at)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(BucksColor.surface))
                    }
                }
            }

            if t.showActivityLink {
                SmallButton("Open Activity Hub", tonal: true) {
                    onDismiss()
                    router.push(.myOrders)
                }
            }
        }
    }

    private var liveVoiceBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform").foregroundStyle(BucksColor.primary)
                .symbolEffect(.variableColor.iterative, isActive: recognizer.listening)
            Text(recognizer.partial.isEmpty ? "Listening… speak now" : recognizer.partial)
                .bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Stop") { recognizer.stop() }
                .buttonStyle(.plain).font(.bucks(.labelLarge)).foregroundStyle(BucksColor.primary)
        }
        .padding(.horizontal, Gutter).padding(.vertical, 10)
        .background(BucksColor.primaryContainer.opacity(0.6))
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Ask or search anything…", text: $input)
                .font(.bucks(.bodyMedium)).focused($focused)
                .submitLabel(.send)
                .onSubmit { submitText() }
                .padding(.horizontal, 14).frame(minHeight: 46)
                .background(Capsule().fill(BucksColor.surfaceContainer))
            Button {
                if recognizer.listening { recognizer.stop() } else { silenceErrors = 0; beginListening() }
            } label: {
                Image(systemName: recognizer.listening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(BucksColor.onPrimary)
                    .frame(width: 46, height: 46).background(Circle().fill(recognizer.listening ? BucksColor.error : BucksColor.primary))
            }.buttonStyle(.plain).accessibilityLabel(recognizer.listening ? "Stop listening" : "Speak")
            if !input.trimmingCharacters(in: .whitespaces).isEmpty {
                Button { submitText() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)).foregroundStyle(BucksColor.onPrimary)
                        .frame(width: 46, height: 46).background(Circle().fill(BucksColor.secondary))
                }.buttonStyle(.plain).accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, Gutter).padding(.vertical, 10)
        .background(BucksColor.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { BucksDivider() }
    }

    private func submitText() {
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        input = ""
        Task { await handle(q, spoken: false) }
    }

    private func beginListening() {
        speaker.stop()
        recognizer.toggle(
            lang: VoiceSettings.shared.lang,
            onResult: { heard in
                silenceErrors = 0
                Task { await handle(heard, spoken: true) }
            },
            onError: { err in
                silenceErrors += 1
                if silenceErrors >= 2 && handsFree {
                    turns.append(HomeAssistantTurn(fromUser: false, text: "Paused hands-free after silence. Tap the mic whenever you're ready."))
                } else {
                    session.toast(err)
                }
            }
        )
    }

    private func handle(_ raw: String, spoken: Bool) async {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        turns.append(HomeAssistantTurn(fromUser: true, text: q))
        busy = true; defer { busy = false }
        let low = q.lowercased()
        let me = session.mePos

        if low.contains("order") || low.contains("delivery") || low.contains("activity") || low.contains("my ride") {
            let reply = "Opening your orders and deliveries right here."
            turns.append(HomeAssistantTurn(fromUser: false, text: reply, showActivityLink: true))
            if spoken || handsFree { speaker.say(reply, lang: VoiceSettings.shared.lang) }
            return
        }

        let wantsRide = assistantRideRegex?.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)) != nil
        if wantsRide {
            let kind: VehicleKind? = low.contains("bike") || low.contains("scooter") ? .bike
                : (low.contains("auto") || low.contains("rickshaw") ? .auto
                : (low.contains("cab") || low.contains("taxi") ? .cab : nil))
            await session.dispatch.loadRideOptions(at: me, kind: kind)
            let opts = session.dispatch.rideOptions.filter { kind == nil || $0.vehicle == kind }
            let reply = opts.isEmpty
                ? "No online vehicles matched right now. You can still open booking to ring nearby drivers."
                : "Found \(opts.count) online \(opts.count == 1 ? "vehicle" : "vehicles") near you. Tap Book on your preferred rate or ring all."
            turns.append(HomeAssistantTurn(fromUser: false, text: reply, vehicles: opts))
            if spoken || handsFree { speaker.say(reply, lang: VoiceSettings.shared.lang) }
            return
        }

        let searchTerm: String
        if low.contains("online shop") || low.contains("open shop") || low.contains("nearby open") { searchTerm = "" }
        else if low.contains("online service") || low.contains("service") { searchTerm = "" }
        else { searchTerm = q }

        async let hitsTask = try? Backend.shared.search(searchTerm, at: me, radiusM: 10_000)
        async let placesTask = MapServices.search(q, near: me)
        let allHits = (await hitsTask) ?? []
        let places = Array((await placesTask).prefix(4))

        let filtered: [SearchHit]
        if low.contains("online") || low.contains("open") {
            filtered = allHits.filter(\.online)
        } else if low.contains("service") {
            filtered = allHits.filter { $0.kind == "SKILL" || $0.kind == "SERVICE" }
        } else {
            filtered = allHits
        }
        let pts = (try? await Backend.shared.listingPoints(filtered.prefix(24).map(\.id))) ?? [:]
        if !filtered.isEmpty { onMapResults(filtered, pts) }

        let reply: String
        if !filtered.isEmpty {
            let liveCount = filtered.filter(\.online).count
            reply = "Found \(filtered.count) nearby" + (liveCount > 0 ? " (\(liveCount) online now)" : "") + " and pinned them on the map."
        } else if !places.isEmpty {
            reply = "Found \(places.count) map \(places.count == 1 ? "place" : "places") for \(q)."
        } else {
            reply = "I didn't find anything matching \"\(q)\" nearby. Try another word like grocery, food, plumber, or auto."
        }
        turns.append(HomeAssistantTurn(fromUser: false, text: reply, listings: filtered, points: pts, places: places))
        if spoken || handsFree { speaker.say(reply, lang: VoiceSettings.shared.lang) }
    }
}
