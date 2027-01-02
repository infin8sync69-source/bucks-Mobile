import SwiftUI
import BucksCore

/// What Bucks is, in three cards, once, between the welcome screen and the phone number (pilot feedback 1). Skip on every card; Next,
/// then Get started. Either way the cards never show again on this phone. Android: ui/onboarding/IntroCards.kt.
struct IntroCardsScreen: View {
    var onDone: () -> Void
    @State private var page = 0

    private static let cards: [(icon: String, title: String, body: String)] = [
        ("map.fill", "Everything near you, in one app", "Shops, professionals, rides and deliveries nearby."),
        ("hand.thumbsup.fill", "See what people you trust recommend", "Sync with friends and pages. What they recommend ↑ rises to the top."),
        ("storefront.fill", "Earn with Bucks", "Open a business page or add your vehicle. It's free."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BucksWordmark(height: 22)
                Spacer()
                Button("Skip") { finish() }
                    .buttonStyle(.plain).font(.bucks(.labelLarge)).foregroundStyle(BucksColor.primary)
                    .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
            }
            .padding(.leading, BucksSpace.edge).padding(.trailing, 4).padding(.top, 4)

            TabView(selection: $page) {
                ForEach(Self.cards.indices, id: \.self) { i in card(i).tag(i) }
            }
            #if os(iOS)
            .tabViewStyle(.page(indexDisplayMode: .never))
            #endif
            .animation(Motion.emphasized(0.3), value: page)

            HStack(spacing: 8) {
                ForEach(Self.cards.indices, id: \.self) { i in
                    Capsule().fill(i == page ? BucksColor.onSurface : BucksColor.outlineVariant).frame(width: i == page ? 20 : 8, height: 8)
                }
            }
            .padding(.vertical, 12).accessibilityHidden(true)

            let last = page == Self.cards.count - 1
            PrimaryButton(last ? "Get started" : "Next") {
                if last { finish() } else { withAnimation(Motion.emphasized(0.3)) { page += 1 } }
            }
            .padding(.horizontal, BucksSpace.edge).padding(.vertical, 16)
        }
        .bucksBackground()
        .bucksHideNavigationBar()
    }

    private func card(_ i: Int) -> some View {
        let c = Self.cards[i]
        return VStack(spacing: 0) {
            Image(systemName: c.icon).font(.system(size: 54, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                .frame(width: 132, height: 132).background(Circle().fill(BucksColor.surfaceContainerHigh))
            Text(c.title).bucks(.headlineSmall).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).multilineTextAlignment(.center).padding(.top, 32)
            Text(c.body).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurfaceVariant).multilineTextAlignment(.center).padding(.top, 10)
        }
        .padding(.horizontal, BucksSpace.edge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine).accessibilityLabel("Card \(i + 1) of \(Self.cards.count). \(c.title). \(c.body)")
    }

    private func finish() { FirstRunStore.introCardsSeen = true; onDone() }
}
