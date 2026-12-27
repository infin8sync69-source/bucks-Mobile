import SwiftUI
import BucksCore

/// Simplified V1 Business & Vehicle onboarding (Android's ProOnboardingScreen.kt), reached from the You hub.
/// Zero upfront payment requests; subscription notifications start only after 100 completed orders.
/// Never shows a price or external purchase link (App Store 3.1.1 / 3.1.3).
struct ProOnboardingScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router

    private var pro: ProAccess { session.proAccess }

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Create a business", onBack: { router.pop() }) { EmptyView() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if pro.subscriptionRequired && !pro.paidActive {
                            Notice("You have completed \(pro.ordersUsed) orders on Bucks. Your Bucks Pro milestone notification applies from here.")
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("What does your business offer?")
                                .bucks(.headlineSmall).fontWeight(.semibold)
                                .foregroundStyle(BucksColor.onSurface)
                                .accessibilityAddTraits(.isHeader)
                            Muted("Pick one to get started. Add your details and go live—you can update it anytime.")
                        }
                        .padding(.top, 2)

                        option("storefront", "Products", "Shop, bakery, grocery, clothing, electronics or online store") {
                            router.push(.listingEdit(id: nil, kind: "BUSINESS", service: "SHOPPING", type: "RETAIL_SHOP"))
                        }
                        option("wrench.and.screwdriver", "Services", "Salon, clinic, repair, plumber, tutor, agency or local service") {
                            router.push(.listingEdit(id: nil, kind: "BUSINESS", service: "LOCAL_SERVICES", type: "LOCAL_SERVICE"))
                        }
                        option("scooter", "Attach vehicle", "Offer rides or local delivery with your own base & per-km rates") {
                            router.push(.vehicleEdit(nil))
                        }

                        Muted("All business listings and vehicles share your unified Bucks Pro account. View status anytime in Bucks ID.")
                            .padding(.top, 6)
                        option("qrcode", "Open my Bucks ID", nil) {
                            router.push(.bucksId)
                        }
                    }
                    .padding(.horizontal, Gutter).padding(.bottom, 24)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .task(id: session.me?.id) { await session.refreshProStatus() }
    }

    private func option(_ icon: String, _ title: String, _ sub: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 20)).foregroundStyle(BucksColor.onSurface).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).bucks(.titleMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                    if let sub { Muted(sub) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(16).frame(minHeight: 60)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(BucksColor.surfaceContainerHigh))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
