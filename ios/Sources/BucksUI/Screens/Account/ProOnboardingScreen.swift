import SwiftUI
import BucksCore

/// Simplified V1 Business onboarding (Android's ProOnboardingScreen.kt), reached from the You hub (top-left profile icon on Home).
/// Focuses solely on creating a Business page for Products or Services with zero extra setup detours.
/// Never shows a price (App Store and Play payments rules); licence status lives in Bucks ID.
struct ProOnboardingScreen: View {
    @Environment(Router.self) private var router

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Create a business", onBack: { router.pop() }) { EmptyView() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("What does your business offer?")
                                .bucks(.headlineSmall).fontWeight(.semibold)
                                .foregroundStyle(BucksColor.onSurface)
                                .accessibilityAddTraits(.isHeader)
                            Muted("Pick one to get started. Add your details and go live—you can update it anytime.")
                        }
                        .padding(.top, 4).padding(.bottom, 6)

                        option("storefront", "Products", "Shop, bakery, grocery, clothing, electronics or online store") {
                            router.push(.listingEdit(id: nil, kind: "BUSINESS", service: "SHOPPING", type: "RETAIL_SHOP"))
                        }
                        option("wrench.and.screwdriver", "Services", "Salon, clinic, repair, plumber, tutor, agency or local service") {
                            router.push(.listingEdit(id: nil, kind: "BUSINESS", service: "LOCAL_SERVICES", type: "LOCAL_SERVICE"))
                        }
                        option("scooter", "Attach vehicle", "Offer rides or local delivery with your own base & per-km rates") {
                            router.push(.vehicleEdit(nil))
                        }

                        Muted("All business listings and vehicles share your unified Bucks Pro account. View licence status anytime in Bucks ID.")
                            .padding(.top, 12)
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
