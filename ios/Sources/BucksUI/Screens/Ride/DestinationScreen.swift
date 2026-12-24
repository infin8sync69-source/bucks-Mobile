import SwiftUI
import BucksCore

/// Where to: search the built-in places and the map's address data, save favourites, or drop a pin on the map.
struct DestinationScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router

    @State private var query = ""
    @State private var picked: String?
    @State private var pickedHit: MapServices.PlaceHit?
    @State private var savedOpen = false
    @State private var onMap = false
    @State private var center: LatLng?
    @State private var hits: [MapServices.PlaceHit] = []
    @State private var searching = false
    @State private var customSheet = false
    @State private var customPin: LatLng?
    @State private var customStreet = ""
    @FocusState private var focused: Bool

    private var savedAddresses: [AddressRow] {
        session.commerce.addresses.filter {
            query.trimmingCharacters(in: .whitespaces).isEmpty ||
            $0.label.localizedCaseInsensitiveContains(query) ||
            $0.oneLine.localizedCaseInsensitiveContains(query)
        }
    }

    private var me: LatLng { session.mePos }
    /// Without a real position the distance to anywhere would be measured from the map's default centre, so the booking waits for one.
    private var noFix: Bool { session.dispatch.enabled && !session.hereKnown }
    private var matches: [(name: String, at: LatLng)] {
        Geo.places.filter { (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) && Geo.distanceKm(me, $0.at) <= 60 }
    }

    var body: some View {
        Group { if onMap { mapPicker } else { search } }
            .bucksBackground()
            .navigationBarBackButtonHidden(true)
            .bucksHideNavigationBar()
            .task(id: query) { await runSearch() }
            .task { if session.cloud && !session.commerce.addressesLoaded { session.commerce.loadAddresses() } }
            .sheet(isPresented: $customSheet) {
                FullLocalAddressSheet(prefillStreet: customStreet, pin: customPin ?? me) { full in
                    customSheet = false
                    session.chooseDestPlace(full, at: customPin ?? me)
                    router.push(.chooseRide)
                }
            }
    }

    // MARK: search

    private var search: some View {
        VStack(spacing: 0) {
            BucksTopBar(onBack: { router.pop() })
            fields
            if noFix { LocationNotice().padding(.horizontal, Gutter).padding(.vertical, 10) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { results }.padding(.horizontal, Gutter)
            }.scrollDismissesKeyboard(.interactively)
            mapPill
            DarkButton("Confirm", enabled: (picked != nil || pickedHit != nil) && !noFix, action: confirm)
                .padding(.horizontal, Gutter).padding(.bottom, Gutter)
        }
    }

    private var fields: some View {
        VStack(spacing: 0) {
            // The pick-up is where the phone is now, named from the map when it can be, never the area in the profile.
            HStack(spacing: 12) {
                Circle().fill(BucksColor.good).frame(width: 8, height: 8)
                Text(noFix ? "Waiting for your location" : session.hereLabel.map { "Current location · \($0)" } ?? "Current location")
                    .bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "location.fill").font(.system(size: 14)).foregroundStyle(BucksColor.onSurface)
                    .accessibilityLabel(noFix ? "Location not found yet" : "Using current location")
            }.padding(.vertical, 8)
            BucksDivider()
            HStack(spacing: 12) {
                Circle().fill(BucksColor.bad).frame(width: 8, height: 8)
                TextField("", text: $query, prompt: Text("Enter destination").foregroundStyle(BucksColor.onSurfaceVariant))
                    .font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurface).tint(BucksColor.primary)
                    .focused($focused).submitLabel(.search)
                    .onChange(of: query) { _, new in if new != picked { picked = nil; pickedHit = nil } }
            }.padding(.vertical, 8)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.surfaceContainer))
        .padding(.horizontal, Gutter)
    }

    @ViewBuilder private var results: some View {
        if !savedAddresses.isEmpty {
            sectionTitle("Saved addresses")
            ForEach(savedAddresses, id: \.self) { a in
                Button {
                    customStreet = a.oneLine
                    customPin = center ?? me
                    onMap = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "bookmark.fill").foregroundStyle(BucksColor.primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.label.isEmpty ? (a.line1.isEmpty ? a.city : a.line1) : a.label).bucks(.bodyMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                            Muted("\(a.oneLine) · Pin rough area on map", maxLines: 2)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(BucksColor.onSurfaceVariant)
                    }.padding(.vertical, 10)
                }.buttonStyle(.plain).disabled(noFix)
                BucksDivider()
            }
        }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.count >= 3 {
            Button {
                customStreet = trimmed
                customPin = center ?? me
                onMap = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "mappin.and.ellipse").foregroundStyle(BucksColor.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use \"\(trimmed)\"").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        Muted("Not on map? Pin rough area & add full address for driver")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(BucksColor.onSurfaceVariant)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.primaryContainer.opacity(0.6)))
            }.buttonStyle(.plain).disabled(noFix).padding(.top, 14)
        }
        if !hits.isEmpty || searching {
            sectionTitle("Places")
            if searching && hits.isEmpty { Muted("Searching the map…").padding(.vertical, 8) }
            ForEach(Array(hits.enumerated()), id: \.offset) { _, h in
                HitRow(hit: h, km: Geo.distanceKm(me, h.at), selected: pickedHit == h) { pickedHit = h; picked = nil }
            }
        }
        if !matches.isEmpty { sectionTitle(query.trimmingCharacters(in: .whitespaces).isEmpty ? "Frequently visited" : "Matches") }
        ForEach(matches, id: \.name) { p in placeRow(p.name, p.at, saved: session.savedPlaces.contains(p.name), pickHit: true) }
        if matches.isEmpty && hits.isEmpty && !searching && query.trimmingCharacters(in: .whitespaces).count >= 3 {
            Muted("No place with that name. Try another spelling, or pick it on the map.").padding(.vertical, 12)
        }
        Button { savedOpen.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: "bookmark.fill").font(.system(size: 16)).foregroundStyle(BucksColor.onSurface)
                Text("Saved places").bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: savedOpen ? "chevron.up" : "chevron.down").foregroundStyle(BucksColor.onSurface)
            }.padding(.vertical, 14).contentShape(Rectangle())
        }.buttonStyle(.plain)
        if savedOpen {
            if session.savedPlaces.isEmpty { Muted("Star a place to save it.").padding(.bottom, 8) }
            ForEach(session.savedPlaces, id: \.self) { name in
                if let at = Geo.place(named: name) { placeRow(name, at, saved: true, pickHit: false) }
            }
        }
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).padding(.top, 20).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func placeRow(_ name: String, _ at: LatLng, saved: Bool, pickHit: Bool) -> some View {
        PlaceRow(name: name, km: Geo.distanceKm(me, at), saved: saved, selected: picked == name,
                 onStar: { session.toggleSavedPlace(name) }) {
            picked = name; pickedHit = nil; query = name
        }
    }

    private var mapPill: some View {
        HStack(spacing: 8) {
            Button { onMap = true; focused = false } label: {
                HStack(spacing: 4) {
                    Image(systemName: "mappin.and.ellipse").font(.system(size: 14)).foregroundStyle(BucksColor.onSurfaceVariant)
                    Text("Select on map").bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                }
                .padding(.horizontal, 14).frame(minHeight: 42)
                .overlay(Capsule().stroke(BucksColor.outline, lineWidth: 1))
                .contentShape(Capsule())
            }.buttonStyle(.plain)
            Button {
                customStreet = query.trimmingCharacters(in: .whitespaces)
                customPin = center ?? me
                customSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.pencil").font(.system(size: 14)).foregroundStyle(BucksColor.primary)
                    Text("Full address").bucks(.bodySmall).foregroundStyle(BucksColor.onSurface)
                }
                .padding(.horizontal, 14).frame(minHeight: 42)
                .overlay(Capsule().stroke(BucksColor.outline, lineWidth: 1))
                .contentShape(Capsule())
            }.buttonStyle(.plain).disabled(noFix)
        }.padding(.vertical, 10)
    }

    private func confirm() {
        if let h = pickedHit { session.chooseDestPlace(h.name, at: h.at); router.push(.chooseRide) }
        else if let p = picked { session.chooseDest(p); router.push(.chooseRide) }
    }

    /// Anywhere in the map's address data, nearest first; the built-in list stays for quick picks.
    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.count < 3 || query == picked { hits = []; searching = false; return }
        try? await Task.sleep(nanoseconds: 350_000_000)
        if Task.isCancelled { return }
        searching = true
        let found = await MapServices.search(query, near: me)
        if Task.isCancelled { return }
        hits = found; searching = false
    }

    // MARK: map picker

    private var mapPicker: some View {
        ZStack {
            BucksMap(pins: [MapPin(id: "me", at: me, title: "You", tint: BucksColor.accent, isMe: true)], zoomMeters: 3000, onCenterChange: { center = $0 })
                .ignoresSafeArea(edges: .bottom)
            Image(systemName: "mappin").font(.system(size: 44)).foregroundStyle(BucksColor.primary)
                .padding(.bottom, 36).allowsHitTesting(false).accessibilityLabel("Destination")
            VStack {
                HStack {
                    Button { onMap = false } label: {
                        Image(systemName: "arrow.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                            .frame(width: 44, height: 44).background(Circle().fill(BucksColor.surface))
                    }.buttonStyle(.plain).accessibilityLabel("Back")
                    Spacer()
                }.padding(12)
                Spacer()
                VStack(alignment: .leading, spacing: 8) {
                    Muted(customStreet.isEmpty ? "Drag the map to place the pin" : "Pin rough area for \"\(customStreet)\" — then confirm full address")
                    DarkButton("Set destination here", enabled: center != nil && !noFix) {
                        guard let c = center else { return }
                        if !customStreet.isEmpty {
                            customPin = c
                            onMap = false
                            customSheet = true
                        } else {
                            session.chooseDestAt(c); picked = session.rideDest?.name; onMap = false; router.push(.chooseRide)
                        }
                    }
                    if !customStreet.isEmpty {
                        Button("Skip full address form") {
                            guard let c = center else { return }
                            let label = customStreet; customStreet = ""
                            session.chooseDestPlace(label, at: c); onMap = false; router.push(.chooseRide)
                        }
                        .buttonStyle(.plain).font(.bucks(.labelMedium)).foregroundStyle(BucksColor.primary).frame(maxWidth: .infinity)
                    }
                }.padding(Gutter).frame(maxWidth: .infinity).background(BucksColor.surface.ignoresSafeArea(edges: .bottom))
            }
        }
    }
}

private struct PlaceRow: View {
    let name: String; let km: Double; let saved: Bool; let selected: Bool
    let onStar: () -> Void; let onTap: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onTap) {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin").font(.system(size: 18)).foregroundStyle(BucksColor.primary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name.components(separatedBy: ",")[0]).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface)
                            Muted("\(name) · \(String(format: "%.1f", km)) km away", maxLines: 1)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button(action: onStar) {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark").foregroundStyle(saved ? BucksColor.onSurface : BucksColor.onSurfaceVariant).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(saved ? "Unsave" : "Save place")
            }
            .padding(.vertical, 10).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(selected ? BucksColor.primaryContainer : .clear))
            BucksDivider()
        }
    }
}

/// Captures a complete local address + landmark for locations missing from map/search results.
/// Uses the user's rough GPS pin for km-driven pricing while giving the local driver exact directions.
struct FullLocalAddressSheet: View {
    var prefillStreet: String = ""
    let pin: LatLng
    var onConfirm: (String) -> Void

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var house = ""
    @State private var street = ""
    @State private var landmark = ""
    @State private var area = ""
    @State private var pincode = ""
    @State private var phone = ""
    @State private var label = "Home"
    @State private var saveForLater = false

    private var formatted: String {
        let parts = [
            house.trimmingCharacters(in: .whitespacesAndNewlines),
            street.trimmingCharacters(in: .whitespacesAndNewlines),
            landmark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "Near \(landmark.trimmingCharacters(in: .whitespacesAndNewlines))",
            area.trimmingCharacters(in: .whitespacesAndNewlines),
            pincode.trimmingCharacters(in: .whitespacesAndNewlines)
        ].filter { !$0.isEmpty }
        return String(parts.joined(separator: ", ").prefix(250))
    }

    private var valid: Bool {
        !house.trimmingCharacters(in: .whitespaces).isEmpty ||
        !street.trimmingCharacters(in: .whitespaces).isEmpty ||
        !landmark.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Full local address").bucks(.headlineSmall).foregroundStyle(BucksColor.onSurface)
                    Muted("Many local roads aren't on maps. Your driver gets this exact address & landmark, while pricing uses the pinned distance.")
                        .padding(.top, 4).padding(.bottom, 14)

                    HStack(spacing: 8) {
                        Image(systemName: "mappin.circle.fill").foregroundStyle(BucksColor.primary)
                        Text(String(format: "Pinned near %.4f, %.4f", pin.lat, pin.lng))
                            .bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BucksColor.surfaceContainer))
                    .padding(.bottom, 14)

                    BucksField($house, label: "House / flat / shop / building no.", placeholder: "e.g. #14, 2nd floor, Lakshmi Nilaya")
                    BucksField($street, label: "Street / lane / estate / village", placeholder: "e.g. 3rd Cross, Temple Road")
                    BucksField($landmark, label: "Landmark (helps local drivers)", placeholder: "e.g. Opposite Govt School / near bus stop")
                    BucksField($area, label: "Town / locality", placeholder: "e.g. Pollibetta, Virajpet")
                    BucksField(Binding(get: { pincode }, set: { pincode = String($0.filter(\.isNumber).prefix(6)) }), label: "Pincode (optional)", placeholder: "571215", keyboard: .number)
                    if session.cloud && session.me != nil {
                        Toggle("Save to my address book for future rides & orders", isOn: $saveForLater)
                            .font(.bucks(.bodySmall)).tint(BucksColor.primary).padding(.top, 6)
                        if saveForLater {
                            BucksField($label, label: "Label", placeholder: "Home / Work / Shop")
                            BucksField(Binding(get: { phone }, set: { phone = String($0.filter(\.isNumber).prefix(10)) }), label: "10-digit mobile for this address", placeholder: "9876543210", keyboard: .phone)
                        }
                    }

                    DarkButton("Use this address", enabled: valid) {
                        if saveForLater && session.cloud && session.me != nil {
                            let cleanPhone = phone.filter(\.isNumber)
                            let cleanPin = pincode.filter(\.isNumber)
                            if cleanPhone.count == 10 && cleanPin.count == 6 {
                                let row = AddressRow(
                                    label: label.trimmingCharacters(in: .whitespaces).isEmpty ? "Saved" : label.trimmingCharacters(in: .whitespaces),
                                    name: session.me?.name ?? "Me",
                                    phone: cleanPhone,
                                    line1: house.trimmingCharacters(in: .whitespaces),
                                    line2: [street, landmark.isEmpty ? "" : "Near \(landmark)"].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", "),
                                    city: area.trimmingCharacters(in: .whitespaces).isEmpty ? (session.me?.area ?? "Local") : area.trimmingCharacters(in: .whitespaces),
                                    state: "Karnataka",
                                    pincode: cleanPin,
                                    isDefault: session.commerce.addresses.isEmpty
                                )
                                session.commerce.saveAddress(row)
                            }
                        }
                        onConfirm(formatted)
                    }.padding(.top, 16)
                }
                .padding(Gutter)
            }
            .bucksBackground()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear {
                if street.isEmpty && !prefillStreet.isEmpty { street = prefillStreet }
                if area.isEmpty, let a = session.me?.area, !a.isEmpty { area = a }
                if phone.isEmpty, let p = session.me?.phone { phone = String(p.filter(\.isNumber).suffix(10)) }
            }
        }
    }
}

struct HitRow: View {
    let hit: MapServices.PlaceHit; let km: Double; let selected: Bool; let onTap: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            Button(action: onTap) {
                HStack(spacing: 10) {
                    Image(systemName: "mappin").font(.system(size: 18)).foregroundStyle(BucksColor.primary).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hit.name).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                        Muted([hit.detail, kmAway(km)].filter { !$0.isEmpty }.joined(separator: " · "), maxLines: 1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 10).padding(.horizontal, 4).contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(selected ? BucksColor.primaryContainer : .clear))
            }.buttonStyle(.plain)
            BucksDivider()
        }
    }
}

/// Captures a complete local address + landmark for locations missing from map/search results.
/// Uses the user's rough GPS pin for km-driven pricing while giving the local driver exact directions.
struct FullLocalAddressSheet: View {
    var prefillStreet: String = ""
    let pin: LatLng
    var onConfirm: (String) -> Void

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var house = ""
    @State private var street = ""
    @State private var landmark = ""
    @State private var area = ""
    @State private var pincode = ""
    @State private var phone = ""
    @State private var label = "Home"
    @State private var saveForLater = false

    private var formatted: String {
        let parts = [
            house.trimmingCharacters(in: .whitespacesAndNewlines),
            street.trimmingCharacters(in: .whitespacesAndNewlines),
            landmark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "Near \(landmark.trimmingCharacters(in: .whitespacesAndNewlines))",
            area.trimmingCharacters(in: .whitespacesAndNewlines),
            pincode.trimmingCharacters(in: .whitespacesAndNewlines)
        ].filter { !$0.isEmpty }
        return String(parts.joined(separator: ", ").prefix(250))
    }

    private var valid: Bool {
        !house.trimmingCharacters(in: .whitespaces).isEmpty ||
        !street.trimmingCharacters(in: .whitespaces).isEmpty ||
        !landmark.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Full local address").bucks(.headlineSmall).foregroundStyle(BucksColor.onSurface)
                    Muted("Many local roads aren't on maps. Your driver gets this exact address & landmark, while pricing uses the pinned distance.")
                        .padding(.top, 4).padding(.bottom, 14)

                    HStack(spacing: 8) {
                        Image(systemName: "mappin.circle.fill").foregroundStyle(BucksColor.primary)
                        Text(String(format: "Pinned near %.4f, %.4f", pin.lat, pin.lng))
                            .bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BucksColor.surfaceContainer))
                    .padding(.bottom, 14)

                    BucksField($house, label: "House / flat / shop / building no.", placeholder: "e.g. #14, 2nd floor, Lakshmi Nilaya")
                    BucksField($street, label: "Street / lane / estate / village", placeholder: "e.g. 3rd Cross, Temple Road")
                    BucksField($landmark, label: "Landmark (helps local drivers)", placeholder: "e.g. Opposite Govt School / near bus stop")
                    BucksField($area, label: "Town / locality", placeholder: "e.g. Pollibetta, Virajpet")
                    BucksField(Binding(get: { pincode }, set: { pincode = String($0.filter(\.isNumber).prefix(6)) }), label: "Pincode (optional)", placeholder: "571215", keyboard: .number)
                    if session.cloud && session.me != nil {
                        Toggle("Save to my address book for future rides & orders", isOn: $saveForLater)
                            .font(.bucks(.bodySmall)).tint(BucksColor.primary).padding(.top, 6)
                        if saveForLater {
                            BucksField($label, label: "Label", placeholder: "Home / Work / Shop")
                            BucksField(Binding(get: { phone }, set: { phone = String($0.filter(\.isNumber).prefix(10)) }), label: "10-digit mobile for this address", placeholder: "9876543210", keyboard: .phone)
                        }
                    }

                    DarkButton("Use this address", enabled: valid) {
                        if saveForLater && session.cloud && session.me != nil {
                            let cleanPhone = phone.filter(\.isNumber)
                            let cleanPin = pincode.filter(\.isNumber)
                            if cleanPhone.count == 10 && cleanPin.count == 6 {
                                let row = AddressRow(
                                    label: label.trimmingCharacters(in: .whitespaces).isEmpty ? "Saved" : label.trimmingCharacters(in: .whitespaces),
                                    name: session.me?.name ?? "Me",
                                    phone: cleanPhone,
                                    line1: house.trimmingCharacters(in: .whitespaces),
                                    line2: [street, landmark.isEmpty ? "" : "Near \(landmark)"].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", "),
                                    city: area.trimmingCharacters(in: .whitespaces).isEmpty ? (session.me?.area ?? "Local") : area.trimmingCharacters(in: .whitespaces),
                                    state: "Karnataka",
                                    pincode: cleanPin,
                                    isDefault: session.commerce.addresses.isEmpty
                                )
                                session.commerce.saveAddress(row)
                            }
                        }
                        onConfirm(formatted)
                    }.padding(.top, 16)
                }
                .padding(Gutter)
            }
            .bucksBackground()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear {
                if street.isEmpty && !prefillStreet.isEmpty { street = prefillStreet }
                if area.isEmpty, let a = session.me?.area, !a.isEmpty { area = a }
                if phone.isEmpty, let p = session.me?.phone { phone = String(p.filter(\.isNumber).suffix(10)) }
            }
        }
    }
}
