import SwiftUI
import BucksCore

/// The whole app: splash and sign-in while signed out, profile setup, then the main stack with the ride and driver overlays.
public struct RootView: View {
    @State private var session: AppSession
    @State private var router: Router
    @StateObject private var toasts = ToastCenter()
    @Environment(\.scenePhase) private var scenePhase

    /// `router` is only passed by the macOS preview harness, which drives the screens from a script.
    @MainActor public init(session: AppSession, router: Router? = nil) {
        _session = State(initialValue: session); _router = State(initialValue: router ?? Router())
        // Cold start for someone already signed in: the wordmark intro, once per launch.
        IntroState.pending = IntroState.pending && session.auth?.uid != nil && PushInbox.shared.pending == nil
        FirstRunStore.countLaunch()
    }
    /// Preview harness only: how far into the signed-out flow to start (0 splash, 1 phone number, 2 code).
    nonisolated(unsafe) public static var previewAuthStep = 0
    /// Preview harness only: skip the location and notification prompts (they are system alerts that would cover the screenshots).
    nonisolated(unsafe) public static var previewSkipPrompts = false
    /// Set when a profile is created; the sync suggestions show once, then it is cleared (Skip or Done).
    @AppStorage(SyncSuggestionsScreen.pendingKey) private var suggestSyncs = false

    public var body: some View {
        Group {
            if session.ageBlocked { AgeBlockedScreen() } else {
                switch session.phase {
                case .launching: LaunchingView()
                case .signedOut: AuthFlow()
                case .needsProfile: CreateProfileScreen()
                case .ready:
                    if session.termsNeeded != nil { TermsScreen() } else if session.needsBirthDate { BirthDateScreen() } else if session.needsGuardian { GuardianScreen() }
                    else if suggestSyncs { SyncSuggestionsScreen { suggestSyncs = false } } else { MainStack() }
                }
            }
        }
        // A new colour theme: every colour is looked up again when the screens are rebuilt (the open screens stay open, the router keeps them).
        .id(Prefs.shared.accent)
        .sheet(item: Binding(get: { session.reportTarget }, set: { session.reportTarget = $0 })) { t in ReportSheet(target: t) }
        // Share a post, page, product or job (social wave 1): one drawer for the whole app.
        .sheet(item: Binding(get: { session.shareTarget }, set: { session.shareTarget = $0 })) { t in ShareDrawer(target: t).environment(router) }
        .environment(session)
        .environment(router)
        .environmentObject(toasts)
        .bucksToasts(toasts)
        .preferredColorScheme(Prefs.shared.colorScheme)
        .dynamicTypeSize(Prefs.shared.dynamicTypeSize)
        .scrollDismissesKeyboard(.interactively)
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
        #endif
        .task {
            BucksFonts.register()
            session.toastHandler = { [toasts] in toasts.show($0) }
            session.start()
        }
        .onChange(of: scenePhase) { _, p in AppLife.shared.setForeground(p == .active) }
        .onChange(of: session.phase) { old, new in
            // Signed in once on this phone: after a logout, sign-in starts at the phone number, not the welcome screen.
            if new == .ready { AuthFlow.welcomed = true }
            // Signing in or out starts the next person on Home with nothing left open; a tapped notification meant for the last account is dropped.
            router.reset()
            if new == .ready, PendingReferral.shared.current != nil {
                router.push(.referrals)
            }
            if old == .ready { _ = PushInbox.shared.take() }
        }
        .onOpenURL { url in
            // A shared Bucks link (bucks.app/post/<id>, /listing/<id>, /job/<id>) opens that screen, like a tapped notification.
            if let r = CardText.route(for: url) { PushInbox.shared.open(r); return }
            if PendingReferral.shared.capture(url) != nil, session.phase == .ready {
                router.push(.referrals)
            }
        }
    }
}

struct LaunchingView: View {
    var body: some View { ZStack { BucksColor.ink.ignoresSafeArea(); BucksWordmark(color: .white, height: 48) } }
}

/// Signed out: splash → phone number → code. The splash is the welcome for a first sign-in; anyone who has signed in on this phone
/// before (after a logout, say) starts at the phone number, and can still go back to it.
struct AuthFlow: View {
    enum Step: Hashable { case intro, login, otp }
    static let welcomedKey = "authWelcomed"
    static var welcomed: Bool {
        get { UserDefaults.standard.bool(forKey: welcomedKey) }
        set { UserDefaults.standard.set(newValue, forKey: welcomedKey) }
    }
    @State private var path: [Step] = RootView.previewAuthStep > 0 ? [[], [.login], [.login, .otp]][min(RootView.previewAuthStep, 2)]
        : (AuthFlow.welcomed ? [FirstRunStore.introCardsSeen ? .login : .intro] : [])
    var body: some View {
        NavigationStack(path: $path) {
            SplashScreen { AuthFlow.welcomed = true; path.append(FirstRunStore.introCardsSeen ? .login : .intro) }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    // What Bucks is, once, before the phone number; the cards then give way to it (Back goes to the welcome screen).
                    case .intro: IntroCardsScreen { path = [.login] }
                    // Once: a second tap on "Send code" would push a second code screen, which requests a second code.
                    case .login: LoginScreen { if path.last != .otp { path.append(.otp) } }
                    case .otp: OtpScreen()
                    }
                }
        }
    }
}

/// Signed in: the five tab roots with everything pushed on top, the bottom bar, the "Bucks Pro" side menu, the ringing-request card for
/// drivers, the ride navigation and the permission prompts (Android's BucksAppUi).
struct MainStack: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var showIntro = IntroState.pending
    @State private var locDisclosure = false
    @State private var notifHelp: RingAlert.Problem?
    @State private var viewingMedia: MediaRequest?
    @State private var updateNeeded: String?
    @State private var keyboardOpen = false
    @State private var updateDismissed = false
    /// A newer version on the App Store (store builds only; TestFlight and Xcode builds have their own updates).
    @State private var storeUpdate: String?
    @State private var tourClosed = false
    /// A system permission prompt is open (location or notifications): the Home tour waits for it to close.
    @State private var systemAsking = false
    private var prompt: LaunchPrompt { LaunchPrompt.shared }

    private struct RideKey: Equatable { var id: String?; var status: RideStatus? }

    /// A driver trip in progress is full-screen, like the design (no bottom navigation).
    private var onTrip: Bool {
        guard let d = session.dispatch.driverRide, d.status != .ringing else { return false }
        return router.tab == .home && router.path.isEmpty
    }
    private var tripElsewhere: Bool {
        guard let d = session.dispatch.driverRide, d.status != .ringing else { return false }
        return !(router.tab == .home && router.path.isEmpty)
    }
    /// Android: Home, Feed, Services, For you, search and account show it; every other screen (listing profiles included) does not.
    private var showBottomBar: Bool {
        if onTrip { return false }
        guard let last = router.path.last else { return true }
        switch last { case .search, .account: return true; default: return false }
    }
    /// The highlighted item: search belongs to Services, the pushed account screen to Profile, otherwise the tab at the root.
    private var currentTab: BottomTab {
        guard let last = router.path.last else { return router.tab }
        switch last { case .search: return .services; case .account: return .account; default: return router.tab }
    }

    var body: some View {
        @Bindable var router = router
        ZStack {
            // The glass bar floats over the stack. A safeAreaInset on a NavigationStack does not reach the screens inside it on every
            // iOS version, so each screen that shows the bar reserves the space itself (`tabBarSpace`), and maps run on under the bar.
            VStack(spacing: 0) {
                if tripElsewhere { tripBar }
                if let ver = updateNeeded ?? storeUpdate, !updateDismissed, prompt.current == .update { softUpdateBanner(ver) }
                NavigationStack(path: $router.path) {
                    tabRoot.tabBarSpace(!onTrip).navigationDestination(for: Route.self) { destination($0) }
                }
            }
            if showBottomBar && !keyboardOpen && !(router.tab == .home && router.path.isEmpty) { TabBarFade().transition(.opacity) }
            if showBottomBar && !keyboardOpen {
                BucksBottomBar(current: currentTab) { router.select($0) }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            // A ringing request is a card over whatever screen is showing; it never moves anyone away from a ride in progress.
            if let dr = session.dispatch.driverRide, dr.status == .ringing {
                RideRequestCard(dr: dr, busy: session.dispatch.busy, onAccept: { session.dispatch.driverAccept() }, onDecline: { session.dispatch.driverDecline() })
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
            OrderRingHost(
                activeOrderListingOnScreen: activeVendorOrdersListingId,
                rideRinging: session.dispatch.driverRide?.status == .ringing,
                onOpenListing: { router.push(.vendorOrders($0)) }
            )
            // The Home tour: this launch's prompt the first time, or asked for again from Help.
            if router.tab == .home && router.path.isEmpty && !onTrip && !showIntro
                && ((prompt.home == .tour && !tourClosed) || prompt.tourRequested) {
                HomeTour {
                    FirstRunStore.tourSeen = true; prompt.tourRequested = false; tourClosed = true
                }
                .transition(.opacity)
            }
            if showIntro { BrandIntro { showIntro = false; IntroState.pending = false }.transition(.opacity) }
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardOpen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardOpen = false
        }
        #endif
        .environment(\.openBucksMenu, { if router.path.last != .proHub { router.push(.proHub) } })
        // The cart next to Messages in every top bar (cloud builds), with the piece count across every shop in it.
        .environment(\.bucksCartAction, session.cloud ? CartAction(count: session.commerce.count) { if router.path.last != .cart { router.push(.cart) } } : nil)
        // A tap on anyone's name or picture opens their profile; my own opens the Profile tab.
        .environment(\.openPerson, { id in
            router.menuOpen = false
            if id == session.me?.id { router.select(.account, accountTab: "profile") } else if router.path.last != .person(id) { router.push(.person(id)) }
        })
        // A tap on any business/page name or picture opens that listing's universal profile.
        .environment(\.openListing, { id in
            router.menuOpen = false
            if router.path.last != .listing(id) { router.push(.listing(id)) }
        })
        // Single top-level full-screen media viewer so opening attachments/photos inside Profile tabs never traps touch routing.
        .environment(\.openMedia, { viewingMedia = $0 })
        .bucksMediaViewer(item: $viewingMedia)
        // The notifications bell beside it: sync requests, invites, orders... with their own count.
        .environment(\.bucksNotifAction, session.cloud ? NotifAction(count: session.chat.notesUnread) { if router.path.last != .notifications { router.push(.notifications) } } : nil)
        .animation(.easeOut(duration: 0.25), value: session.dispatch.driverRide?.id)
        .confirmationGate()
        .rideRing(session.dispatch.driverRide?.status == .ringing)
        .bucksPushRouting()
        .onChange(of: RideKey(id: session.dispatch.ride?.id, status: session.dispatch.ride?.status)) { old, new in rideChanged(from: old, to: new) }
        .onChange(of: session.dispatch.driverRide?.id) { _, _ in tripRestored() }
        .onChange(of: session.dispatch.driverRide?.status) { old, new in
            if old == .ringing, new == .toPickup { router.select(.home) }
            // A request ringing for me brings Home root, where the accept card and the map are, to the front (Android does the same).
            if new == .ringing, old != .ringing, session.dispatch.ride == nil, !(router.tab == .home && router.path.isEmpty) { router.select(.home); router.popToRoot() }
        }
        // Going online (or arriving already online): say so when a request could not ring the phone outside the app. Waits for the intro.
        .task(id: [session.dispatch.online, showIntro]) {
            guard session.dispatch.online, !showIntro, !RootView.previewSkipPrompts else { return }
            _ = await RingAlert.requestPermission()
            notifHelp = await RingAlert.problem()
        }
        .task { if let r = session.dispatch.ride, let route = Route.ride(for: r.status) { router.showRide(route) } }
        // One prompt per launch (pilot feedback 8), after the intro, once the update checks have answered (at most a few seconds):
        // update, then location (again at most every 3 days), then notifications (asked once). Then Home has its turn (below).
        .task(id: showIntro) {
            guard !showIntro, prompt.current == nil else { return }
            if RootView.previewSkipPrompts { prompt.current = FirstRun.Prompt.none; return }
            let cloud = session.cloud
            let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
            let testBuild = FirstRun.isTestBuild, bundleId = Bundle.main.bundleIdentifier ?? ""
            async let gate = within(4) { cloud ? await VersionGate.checkUpdateNeeded() : nil }
            async let store = within(6) { testBuild ? nil : await FirstRun.storeVersion(bundleId: bundleId, current: current) }
            let (g, st) = await (gate, store)
            updateNeeded = g; storeUpdate = st
            let notDetermined = await RingAlert.notDetermined()
            let notif = FirstRunStore.launches >= 2 && !FirstRunStore.notifAskedOnLaunch && notDetermined
            let pick = FirstRun.launchPick(
                update: g != nil || st != nil,
                location: !session.locationGranted && FirstRun.locationDue(lastAsked: FirstRunStore.locationAskedAt, now: Date().timeIntervalSince1970),
                notifications: notif)
            prompt.current = pick
            switch pick {
            case .location: FirstRunStore.locationAskedAt = Date().timeIntervalSince1970; locDisclosure = true
            case .notifications:
                FirstRunStore.notifAskedOnLaunch = true
                systemAsking = true; _ = await RingAlert.requestPermission(); systemAsking = false
            default: break
            }
        }
        // Home's turn: the tour on the first Home visit, once this launch's prompt is out of the way (its alert and any system prompt
        // closed); otherwise the nudge, only when no launch prompt took this launch. Help → "Show the app tour" brings the tour back.
        .task(id: "\(String(describing: prompt.current))-\(String(describing: prompt.home))-\(session.listings.loaded)-\(router.tab == .home && router.path.isEmpty)-\(locDisclosure)-\(systemAsking)") {
            guard let launch = prompt.current, prompt.home == nil, router.tab == .home, router.path.isEmpty, !locDisclosure, !systemAsking else { return }
            let has = !session.listings.listings.isEmpty || !session.listings.vehicles.isEmpty
            let nudge = session.cloud && session.listings.loaded && FirstRun.nudgeDue(launches: FirstRunStore.launches, lastShown: FirstRunStore.nudgeShownAt,
                dismissals: FirstRunStore.nudgeDismissals, now: Date().timeIntervalSince1970, hasPageOrVehicle: has)
            let pick = FirstRun.homePick(launch: launch, tourSeen: FirstRunStore.tourSeen, nudgeDue: nudge)
            guard pick != FirstRun.Prompt.none else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, prompt.home == nil else { return }
            if pick == .nudge { FirstRunStore.nudgeShownAt = Date().timeIntervalSince1970 }
            prompt.home = pick
        }
        // Play policy (and App Review): explain what location is used for before the system prompt appears.
        .alert("Use your location", isPresented: $locDisclosure) {
            Button(session.location.denied ? "Open settings" : "Continue") {
                if session.location.denied { openAppSettings() } else { askLocation() }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Bucks uses your location to find drivers, shops and services near you and to set your pick-up point. If you go online as a driver, Bucks keeps sharing your location while you're online, even when the app is closed, so nearby customers can ring you. It stops when you go offline.")
        }
        .alert("Turn on notifications", isPresented: Binding(get: { notifHelp != nil }, set: { if !$0 { notifHelp = nil } })) {
            Button("Open settings") { notifHelp = nil; openSettings() }
            Button("Not now", role: .cancel) { notifHelp = nil }
        } message: {
            Text("\(notifHelp?.message ?? "") Turn them on so requests reach you when Bucks is closed or the screen is off. You're online either way.")
        }
    }

    @ViewBuilder private var tabRoot: some View {
        switch router.tab {
        case .home: HomeScreen()
        case .feed: FeedScreen()
        case .services: ServicesScreen()
        case .recommended: ExploreScreen()
        case .account: AccountScreen()
        }
    }

    /// A driver on a trip who is on another screen gets a way back to it (above the content, so no button is covered).
    private var tripBar: some View {
        Button { router.select(.home) } label: {
            HStack {
                Circle().fill(BucksColor.good).frame(width: 8, height: 8)
                Text("Trip in progress").font(.bucks(.titleSmall)).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                Text("Return").font(.bucks(.labelLarge)).foregroundStyle(BucksColor.onSurface)
            }
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 48)
            .bucksGlass(.regular, in: Capsule(style: .continuous))
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .buttonStyle(.plain).accessibilityLabel("Trip in progress. Return to the trip")
    }

    private var activeVendorOrdersListingId: String? {
        if case .vendorOrders(let lid)? = router.path.last { return lid }
        return nil
    }

    private func softUpdateBanner(_ version: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(BucksColor.primary)
            Text("Update available (\(version)) for the latest fixes.").bucks(.bodySmall).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
            Button { updateDismissed = true } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 32, height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Dismiss update notice")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(BucksColor.primaryContainer)
        .padding(.horizontal, 12).padding(.vertical, 4)
    }

    /// The answer of `work`, or nil when it takes longer than `seconds`.
    private func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { g in
            g.addTask { await work() }
            g.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    /// The system location prompt; the Home tour waits until it is answered (at most a minute).
    private func askLocation() {
        guard session.location.notDetermined else { return }
        systemAsking = true
        session.location.requestPermission()
        Task {
            for _ in 0..<120 where session.location.notDetermined { try? await Task.sleep(nanoseconds: 500_000_000) }
            systemAsking = false
        }
    }

    private func openAppSettings() {
        #if os(iOS)
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        #endif
    }

    private func openSettings() {
        #if os(iOS)
        if let u = URL(string: UIApplication.openNotificationSettingsURLString) ?? URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        #endif
    }

    @ViewBuilder private func destination(_ r: Route) -> some View {
        switch r {
        case .destination: DestinationScreen()
        case .chooseRide: ChooseRideScreen()
        case .confirmPickup: ConfirmPickupScreen()
        case .searching: SearchingScreen()
        case .driverFound: DriverFoundScreen()
        case .inRide: InRideScreen()
        case .pay: PayScreen()
        case .rateRide: RateRideScreen()
        case .vehicles: VehiclesScreen()
        case .vehicleEdit(let id): VehicleEditScreen(id: id)
        case .vehicleStats: VehicleStatsScreen()
        case .paymentQr: PaymentQrScreen()
        case .invites: InvitesScreen()
        case .search: CloudSearchScreen().tabBarSpace(true)
        case .listing(let id): ListingProfileScreen(id: id)
        case .spaces(let deal, let type): SpacesScreen(deal: deal, type: type)
        case .cart: CloudCartScreen()
        case .order(let id): CloudOrderScreen(id: id)
        case .myOrders: MyOrdersScreen()
        case .vendorOrders(let id): VendorOrdersScreen(listingId: id)
        case .deliveryTrack(let id): DeliveryTrackScreen(id: id)
        case .myListings: StudioScreen()
        case .studio(let id): ListingDashboardScreen(id: id)
        case .listingEdit(let id, let kind, let service, let type): ListingEditScreen(id: id, kind: kind, service: service, initialType: type)
        case .listingDocs(let id): ListingDocsScreen(id: id)
        case .staffReview: StaffReviewScreen()
        case .itemEdit(let listing, let item): ItemEditScreen(listing: listing, item: item)
        case .members(let id): MembersScreen(id: id)
        case .recommendShow(let id): RecommendShowScreen(id: id)
        case .recommendScan: RecommendScanScreen()
        case .referrals: ReferralHubScreen()
        case .listingJobs(let id): ListingJobsScreen(id: id)
        case .job(let id): JobScreen(id: id)
        case .jobNew(let id): NewJobScreen(listingId: id)
        case .jobEdit(let id): if let j = session.jobs.job, j.id == id { NewJobScreen(listingId: j.listingId, editing: j) } else { Color.clear.onAppear { router.pop() } }
        case .myApplications: MyApplicationsScreen()
        case .jobsNear: JobsNearScreen()
        case .messages: MessagesScreen()
        case .notifications: MessagesScreen(startTab: 1)
        case .person(let id): PersonScreen(id: id)
        case .chat(let id): ChatScreen(id: id)
        case .newGroup: NewGroupScreen()
        case .sync: SyncScreen()
        case .moments(let author): MomentViewerScreen(author: author)
        case .momentNew: NewMomentScreen()
        case .momentFromPost(let id): PostToMomentScreen(postId: id)
        case .saved: SavedPostsScreen()
        case .plan(let id): PlanLinkScreen(planId: id)
        case .post(let id): PostDetailScreen(id: id)
        case .createPost: CreatePostScreen()
        case .contacts: ContactsScreen()
        case .bucksId: BucksIdScreen()
        case .proOnboard: ProOnboardingScreen()
        case .cloudAi: CloudAiConsentView()
        case .settingsPrivacy: PrivacyScreen()
        case .settingsSafety: SafetyScreen()
        case .staffSos: StaffSosScreen()
        case .settingsNotifications: NotificationSettingsScreen()
        case .settingsAppearance: AppearanceScreen()
        case .settingsBlocked: BlockedScreen()
        case .settingsCloseFriends: CloseFriendsScreen()
        case .help: HelpScreen()
        case .feedback: FeedbackBoardScreen()
        case .maps: MapsScreen()
        case .send(let use): BookingFormScreen(use: use)
        case .bookingOffers(let id): BookingOffersScreen(id: id)
        case .booking(let id): BookingScreen(id: id)
        case .myBookings: MyBookingsScreen()
        case .vehicleJobs: VehicleJobsScreen()
        case .vehicleRates(let id): VehicleRatesScreen(vehicleId: id)
        case .fleet: FleetScreen()
        case .editProfile: CreateProfileScreen(editing: true)
        case .account: AccountScreen().tabBarSpace(true)
        case .proHub:
            YouHubView(
                onBack: { router.pop() },
                onPublicProfile: { router.select(.account, accountTab: "profile") },
                onActivity: { router.push(.myOrders) },
                onSettings: { router.select(.account, accountTab: "settings") }
            )
        case .proProfile:
            ContentColumn {
                VStack(spacing: 0) {
                    GlassHeader("Pro profile", onBack: { router.pop() })
                    ScrollView {
                        ProAboutTab(
                            profileId: session.me?.id,
                            name: session.me?.name ?? "",
                            area: session.me?.area ?? "",
                            bio: session.me?.bio ?? "",
                            code: session.me?.shortCode,
                            mine: true
                        )
                        .padding(.bottom, 28)
                    }
                }
            }
            .bucksBackground().bucksHideNavigationBar()
        }
    }

    /// Cloud ride follow-up: navigate as the task moves along (port of onCloudRide).
    private func rideChanged(from old: RideKey, to new: RideKey) {
        guard let id = new.id, let status = new.status, let ride = session.dispatch.ride else {
            if old.id != nil { router.popToRoot() }   // finished, cancelled or closed
            return
        }
        if old.id != id {   // a new request, or a trip restored after the app was killed
            // The destination and vehicle come back with a restored ride, so "Ring again" has something to ring.
            session.rideDest = ride.dest; session.rideKind = ride.kind
            if let r = Route.ride(for: status) { router.showRide(r) }
            return
        }
        guard old.status != status else { return }
        switch status {
        case .matched: router.showRide(.driverFound)
        case .searching: session.toast("Your driver cancelled. Ringing others nearby."); router.showRide(.searching)
        case .arrived: session.toast("Your driver is here. Share PIN \(ride.pin) to start.")
        case .inRide: router.showRide(.inRide)
        case .completed: router.showRide(.pay)
        case .paid: router.showRide(.rateRide)
        case .noDriver, .cancelled: break
        }
    }
    /// A trip restored after the app was killed: back on duty so location keeps flowing; Home shows the trip.
    private func tripRestored() {
        guard let d = session.dispatch.driverRide, d.status != .ringing else { return }
        router.select(.home)
        router.popToRoot()
        if !session.dispatch.online { Task { await session.setOnline(true) } }
    }
}

/// Whether the wordmark intro still has to play this launch.
enum IntroState { nonisolated(unsafe) static var pending = true }

/// The wordmark intro for a signed-in cold start (BrandIntro): ink (no brand colour), the wordmark settles in, then it fades into Home.
struct BrandIntro: View {
    var onDone: () -> Void
    @State private var shown = false
    var body: some View {
        ZStack {
            BucksColor.ink.ignoresSafeArea()
            BucksWordmark(color: .white, height: 56).scaleEffect(shown ? 1 : 0.9).opacity(shown ? 1 : 0)
        }
        .task {
            withAnimation(.easeOut(duration: 0.45)) { shown = true }
            try? await Task.sleep(nanoseconds: (bucksReduceMotion ? 400 : 1_100) * 1_000_000)
            onDone()
        }
        .accessibilityHidden(true)
    }
}

/// Polls pending shop orders while active and displays the floating order-ring banner above any screen.
private struct OrderRingHost: View {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    let activeOrderListingOnScreen: String?
    let rideRinging: Bool
    let onOpenListing: (String) -> Void
    @State private var pending: [PendingShopOrder] = []
    @State private var snoozedUntil: [String: Date] = [:]

    private struct PollKey: Equatable { var uid: String?; var active: Bool }

    private var unSnoozed: [PendingShopOrder] {
        let now = Date()
        return pending.filter { o in
            if let until = snoozedUntil[o.id], until > now { return false }
            if o.listingId == activeOrderListingOnScreen { return false }
            return true
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            if !rideRinging, let ringOrder = unSnoozed.first {
                OrderRingBanner(
                    order: ringOrder,
                    extraCount: max(0, unSnoozed.count - 1),
                    onOpen: {
                        snoozedUntil[ringOrder.id] = Date().addingTimeInterval(30)
                        onOpenListing(ringOrder.listingId)
                    },
                    onSnooze: { snoozedUntil[ringOrder.id] = Date().addingTimeInterval(30) }
                )
                .padding(.top, 44)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: PollKey(uid: session.me?.id, active: scenePhase == .active)) {
            guard session.cloud, session.me != nil, scenePhase == .active else { pending = []; return }
            while !Task.isCancelled {
                if let list = try? await Backend.shared.pendingShopOrders() { pending = list }
                let interval = session.listings.listings.isEmpty ? 15 : 6
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }
}
