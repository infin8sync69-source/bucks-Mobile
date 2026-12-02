import SwiftUI
import BucksCore

/// Global (docs/backend/GLOBAL.md), behind the `global` switch: a page's currency, chosen from the countries that are on (only
/// India today, so only INR). The server allows it only before the page's first order. No conversion anywhere.
struct ListingCurrencyRow: View {
    let listingId: String
    let current: String
    @Environment(AppSession.self) private var session
    @State private var options: [CountryInfo] = []
    @State private var chosen: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel("Currency")
            let codes = Array(Set(options.map(\.currency))).sorted()
            if codes.count > 1 {
                DropdownField("Prices are in", options: codes.map { (value: $0, label: $0) }, selection: Binding<String?>(get: { chosen ?? current }, set: { v in if let v { set(v) } }))
            } else {
                Muted("Prices are in \(current). Other currencies come with the countries Bucks opens next.")
            }
        }
        .padding(.top, 12)
        .task { options = (try? await Backend.shared.countriesList()) ?? [CountryInfo.india] }
    }

    private func set(_ code: String) {
        Task {
            do { chosen = try await Backend.shared.setListingCurrency(listingId, currency: code) }
            catch { session.toast(friendlyError(error)) }
        }
    }
}
