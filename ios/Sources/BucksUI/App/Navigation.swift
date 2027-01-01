import SwiftUI
import BucksCore

/// Where the main stack can go. Ride routes are driven by the ride's status (see RootView); the rest are pushed by buttons.
public enum Route: Hashable {
    // Booking and the ride in progress
    case destination, chooseRide, confirmPickup, searching, driverFound, inRide, pay, rateRide
    // Driver and account
    case vehicles, vehicleEdit(String?), vehicleStats, paymentQr, editProfile, invites, account, proHub, proProfile
    // Discover
    case search, listing(String)
    /// Property listings (ASSET) for a deal (RENT, LEASE, SELL) and an optional property type.
    case spaces(deal: String, type: String?)
    // Commerce
    case cart, order(String), myOrders, vendorOrders(String), deliveryTrack(String)
    // Studio (my listings)
    case myListings, studio(String), listingEdit(id: String?, kind: String, service: String?, type: String? = nil), listingDocs(String), staffReview, itemEdit(listing: String, item: String?)
    case members(String), recommendShow(String), recommendScan
    // Jobs
    case listingJobs(String), job(String), jobNew(String), jobEdit(String), myApplications, jobsNear
    // Social
    case messages, notifications, person(String), chat(String), newGroup, sync, moments(String), momentNew, post(String), createPost, contacts, bucksId, proOnboard, referrals
    // Social wave 1: a public post as a Moment sticker, and the posts I saved.
    case momentFromPost(String), saved
    // Social wave 1, Brief 3: a plan link or reminder; the screen finds the plan's chat and opens it (Screens/Social/Plans.swift).
    case plan(String)
    // Settings
    case cloudAi, settingsPrivacy, settingsNotifications, settingsAppearance, settingsBlocked, settingsCloseFriends, help, feedback, settingsSafety, staffSos
    // Maps
    case maps
    // Phase 2 (bookings / fleet switches): book with owners' offers, the owner's jobs, prices and areas, the fleet dashboard.
    case send(String), bookingOffers(String), booking(String), myBookings, vehicleJobs, vehicleRates(String), fleet

    /// Routes that belong to a ride in progress (they are replaced together as the ride moves on).
    var isRide: Bool {
        switch self { case .destination, .chooseRide, .confirmPickup, .searching, .driverFound, .inRide, .pay, .rateRide: true; default: false }
    }
    /// The ride screen for a status (nil for a cancelled ride): where a rider goes as it moves along, and what Home's "Return" opens.
    public static func ride(for s: RideStatus) -> Route? {
        switch s {
        case .searching, .noDriver: .searching
        case .matched, .arrived: .driverFound
        case .inRide: .inRide
        case .completed: .pay
        case .paid: .rateRide
        case .cancelled: nil
        }
    }
}

/// The main navigation stack's path, persisted per bottom tab so switching tabs keeps each tab's context.
@MainActor @Observable
public final class Router {
    private var paths: [BottomTab: [Route]] = [:]
    public var path: [Route] {
        get { paths[tab] ?? [] }
        set { paths[tab] = newValue }
    }
    /// The bottom-bar destination showing at the root of the stack.
    public var tab: BottomTab = .home
    /// The "Bucks Pro" side menu.
    public var menuOpen = false
    /// Which part of the You tab opens: "profile" (my personal profile from bottom nav) or "hub" (You Pro hub from top profile icon), "activity" or "settings".
    public var accountTab = "profile"
    public init() {}
    public func push(_ r: Route) { paths[tab, default: []].append(r) }
    public func pop() { if !(paths[tab]?.isEmpty ?? true) { paths[tab]?.removeLast() } }
    public func popToRoot() { paths[tab] = [] }
    /// Sign-in or sign-out: nothing of the previous person's navigation (tab, open screens, menu) may survive.
    public func reset() { paths.removeAll(); tab = .home; menuOpen = false; accountTab = "profile" }
    /// Switching tabs keeps each tab's navigation stack; re-tapping the active tab (or explicitly choosing an account sub-tab) returns to its root.
    public func select(_ t: BottomTab, accountTab: String? = nil) {
        if let accountTab, t == .account {
            self.accountTab = accountTab
            paths[.account] = []
        } else if tab == t {
            paths[t] = []
        } else if t == .account && self.accountTab != "profile" {
            self.accountTab = "profile"
            paths[.account] = []
        }
        tab = t
    }
    /// Shows the ride screen for `r`, replacing the booking screens and any earlier ride screen.
    public func showRide(_ r: Route) { path = path.filter { !$0.isRide } + [r] }
}

/// Starting points the Mac preview sets before a snapshot; nil in the app.
@MainActor public enum PreviewHooks {
    /// The tab my profile opens on (for the About tab snapshot).
    public static var profileTab: String?
    /// Search opens with its results on the map (for the search map snapshot).
    public static var searchMap = false
}
