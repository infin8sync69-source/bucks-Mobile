import SwiftUI
import BucksCore

/// Sign-in by mobile number: a one-time code is texted to it.
struct LoginScreen: View {
    var onSent: () -> Void
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var phone = ""
    @State private var phoneError: String?

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(onBack: { dismiss() })
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Headline("Sign in")
                        Muted("We'll text a one-time code to your mobile number.").padding(.top, 8).padding(.bottom, 20)
                        FieldLabel("Mobile number")
                        HStack(spacing: 10) {
                            // Global: the sign-in countries are bundled (the server can't be asked before sign-in). Only India is on, so
                            // only India is offered; no screen promises another country until it is switched on.
                            Text(CountryInfo.india.dialCode).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface)
                                .accessibilityLabel("\(CountryInfo.india.name), \(CountryInfo.india.dialCode)")
                                .frame(width: 80, height: 56)
                                .overlay(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).strokeBorder(phoneError != nil ? BucksColor.error : BucksColor.outline, lineWidth: 1))
                            BucksField($phone, placeholder: "Mobile number", keyboard: .phone).padding(.bottom, -14)
                        }
                        if let phoneError {
                            Text(phoneError).bucks(.bodySmall).foregroundStyle(BucksColor.error).padding(.top, 6)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                        PrimaryButton("Send code") { send() }.padding(.top, 20)
                        Muted("Next you'll be asked to agree to the Terms and Privacy Policy.", align: .center)
                            .padding(.top, 8)
                    }.padding(20)
                }.scrollDismissesKeyboard(.interactively)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .onChange(of: phone) { _, v in
            let f = String(v.filter(\.isNumber).prefix(10)); if f != v { phone = f }
            if phoneError != nil && f.count == 10 { phoneError = nil }
        }
    }

    private func send() {
        if phone.count < 10 { phoneError = "Enter a valid 10-digit mobile number." }
        else { phoneError = nil; session.tempPhone = phone; onSent() }
    }
}
