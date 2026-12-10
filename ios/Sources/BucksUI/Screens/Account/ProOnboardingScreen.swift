import SwiftUI
import BucksCore

/// Becoming a Bucks Pro (QA BUG-054; Android's ProOnboardingScreen.kt), reached from the You hub until I run a page or a vehicle.
/// Three steps: my profile, how I'll earn (a service page, a business page or driving), and the Pro licence that starts with my
/// first page or vehicle. Step 2 is ticked once I have one. It never shows a price (App Store and Play payments rules).
struct ProOnboardingScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var pickingType = false

    private var earning: Bool { !session.listings.listings.isEmpty || !session.listings.vehicles.isEmpty }
    private var profileDone: Bool { !(session.me?.bio.isEmpty ?? true) || session.me?.photoUrl != nil }

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Become a Pro", onBack: { router.pop() }) { EmptyView() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Earn on Bucks as a Pro").bucks(.headlineSmall).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                            .accessibilityAddTraits(.isHeader).padding(.top, 4)
                        Muted("Offer your skills, run a shop or drive. Three steps, and you can stop and come back at any time.").padding(.top, 6).padding(.bottom, 18)

                        step(1, "Build your profile", "A photo and a few lines about you, so people know who they're hiring.", done: profileDone)
                        option("person.text.rectangle", profileDone ? "Edit my profile" : "Start my profile", nil) { router.push(.editProfile) }

                        step(2, "Choose how you'll earn", "Make a page for what you offer. You can add more later.", done: earning).padding(.top, 20)
                        option("wrench.and.screwdriver", "Offer a service", "Plumber, tutor, designer, photographer…") { router.push(.listingEdit(id: nil, kind: "SKILL", service: nil)) }
                        option("storefront", "Open a business page", "A shop, restaurant, clinic or any place people visit") { pickingType = true }
                        option("car", "Drive with Bucks", "Add your auto, cab or bike and take rides and deliveries") { router.push(.vehicleEdit(nil)) }

                        step(3, "Your Pro licence", "It starts when your first page or vehicle goes live. Its code and how long it's valid show on your Bucks ID and in You.", done: false).padding(.top, 20)
                        option("qrcode", "Open my Bucks ID", nil) { router.push(.bucksId) }
                    }
                    .padding(.horizontal, Gutter).padding(.bottom, 24)
                }
            }
        }
        .task { if session.me != nil { session.listings.refresh() } }
        .sheet(isPresented: $pickingType) {
            PageTypePickerSheet(
                selected: nil,
                onPick: { t in pickingType = false; router.push(.listingEdit(id: nil, kind: "BUSINESS", service: t.service, type: t.key)) },
                onPickSkill: { pickingType = false; router.push(.listingEdit(id: nil, kind: "SKILL", service: nil)) },
                onDismiss: { pickingType = false }
            )
            .presentationDetents([.large]).presentationDragIndicator(.visible)
        }
    }

    private func step(_ n: Int, _ title: String, _ sub: String, done: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? BucksColor.primary : BucksColor.surfaceContainerHigh)
                if done { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(BucksColor.onPrimary) }
                else { Text("\(n)").bucks(.labelLarge).foregroundStyle(BucksColor.onSurface) }
            }.frame(width: 28, height: 28).accessibilityLabel(done ? "Done" : "Step \(n)")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                Muted(sub)
            }
        }.padding(.bottom, 8)
    }

    private func option(_ icon: String, _ title: String, _ sub: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(BucksColor.onSurface).frame(width: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    if let sub { Muted(sub) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(14).frame(minHeight: 56)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(BucksColor.surfaceContainerHigh))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.leading, 40).padding(.top, 6)
    }
}
