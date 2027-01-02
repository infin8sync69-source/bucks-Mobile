import SwiftUI
import UIKit
import FirebaseAppCheck
import FirebaseAuth
import FirebaseCore
import FirebaseMessaging
import UserNotifications
import BucksCore
import BucksUI

@main
struct BucksApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let session = AppSession()

    init() {
        // Cloud features need GoogleService-Info.plist (Firebase) and the Supabase values in Config/Secrets.xcconfig; without them the app
        // still launches and shows the sign-in screens, but sign-in and rides are unavailable (same as Android without google-services.json).
        let firebaseReady = AppDelegate.firebaseAvailable
        let info = Bundle.main.infoDictionary ?? [:]
        let config = BackendConfig(url: info["SupabaseURL"] as? String ?? "", anonKey: info["SupabaseAnonKey"] as? String ?? "")
        // Mapbox tiles, search and routes when a token is built in; OpenStreetMap's servers otherwise (same as Android).
        MapServices.token = (info["MapboxToken"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        // Help's support address and grievance officer (same secrets as Android); without them Help points to the grievance page.
        Legal.supportEmail = (info["SupportEmail"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        Legal.grievanceOfficer = (info["GrievanceOfficer"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        session.configure(config, auth: firebaseReady ? FirebasePhoneAuth() : nil)
        CallCenter.shared.available = true
    }

    var body: some Scene {
        WindowGroup {
            AppRoot(session: session)
                // The reCAPTCHA fallback of phone sign-in comes back to the app through its URL scheme (REVERSED_CLIENT_ID).
                .onOpenURL { url in if FirebaseApp.app() != nil { _ = Auth.auth().canHandle(url) } }
        }
    }
}

/// Entry point for the unified modern Bucks UI (BucksUILegacy was removed in Phase 2).
private struct AppRoot: View {
    let session: AppSession
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var callCenter = CallCenter.shared
    var body: some View {
        BucksUI.RootView(session: session)
        .fullScreenCover(item: $callCenter.active) { call in
            LiveKitCallScreen(call: call) { callCenter.clear() }
        }
        .task(id: session.me?.id) {
            guard let id = session.me?.id else { return }
            await GlassSwitch.refresh(userId: id)
            // Phase 1b / 2 / global calls: each behind its own server switch, off until the backend is live (Features).
            await Features.shared.refresh()
        }
        .onChange(of: scenePhase) { _, p in
            guard p == .active, let id = session.me?.id, callCenter.active == nil else { return }
            Task {
                if let pending = await Backend.shared.pendingIncomingCall(myId: id) {
                    await session.social.namesFor([pending.callerId])
                    callCenter.handleIncoming(pending, peerName: session.social.nameOf(pending.callerId))
                }
            }
        }
        .task(id: session.me?.id) {
            guard let id = session.me?.id else { callCenter.clear(); return }
            if let pending = await Backend.shared.pendingIncomingCall(myId: id) {
                await session.social.namesFor([pending.callerId])
                callCenter.handleIncoming(pending, peerName: session.social.nameOf(pending.callerId))
            }
            let poller = Task {
                var interval = 5
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(interval))
                    guard !Task.isCancelled else { return }
                    guard UIApplication.shared.applicationState == .active, callCenter.active == nil else {
                        interval = 5
                        continue
                    }
                    if let pending = await Backend.shared.pendingIncomingCall(myId: id), callCenter.active == nil {
                        interval = 5
                        await session.social.namesFor([pending.callerId])
                        callCenter.handleIncoming(pending, peerName: session.social.nameOf(pending.callerId))
                    } else {
                        interval = min(interval + 5, 15)
                    }
                }
            }
            defer { poller.cancel() }
            for await incoming in Backend.shared.liveIncomingCalls(myId: id) {
                if incoming.status == "RINGING" && callCenter.active == nil {
                    await session.social.namesFor([incoming.callerId])
                    callCenter.handleIncoming(incoming, peerName: session.social.nameOf(incoming.callerId))
                }
            }
        }
    }
}

/// The APNs token once iOS has handed it over (nil before that, and always on the Simulator). Phone sign-in waits a moment for it.
enum APNs {
    nonisolated(unsafe) static var token: Data?
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static var firebaseAvailable: Bool { Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil }
    private let push = FirebasePush()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Firebase has to be configured here, not in the App's init: it hooks the app delegate to receive the verification push for phone
        // sign-in, and in a SwiftUI app the delegate only exists from this point (without it sign-in fails with "notification not forwarded").
        if Self.firebaseAvailable {
            // App Check, set before configure(): release builds prove they are the genuine app on a real iPhone (App Attest), so Firebase
            // can refuse scripted sign-ups and SMS pumping once enforcement is on in the console. Debug builds print a debug token to the
            // Xcode console instead; add it under App Check > Apps > Manage debug tokens to sign in from them after enforcement.
            #if DEBUG
            AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
            #else
            AppCheck.setAppCheckProviderFactory(AppAttestFactory())
            #endif
            FirebaseApp.configure()
            #if DEBUG && targetEnvironment(simulator)
            // The simulator can't get a real APNs token, so only the console's "Phone numbers for testing" work there.
            Auth.auth().settings?.isAppVerificationDisabledForTesting = true
            #endif
            Messaging.messaging().delegate = push
            Push.shared.provider = push
            // Phone sign-in proves the app is genuine with a silent push, which needs the APNs token before the first code is sent. Without it
            // Firebase falls back to a reCAPTCHA web page on <project>.firebaseapp.com. Registering needs no permission from the person.
            application.registerForRemoteNotifications()
        }
        UNUserNotificationCenter.current().delegate = self
        // iOS has no channels: a category per kind (and the thread id in each push) groups notifications the way Android's channels do.
        let ids = PushKind.allCases.map(\.categoryId) + [PushKind.quietCategoryId]
        UNUserNotificationCenter.current().setNotificationCategories(Set(ids.map { UNNotificationCategory(identifier: $0, actions: [], intentIdentifiers: [], options: []) }))
        return true
    }
    // Firebase's automatic delegate hooking is switched off (Info.plist FirebaseAppDelegateProxyEnabled = NO): in a SwiftUI app it can miss the
    // delegate, which breaks phone sign-in ("notification not forwarded"). These three methods are what it would have added.
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Push.shared.apnsStatus = "Registered"
        guard FirebaseApp.app() != nil else { return }
        APNs.token = deviceToken
        // Said outright rather than guessed from the provisioning profile (Firebase's guess has a TestFlight gap): builds from Xcode
        // use the sandbox APNs, TestFlight and the App Store use production, which is where the Firebase APNs key is.
        #if DEBUG
        Auth.auth().setAPNSToken(deviceToken, type: .sandbox)
        #else
        Auth.auth().setAPNSToken(deviceToken, type: .prod)
        #endif
        Messaging.messaging().apnsToken = deviceToken
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        let ns = error as NSError
        Push.shared.apnsStatus = "Failed: \(ns.localizedDescription) (\(ns.domain) \(ns.code))"
    }
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        if FirebaseApp.app() != nil, Auth.auth().canHandleNotification(userInfo) { completionHandler(.noData); return }
        completionHandler(.noData)
    }
    /// Shows a push while Bucks is open (quiet hours land silently in the list); a ride request that rings shows as a banner too.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // Nobody signed in on this phone (or no Firebase in this build): whatever still arrives was meant for the person who signed out.
        guard FirebaseApp.app() != nil, Auth.auth().currentUser != nil else { return [] }
        // A local notification (the ring) has no push payload: show it like any other.
        guard let push = PushPayload(userInfo: notification.request.content.userInfo) else { return [.banner, .list, .sound] }
        var options: UNNotificationPresentationOptions = []
        if push.foreground.banner { options.insert(.banner) }
        if push.foreground.list { options.insert(.list) }
        if push.foreground.sound { options.insert(.sound) }
        return options
    }
    /// A tapped notification opens its screen once the person is signed in (PushRouting). Incoming `call/` pushes open CallCenter directly.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        // "open" names the exact person or moment when the server knows it; "route" is the general screen older apps use.
        let route = Push.tapRoute(open: info["open"] as? String, route: info["route"] as? String)
        if let safe = Push.safeRoute(route), safe.hasPrefix("room/") {
            let rid = String(safe.dropFirst(5))
            if let rm: CallRoomRow = try? await Backend.shared.selectOne("call_rooms", columns: "*", filters: [.eq("id", rid)]), rm.status != "ENDED" {
                let synth = CallRow(
                    id: rm.sourceCallId ?? rm.id,
                    conversationId: rm.conversationId ?? "",
                    callerId: rm.hostId,
                    calleeId: Backend.shared.uid ?? "",
                    kind: rm.kind,
                    roomName: rm.roomName,
                    status: "RINGING"
                )
                await MainActor.run {
                    if CallCenter.shared.available && CallCenter.shared.active == nil {
                        CallCenter.shared.active = ActiveCall(row: synth, peerName: rm.title.isEmpty ? "Group call" : rm.title, incoming: true, roomId: rm.id)
                    }
                }
                return
            }
        }
        if let safe = Push.safeRoute(route), safe.hasPrefix("call/") {
            let cid = String(safe.dropFirst(5))
            if let row = await Backend.shared.fetchCall(id: cid) {
                if row.status == "RINGING" {
                    let senderName = (try? await Backend.shared.selectOne("profiles", columns: "name", filters: [.eq("id", row.callerId)]))
                        .flatMap { (p: NameOnly) in p.name } ?? "Incoming call"
                    await MainActor.run { CallCenter.shared.handleIncoming(row, peerName: senderName) }
                } else {
                    await MainActor.run { PushInbox.shared.open("chat/\(row.conversationId)") }
                }
                return
            }
        }
        await MainActor.run { PushInbox.shared.open(route) }
    }
    private struct NameOnly: Decodable { var name: String? }
    func applicationWillTerminate(_ application: UIApplication) {
        // Best effort: take a driver off the map when iOS ends the app (the server also drops presence after 5 minutes).
        // The wait pumps the run loop instead of blocking it: Firebase hands the sign-in token back on the main thread.
        final class Flag: @unchecked Sendable { var done = false }
        let flag = Flag()
        Task { await Presence.shared.offline(); flag.done = true }
        let end = Date().addingTimeInterval(3)
        while !flag.done && Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
    }
}

/// App Check provider for release builds. App Attest needs iOS 14 and a real device; where it is unavailable the provider is nil and
/// requests carry no token (counted as unverified in the console, refused once enforcement is on).
final class AppAttestFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? { AppAttestProvider(app: app) }
}
