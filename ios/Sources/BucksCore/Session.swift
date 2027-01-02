import Foundation
import Observation

/// Phone sign-in. The iOS app implements this on FirebaseAuth (ios/App/FirebasePhoneAuth.swift); the rest of the app only sees this.
public enum PhoneSendResult: Sendable { case codeSent, signedIn }
public protocol PhoneSignIn: IdentityProvider {
    /// Sends an SMS code to `phone` (10 digits, India). Some devices verify instantly, which returns `.signedIn` without a code.
    func sendCode(phone: String, resend: Bool) async throws -> PhoneSendResult
    func verify(code: String) async throws
    func signOut() throws
    /// Removes the Firebase account. Firebase may ask for a fresh sign-in first. Nothing on Supabase goes with it: call
    /// `Backend.deleteMyAccount()` first, while this user can still sign the request.
    func deleteAccount() async throws
    /// Firebase project this build talks to (shown on the code screen of test builds).
    var projectName: String? { get }
}

/// The person on this phone, saved locally (the server profile is the source of truth; this lets a relaunch sign in without asking again).
public struct StoredUser: Codable, Hashable, Sendable {
    public var name: String
    public var area: String
    public var bio: String
    public var phone: String
    public var gender: String
    public var interests: [String]
    public init(name: String = "", area: String = "", bio: String = "", phone: String = "", gender: String = "", interests: [String] = []) {
        self.name = name; self.area = area; self.bio = bio; self.phone = phone; self.gender = gender; self.interests = interests
    }
}

/// A money-moving step the person confirms before it runs (Confirm.kt's PendingAction): the ride booking sheet.
public struct PendingBooking: Identifiable {
    public let id = UUID()
    public var title: String
    public var summary: String
    public var amount: Int
    public var run: @MainActor () -> Void
}

/// App-wide state: sign-in, the profile, where I am, the ride being planned, and the dispatch engine (the BucksViewModel + Social of Android).
@MainActor @Observable
public final class AppSession: DispatchHost {
    public enum Phase: Equatable { case launching, signedOut, needsProfile, ready }

    // MARK: sign-in and profile
    public private(set) var phase: Phase = .launching
    public var me: ProfileRow?
    public private(set) var user: StoredUser?
    /// The number being verified (10 digits).
    public var tempPhone = ""
    /// What the phone sign-in is doing right now, shown under the code box so a tester can report it.
    public var otpStatus = ""
    /// True while a code is being requested. Firebase's app check can take several seconds (and may open the reCAPTCHA page); a second
    /// request meanwhile would text a second code and replace the first, so the first code would no longer work.
    public private(set) var sendingOtp = false
    public var names: [String: String] = [:]
    /// Profile picture URLs cached for loaded profiles (nil means no picture).
    public var photos: [String: String?] = [:]
    /// Server-configured fare parameters (fare_base, fare_<kind>_per_km); empty until fetched or when offline.
    public private(set) var fareConfig: [String: Double] = [:]
    /// True when I'm signed in but the server has no date of birth for me yet: the app asks for it before anything else.
    public private(set) var needsBirthDate = false
    /// Under 18 with no guardian consent yet: the guardian step comes before anything else (Safety.pendingStep on Android).
    public private(set) var needsGuardian = false
    /// My age band from the server (CHILD, TEEN, ADULT or UNKNOWN); nil until read. Explore shows "People you may know" to adults only.
    public private(set) var ageBand: String?
    /// The Terms version I still have to accept (new on iOS, or changed since I accepted): TermsScreen comes before anything else.
    public private(set) var termsNeeded: String?
    /// Set on this phone once a date of birth below the sign-up age was entered; the app stays closed to it (as on Android).
    public private(set) var ageBlocked = UserDefaults.standard.bool(forKey: "ageBlocked")
    /// What the report sheet is open for; nil while it is closed. Any screen sets it to offer "Report".
    public var reportTarget: ReportTarget?
    /// What the Bucks share drawer is open for (social wave 1); nil while it is closed.
    public var shareTarget: ShareTarget?
    public private(set) var reporting = false
    /// Cloud features need Supabase and Firebase configured.
    public var cloud: Bool { Backend.shared.enabled }
    public var firebaseProject: String? { auth?.projectName }
    /// True strictly when I'm actively online as a vehicle driver or a live BUSINESS / SKILL listing (gating Home's floating OnlineFab).
    public var providerOnline: Bool {
        dispatch.online || listings.listings.contains { $0.status == "LIVE" && $0.online && ($0.kind == "BUSINESS" || $0.kind == "SKILL") }
    }
    /// True when I have an eligible offline vehicle or live BUSINESS / SKILL listing to switch online inside the Home sheet.
    public var canGoOnline: Bool {
        !providerOnline && (dispatch.vehicles.contains { $0.status == "ACTIVE" } || listings.listings.contains { $0.status == "LIVE" && ($0.kind == "BUSINESS" || $0.kind == "SKILL") })
    }

    // MARK: where I am
    public private(set) var here: LatLng = Geo.center
    /// True once a real fix has set `here`; until then it is only the map's default centre and must not be sent as my position.
    public private(set) var hereKnown = false
    public private(set) var hereLabel: String?
    public private(set) var herePincode: String?
    public private(set) var hereAccuracyM: Double?
    public private(set) var mockLocation = false
    public private(set) var locationGranted = false
    /// Set for an App Store or Play reviewer's number: the app stands at the demo world instead of the phone's GPS (ReviewAnchor).
    public private(set) var reviewAnchor: ReviewAnchor?
    /// Unified Bucks Pro status & 100 free starter orders quota (`my_pro_status`).
    public private(set) var proStatus: ProStatusRow?
    public var proAccess: ProAccess { resolveProAccess(proStatus) }
    public var mePos: LatLng { here }

    // MARK: ride planning
    public var rideDest: Place?
    /// The pick-up the customer moved the pin to or searched; nil means "where I am".
    public private(set) var ridePickup: Place?
    public var rideKind: VehicleKind = .auto
    public private(set) var savedPlaces: [String] = []
    public var pending: PendingBooking?
    /// Taken today by this phone's driver (fares collected); in memory only, like Android.
    public private(set) var earningsToday = 0

    // MARK: engines
    @ObservationIgnored public private(set) lazy var dispatch: Dispatch = Dispatch(host: self, onRideClosed: { [weak self] msg in self?.toast(msg) })
    // One state holder per area, like the Android ViewModel's social / discover / commerce / myListings / jobs / services.
    @ObservationIgnored public private(set) lazy var social: SocialStore = SocialStore(session: self)
    @ObservationIgnored public private(set) lazy var feed: FeedStore = FeedStore(session: self)
    @ObservationIgnored public private(set) lazy var chat: ChatStore = ChatStore(session: self)
    @ObservationIgnored public private(set) lazy var discover: DiscoverStore = DiscoverStore(session: self)
    @ObservationIgnored public private(set) lazy var services: ServicesStore = ServicesStore(session: self)
    @ObservationIgnored public private(set) lazy var commerce: CommerceStore = CommerceStore(session: self)
    @ObservationIgnored public private(set) lazy var listings: ListingsStore = ListingsStore(session: self)
    @ObservationIgnored public private(set) lazy var jobs: JobsStore = JobsStore(session: self)
    @ObservationIgnored public let location = LocationService()
    @ObservationIgnored public private(set) var auth: PhoneSignIn?
    @ObservationIgnored public var toastHandler: (String) -> Void = { _ in }
    @ObservationIgnored private var lastFixAt: Date?
    @ObservationIgnored private var labelledAt: LatLng?
    @ObservationIgnored private var lastPush = Date.distantPast
    @ObservationIgnored private let defaults = UserDefaults.standard

    public init() {
        location.onFix = { [weak self] f in self?.onLocation(f.at, mocked: f.mocked) }
        location.onAuthorizationChange = { [weak self] in self?.locationGranted = self?.location.hasPermission ?? false }
        locationGranted = location.hasPermission
        savedPlaces = defaults.stringArray(forKey: "savedPlaces") ?? []
        if let d = defaults.data(forKey: "storedUser"), let u = try? JSONDecoder().decode(StoredUser.self, from: d) { user = u }
    }

    public func toast(_ message: String) { toastHandler(message) }

    /// Wire the real services in. Call once at launch, then `start()`.
    public func configure(_ config: BackendConfig, auth: PhoneSignIn?) {
        self.auth = auth
        Backend.shared.configure(config, identity: auth)
    }

    /// Decides the first screen: signed in on a previous launch → restore; otherwise the welcome/login flow.
    public func start() {
        location.startUpdates()   // the permission prompt comes after sign-in, with an explanation (MainStack)
        guard cloud, auth?.uid != nil else { phase = .signedOut; return }
        Task { await signedIn(name: user?.name ?? "", phone: user?.phone ?? "") }
    }

    // MARK: phone sign-in

    public func sendOtp(resend: Bool = false) async {
        guard let auth else { otpStatus = "Sign-in isn't set up in this build."; return }
        guard !sendingOtp else { return }
        sendingOtp = true
        defer { sendingOtp = false }
        otpStatus = "Asking Firebase to send the code…"
        do {
            switch try await auth.sendCode(phone: tempPhone, resend: resend) {
            case .codeSent: otpStatus = "Code sent. Enter it below."; toast("Code sent to +91 \(tempPhone)")
            case .signedIn: otpStatus = "Signed in"; await phoneVerified()
            }
        } catch { otpStatus = "Couldn't send the code. \(error.localizedDescription)" }
    }
    /// Returns whether the code was accepted.
    public func verifyOtp(_ code: String) async -> Bool {
        guard let auth else { toast("Sign-in isn't set up in this build."); return false }
        otpStatus = "Checking the code…"
        do { try await auth.verify(code: code); otpStatus = "Signed in"; await phoneVerified(); return true }
        catch { otpStatus = error.localizedDescription; return false }
    }
    private func phoneVerified() async {
        var u = user ?? StoredUser(); u.phone = tempPhone.isEmpty ? u.phone : tempPhone; save(u)
        dispatch.startDriversFeed()
        await signedIn(name: u.name, phone: u.phone)
    }

    /// Right after the first sign-in the Supabase role claim may still be on its way: try again before giving up.
    private func signedIn(name: String, phone: String) async {
        var tries = 0
        while true {
            do {
                let p = try await Backend.shared.ensureProfile(name: name, phone: phone.isEmpty ? nil : phone)
                me = p; names[p.id] = p.name; photos[p.id] = p.photoUrl
                // Before the first screen loads, so a reviewer's Home opens at the demo world.
                if let a = try? await Backend.shared.reviewAnchor() { useReviewAnchor(a) }
                // A returning person on a new phone already has a name and area on the server.
                if user == nil || (user?.name.isEmpty ?? true), !p.name.isEmpty { var u = user ?? StoredUser(phone: phone); u.name = p.name; u.area = p.area; u.bio = p.bio; save(u) }
                phase = (p.name.isEmpty && (user?.name.isEmpty ?? true)) ? .needsProfile : .ready
                dispatch.startDriversFeed(); dispatch.resume(); social.signedIn(); registerPushIfSignedIn()
                // A failed read asks again at the next launch rather than locking someone out on a bad connection.
                if let s = try? await Backend.shared.mySafety() { needsBirthDate = !s.birthDateSet; needsGuardian = s.guardianConsent == false; ageBand = s.ageBand }
                if let t = try? await Backend.shared.termsStatus(), t.needed { termsNeeded = t.current }
                Task { await refreshProStatus() }
                return
            } catch is CancellationError { return } catch {
                tries += 1
                if tries >= 3 { toast(friendlyError(error)); if phase == .launching { phase = .signedOut }; return }
                try? await Task.sleep(nanoseconds: UInt64(2_000_000_000 * tries))
            }
        }
    }
    /// After the three-step profile setup (or an edit). `home` null leaves the saved home point alone; it is never guessed from the map's default centre.
    /// Answers true once the server has it. An edit that fails puts the phone's copy back, so the screen never shows words the server didn't get.
    @discardableResult
    public func createProfile(name: String, area: String, bio: String, gender: String = "", interests: [String] = [], home: LatLng? = nil) async -> Bool {
        let before = user, editing = me != nil
        var u = user ?? StoredUser(phone: tempPhone); u.name = name; u.area = area; u.bio = bio; u.gender = gender; u.interests = interests; save(u)
        do {
            let p: ProfileRow
            if let m = me { p = m } else { p = try await Backend.shared.ensureProfile(name: name, phone: u.phone.isEmpty ? nil : u.phone) }
            try await Backend.shared.updateProfile(id: p.id, name: name, bio: bio, area: area, home: home)
            var q = p; q.name = name; q.area = area; q.bio = bio; me = q; names[q.id] = name; photos[q.id] = q.photoUrl
            // Gender is private (profile_private, profile_details.sql) and saved quietly: a database without the column keeps it on the phone.
            if let code = ["Woman": "WOMAN", "Man": "MAN", "Non-binary": "NON_BINARY", "Prefer not to say": "UNSAID"][gender] {
                try? await Backend.shared.setGender(id: p.id, code: code)
            }
            toast("Welcome to Bucks, \(name.components(separatedBy: " ")[0])")
            phase = .ready
            return true
        } catch {
            if editing, let before { save(before) }
            toast(friendlyError(error))
            return false
        }
    }
    /// Stores this phone's push token against my profile (no-op without Firebase Messaging or when signed out). Runs once the profile is loaded, which covers launch and a fresh sign-in.
    public func registerPushIfSignedIn() { Push.shared.registerIfSignedIn() }
    private func save(_ u: StoredUser) { user = u; if let d = try? JSONEncoder().encode(u) { defaults.set(d, forKey: "storedUser") } }

    /// Saves my date of birth (yyyy-MM-dd). Returns nil when it is saved, or the sentence to show. Below the sign-up age the phone is
    /// marked and the account signed out.
    /// Records a parent's or guardian's consent; answers an error message, or nil once saved.
    /// "I agree" on TermsScreen; answers an error message, or nil once saved.
    public func acceptTerms() async -> String? {
        guard let v = termsNeeded else { return nil }
        do { try await Backend.shared.recordTerms(v); termsNeeded = nil; return nil }
        catch { return friendlyError(error) }
    }
    public func recordGuardianConsent(name: String, phone: String, relation: String) async -> String? {
        do { try await Backend.shared.recordGuardianConsent(name: name, phone: phone, relation: relation); needsGuardian = false; return nil }
        catch { return friendlyError(error) }
    }

    public func setBirthDate(_ isoDate: String) async -> String? {
        do { let band = try await Backend.shared.setBirthDate(isoDate); needsBirthDate = false; ageBand = band; needsGuardian = band == "TEEN" || band == "CHILD"; return nil }
        catch {
            if errorCode(error) == "BK_NOT_ELIGIBLE" || friendlyError(error).lowercased().contains("not eligible") {
                defaults.set(true, forKey: "ageBlocked"); ageBlocked = true
                await logout(); return nil
            }
            return friendlyError(error)
        }
    }

    /// Sends a report; with `alsoBlock` the person is blocked too. True once the server has it (the sheet closes then).
    public func sendReport(_ t: ReportTarget, reason: ReportReason, detail: String, alsoBlock: Bool) async -> Bool {
        guard !reporting else { return false }
        reporting = true; defer { reporting = false }
        do {
            let rid = try await Backend.shared.reportContent(kind: t.kind, target: t.targetId, reason: reason.rawValue, detail: detail)
            if t.kind == "MESSAGE" { await E2ee.shared.attachToReport(reportId: rid, messageId: t.targetId) }   // encrypted chats: the text this phone read
            if alsoBlock, let o = t.ownerId, o != me?.id { social.block(o) }
            toast("Thanks. Bucks staff will review this report.")
            return true
        } catch { toast(friendlyError(error)); return false }
    }

    /// Takes presence off and drops the login while the Firebase user can still sign those requests.
    public func logout() async {
        if dispatch.online { await setOnline(false) }
        await Push.shared.unregister()
        let off = dispatch.signedOut()
        clearLocalState()
        if let off { _ = await withTimeoutOrNil(4) { await off.value } }
        try? auth?.signOut()
        phase = .signedOut
    }
    /// Server first, while the Firebase user still exists to sign the request: presence, open tasks, phone, UPI link and profile
    /// (delete_my_account). Only then the Firebase user; if the server part failed, keep it so deleting again works.
    public func deleteAccount() async {
        if dispatch.online { await setOnline(false) }
        dispatch.signedOut()
        // Private documents (listing and vehicle papers) live only in my storage folder; remove them before the rows go.
        if cloud, let meId = me?.id { _ = try? await Backend.shared.deleteMyDocFiles(me: meId) }
        do { try await Backend.shared.deleteMyAccount() } catch {
            toast("Couldn't remove your account from the server. Sign in again and delete it once more."); try? auth?.signOut(); clearLocalState(); phase = .signedOut; return
        }
        clearLocalState(); Identity.deleteKey()
        do { try await auth?.deleteAccount(); toast("Your account and data were deleted.") }
        catch { try? auth?.signOut(); toast("Your profile, listings, posts and messages were removed, but your sign-in couldn't be. Sign in again and delete the account once more.") }
        phase = .signedOut
    }
    public func refreshProStatus() async {
        guard cloud, auth?.uid != nil else { return }
        if let st = try? await Backend.shared.myProStatus() { proStatus = st }
    }

    private func clearLocalState() {
        // Cart, orders, search results, listings, jobs, chats and the feed belong to the person who signed out, not the next account on this phone.
        commerce.signedOut(); discover.signedOut(); listings.signedOut(); services.signedOut(); jobs.signedOut(); social.signedOut(); chat.signedOut(); feed.clear()
        me = nil; user = nil; names = [:]; photos = [:]; fareConfig = [:]; reviewAnchor = nil; proStatus = nil; needsBirthDate = false; needsGuardian = false; ageBand = nil; termsNeeded = nil; shareTarget = nil; reportTarget = nil; tempPhone = ""; otpStatus = ""; rideDest = nil; ridePickup = nil; pending = nil; earningsToday = 0
        defaults.removeObject(forKey: "storedUser")
        Task { await MediaCache.clear() }   // signed links and kept pictures (private chat and post media) go with the account
    }

    // MARK: location

    public func onLocation(_ fix: LatLng, mocked fixMocked: Bool, accuracyM: Double? = nil) {
        // A reviewer's account stays at its review position whatever the GPS says.
        let p = reviewAnchor?.at ?? fix, mocked = reviewAnchor == nil ? fixMocked : false
        let wasMocked = mockLocation
        here = p; hereKnown = true; lastFixAt = Date(); mockLocation = mocked; locationGranted = true
        if let accuracyM { hereAccuracyM = accuracyM }
        if mocked && !wasMocked { toast("A fake-location app is on. Turn it off to book or take rides.") }
        dispatch.driverMoved(p)
        // A driver on duty streams the position to the server at most every 5 s (it moves the car on the rider's screen and keeps presence fresh).
        if dispatch.online, Date().timeIntervalSince(lastPush) >= 5 { lastPush = Date(); Task { try? await Backend.shared.updateLocation(p) } }
        // Name the pick-up point & fetch its 6-digit pincode, again only after moving ~250 m.
        if labelledAt.map({ Geo.distanceKm($0, p) > 0.25 }) ?? true {
            labelledAt = p; hereLabel = nil; herePincode = nil
            Task {
                let l = await MapServices.label(at: p)
                let addr = await MapServices.reverseAddress(at: p)
                let bestLabel = l ?? [addr?.line1, addr?.city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                let pin = addr?.pincode.count == 6 ? addr?.pincode : nil
                if labelledAt == p {
                    if !bestLabel.isEmpty { hereLabel = bestLabel }
                    herePincode = pin
                }
            }
        }
    }
    /// A fix taken now, for booking. False when there is none (no permission, location switched off, no answer in time); a fix under 90 s old still counts.
    public func refreshLocation() async -> Bool {
        if let a = reviewAnchor { onLocation(a.at, mocked: false); return true }
        if let f = await location.fresh() { onLocation(f.at, mocked: f.mocked, accuracyM: f.accuracyM); return true }
        return hereKnown && (lastFixAt.map { Date().timeIntervalSince($0) < 90 } ?? false)
    }

    /// Puts a reviewer's account at its review position at once (no GPS fix or permission needed) and names it.
    func useReviewAnchor(_ a: ReviewAnchor) {
        reviewAnchor = a
        // With a name from the server there is no map lookup to make.
        if !a.label.isEmpty { labelledAt = a.at }
        onLocation(a.at, mocked: false)
        if !a.label.isEmpty { hereLabel = a.label }
    }

    // MARK: going online

    /// Goes online with one of my checked vehicles (matched by `plate`, else the first ACTIVE one).
    @discardableResult
    public func setOnline(_ on: Bool, plate: String? = nil) async -> Bool {
        if on && mockLocation { toast("Turn off the fake-location app to go online."); return false }
        if on { location.requestPermission(); _ = await RingAlert.requestPermission() }
        let ok = await dispatch.setOnline(on, plate: plate)
        location.setDriverMode(ok ? on : false)
        if ok && on { toast("Online. Nearby requests will ring you.") } else if ok { toast("Offline") }
        return ok
    }

    // MARK: ride planning

    /// Fetches server-configured base and per-km fares (matching Android ChooseRideScreen).
    public func refreshFareConfig() async {
        var next: [String: Double] = [:]
        for key in ["fare_base", "fare_bike_per_km", "fare_auto_per_km", "fare_cab_per_km"] {
            if let v = (try? await Backend.shared.settingValue(key)) ?? nil { next[key] = v }
        }
        if !next.isEmpty { fareConfig = next }
    }

    public func perKm(_ k: VehicleKind) -> Int {
        Int((fareConfig["fare_\(k.rawValue.lowercased())_per_km"] ?? Double(k.farePerKm)).rounded())
    }

    /// Same fare formula as Android: per-km rate plus the server base (₹20 fallback).
    public func fare(_ k: VehicleKind, km: Double) -> Int {
        let base = fareConfig["fare_base"] ?? 20.0
        let rate = fareConfig["fare_\(k.rawValue.lowercased())_per_km"] ?? Double(k.farePerKm)
        return Int((rate * ((km * 10).rounded() / 10) + base).rounded())
    }
    public func onlineCount(_ k: VehicleKind) -> Int { dispatch.ring(from: pickupAt, kind: k).count }

    public func startRide() { rideDest = nil; ridePickup = nil; pending = nil }
    /// Where the rider will be picked up: the point the customer chose, else where they are.
    public var pickupAt: LatLng { ridePickup?.at ?? mePos }
    public func setPickup(_ name: String, at p: LatLng) { ridePickup = Place(name: name, km: 0, at: p) }
    public func resetPickup() { ridePickup = nil }
    /// One of the built-in places.
    public func chooseDest(_ name: String) { if let at = Geo.place(named: name) { chooseDestPlace(name, at: at) } }
    public func chooseDestPlace(_ name: String, at: LatLng) { rideDest = Place(name: name, km: Geo.round1(Geo.distanceKm(mePos, at)), at: at) }
    /// A point dropped on the map: named from the map's address data once it answers ("Pinned location" until then).
    public func chooseDestAt(_ p: LatLng) {
        chooseDestPlace("Pinned location", at: p)
        Task { if let l = await MapServices.label(at: p), var d = rideDest, d.at == p { d.name = l; rideDest = d } }
    }
    /// The road distance replaces the straight-line one once the route arrives.
    public func setDestKm(_ km: Double) { if km > 0, var d = rideDest, d.km != km { d.km = km; rideDest = d } }
    public func setRideKind(_ k: VehicleKind) { if k.carriesPassengers && k != rideKind { rideKind = k; dispatch.clearPicks() } }
    public func toggleSavedPlace(_ name: String) {
        if let i = savedPlaces.firstIndex(of: name) { savedPlaces.remove(at: i) } else { savedPlaces.append(name) }
        defaults.set(savedPlaces, forKey: "savedPlaces")
    }

    /// Why this trip can't be booked (a fake-location app is on, or the distance is outside what the server takes); nil when it can.
    public func bookingProblem(_ d: Place) -> String? {
        if mockLocation { return "A fake-location app is on. Turn it off to book a ride." }
        if d.km < minTripKm { return "That's too close for a ride. Pick a destination at least 200 m away." }
        if d.km > maxTripKm { return "That trip is too far for Bucks. Rides go up to \(Int(maxTripKm)) km." }
        return nil
    }
    /// Shows the booking confirmation; the person confirms, then `doRequestRide` runs.
    public func requestRide() {
        guard let d = rideDest else { return }
        if let p = bookingProblem(d) { toast(p); return }
        let kind = rideKind
        let picked = dispatch.pickedOptions.filter { $0.vehicle == kind }
        let f = picked.count == 1 ? picked[0].fare(km: d.km) : fare(kind, km: d.km)
        let n = picked.count
        let who = n == 0 ? "rings every \(kind.label.lowercased()) nearby" : "rings the \(n) you picked"
        pending = PendingBooking(title: "Book a \(kind.label.lowercased())", summary: "\(ridePickup?.name ?? hereLabel ?? "Current location") → \(d.name) · \(d.km) km · about ₹\(f), pay after the trip · \(who)", amount: f) { [weak self] in self?.doRequestRide() }
    }
    public func confirmPending(_ p: PendingBooking) { guard pending?.id == p.id else { return }; pending = nil; p.run() }
    public func cancelPending() { pending = nil }
    private func doRequestRide() {
        guard let d = rideDest else { return }
        if let p = bookingProblem(d) { toast(p); return }
        // A pick-up the rider moved on the map wins; otherwise it is where the phone is now.
        guard let from = ridePickup?.at ?? (hereKnown ? here : nil) else { toast("Turn on location so your rider can find your pick-up point."); return }
        let picked = dispatch.pickedOptions.filter { $0.vehicle == rideKind }
        let estFare = picked.count == 1 ? picked[0].fare(km: d.km) : fare(rideKind, km: d.km)
        dispatch.requestRide(kind: rideKind, from: from, fromLabel: ridePickup?.name ?? hereLabel ?? "Current location", dest: d, fare: estFare, picks: picked.map(\.pick))
    }

    /// Rider: cancel before the trip starts. [reason] is a `CancelReasons.rider` code, required once a driver has accepted (the
    /// server refuses without one then). Shows the server's answer; success returns home.
    public func cancelRide(reason: String? = nil, note: String = "") async -> Bool {
        guard let r = dispatch.ride else { return true }
        if dispatch.cancelling { return false }   // a cancel is already on its way; its own call reports the outcome
        guard [.searching, .noDriver, .matched, .arrived].contains(r.status) else { toast("This trip has already started, so it can't be cancelled here."); return false }
        if r.status == .matched || r.status == .arrived, reason == nil { toast("Choose why you're cancelling."); return false }
        if let err = await dispatch.cancelRide(reason: reason, note: note) { toast(err); return false }
        toast("Ride cancelled. Nothing to pay."); return true
    }
    /// Rider: review the driver (or skip) and clear the ride.
    public func finishRide(vote: Int?, comment: String, skip: Bool) -> Bool {
        if !skip, vote == nil || comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { toast("Choose Recommend or Not recommended, and add a line on why."); return false }
        dispatch.finishRide(vote: skip ? nil : vote, comment: comment)
        toast("Trip saved. Find it under Activity."); return true
    }

    // MARK: driver trip

    /// Cash or UPI collected. Counted once, and only from the payment step. `method` is "CASH", "UPI" or "shop".
    public func driverPaid(method: String) {
        guard let d = dispatch.driverRide, dispatch.driverPaid(method: method) else { return }
        earningsToday += d.fare
        toast(method == "shop" ? "Delivery done. ₹\(d.fare) comes from the shop." : "₹\(d.fare) received by \(payWord(method)). Added to today's earnings.")
    }
    /// The driver rates the customer; the server only counts the rider's review of the driver, so this just closes the trip.
    public func driverRateCustomer(stars: Int) { dispatch.closeTrip(); toast("Trip closed. Fare added to today's earnings.") }
}
