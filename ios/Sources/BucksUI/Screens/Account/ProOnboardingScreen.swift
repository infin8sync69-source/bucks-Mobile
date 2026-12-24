import SwiftUI
import BucksCore

/// Simplified V1 Business onboarding (Android's ProOnboardingScreen.kt), reached from the You hub (top-left profile icon on Home).
/// Every signed-in account starts with Bucks Pro included for the first 100 orders (businesses, services & vehicles).
/// Never shows a price or payment link (App Store 3.1.1 / 3.1.3); full status lives in Bucks ID.
struct ProOnboardingScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router

    private var pro: ProAccess { session.proAccess }

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Bucks Pro", onBack: { router.pop() }) { EmptyView() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !pro.paidActive {
                            quotaCard
                        }
                        if pro.isPro {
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
                        } else {
                            Notice("You have completed all \(pro.freeOrdersLimit) free starter orders. Manage your Bucks Pro subscription in your account portal to add new businesses or vehicles.")
                        }

                        Muted("All business listings and vehicles share your unified Bucks Pro account. View licence status anytime in Bucks ID.")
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

    private var quotaCard: some View {
        let limit = max(1, pro.freeOrdersLimit)
        let frac = min(1.0, max(0.0, Double(pro.ordersUsed) / Double(limit)))
        return BucksCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: pro.isPro ? "checkmark.seal.fill" : "clock.badge.exclamationmark")
                        .foregroundStyle(pro.isPro ? BucksColor.good : BucksColor.warn)
                    Text(
                        pro.isPro
                            ? "Free Starter Tier · \(pro.ordersRemaining) of \(pro.freeOrdersLimit) left"
                            : "Starter limit reached (\(pro.ordersUsed)/\(pro.freeOrdersLimit))"
                    )
                    .font(.bucks(.titleSmall)).fontWeight(.bold)
                    .foregroundStyle(BucksColor.onSurface)
                }
                ProgressView(value: frac)
                    .tint(pro.isPro ? BucksColor.good : BucksColor.bad)
                Muted(
                    pro.isPro
                        ? "\(pro.ordersUsed) of \(pro.freeOrdersLimit) orders used. Your business, services & vehicles stay unlocked across your first \(pro.freeOrdersLimit) orders."
                        : "Your \(pro.freeOrdersLimit) free starter orders have been completed. Renew your Bucks Pro status to continue creating listings and attaching vehicles."
                )
            }
        }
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
