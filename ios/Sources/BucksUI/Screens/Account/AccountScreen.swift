import SwiftUI
import BucksCore

/// The You tab. Bottom navigation opens on Personal Profile ("profile"); Home's top profile icon opens the You Hub ("hub").
struct AccountScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var tab = "profile"
    @State private var returnTab = "profile"
    @State private var model = AccountModel()

    private let tabs = [("activity", "Activity"), ("settings", "Settings")]

    var body: some View {
        Group {
            if tab == "hub" || tab == "you" {
                YouHubView(
                    onPublicProfile: { tab = "profile"; router.accountTab = "profile" },
                    onActivity: { returnTab = "hub"; tab = "activity"; router.accountTab = "activity" },
                    onSettings: { returnTab = "hub"; tab = "settings"; router.accountTab = "settings" }
                )
            } else if tab == "profile" {
                AccountProfileView(
                    model: model,
                    onSettings: { returnTab = "profile"; tab = "settings"; router.accountTab = "settings" },
                    onHub: { tab = "hub"; router.accountTab = "hub" }
                )
            } else {
                ContentColumn {
                    VStack(spacing: 0) {
                        GlassHeader("Account", onBack: { tab = returnTab; router.accountTab = returnTab }) {
                            GlassIconButton("bubble.left.and.bubble.right", label: "Messages", dot: session.chat.unread > 0) {
                                router.push(.messages)
                            }
                        }
                        tabRow
                        if tab == "activity" {
                            MyOrdersScreen(initialFilter: .all, embedded: true)
                        } else {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 0) {
                                    AccountSettingsHub(model: model)
                                }.padding(Gutter)
                            }
                        }
                    }
                }.frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .bucksBackground().bucksHideNavigationBar()
        .onAppear { tab = router.accountTab }
        .onChange(of: router.accountTab) { _, new in tab = new }
    }

    private var tabRow: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(tabs, id: \.0) { key, label in
                    Button { tab = key; router.accountTab = key } label: {
                        VStack(spacing: 0) {
                            Text(label).bucks(.labelLarge).fontWeight(tab == key ? .heavy : .semibold).foregroundStyle(tab == key ? BucksColor.onSurface : BucksColor.onSurfaceVariant)
                                .frame(maxWidth: .infinity, minHeight: 46)
                            Rectangle().fill(tab == key ? BucksColor.onSurface : .clear).frame(height: 3)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(tab == key ? .isSelected : [])
                }
            }
            BucksDivider()
        }.background(BucksColor.surface)
    }
}

// MARK: Activity

private struct AccountActivityTab: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    let model: AccountModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Rides").padding(.bottom, 4)
            if model.rides.isEmpty { Muted("No rides yet. Tap Taxi in Services when you need to go somewhere.") }
            else {
                ForEach(model.rides) { r in
                    AccountCompactRow(systemImage: VehicleKind(serverValue: r.vehicleKind).systemImage, title: r.dropLabel,
                                      subtitle: "₹\(r.fare) · \(accountRideStatus(r.status))")
                }
            }
            SectionTitle("Orders", action: "See all", onAction: { router.push(.myOrders) }).padding(.top, 20).padding(.bottom, 4)
            if model.orders.isEmpty { Muted("No orders yet. Search for food, groceries or anything nearby.") }
            else {
                ForEach(model.orders.prefix(5)) { o in
                    AccountCompactRow(systemImage: "bag.fill", title: model.titleOf(o.listingId),
                                      subtitle: "₹\(o.subtotal + (o.feePaidBy == "BUYER" ? o.deliveryFee : 0)) · \(accountOrderStatus(o.status, mode: o.deliveryMode))") { router.push(.order(o.id)) }
                }
            }
            SectionTitle("Jobs").padding(.top, 20).padding(.bottom, 4)
            AccountCompactRow(systemImage: "briefcase.fill", title: "My applications", subtitle: "Jobs you applied to and where they stand") { router.push(.myApplications) }
            SectionTitle("Service requests").padding(.top, 20).padding(.bottom, 4)
            Muted("No service requests yet. Search for a plumber, tutor or any skill.")
        }
        .task(id: session.me?.id) { if let id = session.me?.id { await model.loadActivity(me: id) } }
    }
}

// MARK: Settings

private struct AccountSettingsHub: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    let model: AccountModel
    @State private var confirmDelete = false
    @State private var confirmLogout = false

    private static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Same groups, order and wording as Android's SettingsList (ui/social/Settings.kt). The Bucks Pro ID card and the payment QR
            // are Pro: they live in the Bucks Pro side menu, not here.
            SectionTitle("Account").padding(.bottom, 6)
            AccountSettingRow(icon: "person.fill", label: "Edit profile", detail: "Name, area and bio") { router.push(.editProfile) }
            AccountSettingRow(icon: "arrow.triangle.2.circlepath", label: "Synced people and requests") { router.push(.sync) }
            SectionTitle("Privacy and safety").padding(.top, 22).padding(.bottom, 6)
            AccountSettingRow(icon: "lock.fill", label: "Privacy", detail: "Who can message you, sync with you and see your Moments") { router.push(.settingsPrivacy) }
            AccountSettingRow(icon: "sparkles", label: "Cloud AI", detail: IntentRouter().cloudEnabled ? "On: questions and lines the phone can't work out go to Claude or Gemini" : "Off: the assistant works on your phone. Tap to read what turning it on means") { router.push(.cloudAi) }
            AccountSettingRow(icon: "shield.lefthalf.filled", label: "Safety", detail: "Trusted contacts for SOS and trip sharing") { router.push(.settingsSafety) }
            AccountSettingRow(icon: "nosign", label: "Blocked people") { router.push(.settingsBlocked) }
            AccountSettingRow(icon: "person.2", label: "Close friends", detail: "Who sees Moments you share with close friends") { router.push(.settingsCloseFriends) }
            SectionTitle("App").padding(.top, 22).padding(.bottom, 6)
            AccountSettingRow(icon: "bell.fill", label: "Notifications", detail: "What Bucks tells you about, and quiet hours") { router.push(.settingsNotifications) }
            AccountSettingRow(icon: "paintpalette.fill", label: "Appearance and data", detail: "Theme, text size, motion, media on mobile data") { router.push(.settingsAppearance) }
            SectionTitle("Voice and AI").padding(.top, 22).padding(.bottom, 10)
            BucksCard {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Voice language").font(.bucks(.titleSmall)).foregroundStyle(BucksColor.onSurface)
                    VoiceLanguageChips().padding(.top, 8)
                    BucksDivider().padding(.vertical, 10)
                    HStack {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Command understanding").font(.bucks(.titleSmall)).foregroundStyle(BucksColor.onSurface)
                            Muted("Built-in rules, on this phone and offline. Nothing you say is sent anywhere.")
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "iphone").foregroundStyle(BucksColor.onSurfaceVariant)
                    }
                }
            }
            SectionTitle("Help and legal").padding(.top, 22).padding(.bottom, 6)
            AccountSettingRow(icon: "questionmark.circle.fill", label: "Help and support", detail: "Questions, contact us, grievance officer") { router.push(.help) }
            AccountSettingRow(icon: "lightbulb.fill", label: "Feedback board", detail: "Suggest ideas, report bugs, vote on what's next") { router.push(.feedback) }
            AccountSettingRow(icon: "hand.raised.fill", label: "Community guidelines") { openURL(Legal.url(.guidelines)) }
            AccountSettingRow(icon: "lock.shield.fill", label: "Privacy policy") { openURL(Legal.url(.privacy)) }
            AccountSettingRow(icon: "doc.text.fill", label: "Terms of use") { openURL(Legal.url(.terms)) }
            if model.isStaff {
                SectionTitle("Bucks team").padding(.top, 22).padding(.bottom, 6)
                AccountSettingRow(icon: "sos", label: "SOS alerts", detail: "Open SOS alerts, newest first") { router.push(.staffSos) }
                AccountSettingRow(icon: "checklist", label: "Review documents", detail: "Shop and pro documents waiting for a check") { router.push(.staffReview) }
            }
            SectionTitle("Account actions").padding(.top, 22).padding(.bottom, 6)
            AccountSettingRow(icon: "rectangle.portrait.and.arrow.right", label: "Log out") { confirmLogout = true }
            AccountSettingRow(icon: "trash", label: "Delete account", detail: "Removes your profile, posts, Moments and messages") { confirmDelete = true }
            Muted("Bucks \(Self.version) (\(Self.build))" + (session.me.map { " · \($0.shortCode)" } ?? "")).padding(.vertical, 16)
        }
        .task { await model.loadStaff() }
        .bucksConfirm(isPresented: $confirmLogout, title: "Log out?", message: "You can sign back in any time with your mobile number.", confirmTitle: "Log out") {
            Task { await session.logout() }
        }
        .bucksConfirm(isPresented: $confirmDelete, title: "Delete your account?",
                      message: "This permanently removes your profile, phone number, posts, Moments, comments, messages and sign-in. It can't be undone.",
                      confirmTitle: "Delete my account", destructive: true) {
            Task { await session.deleteAccount() }
        }
    }
}
