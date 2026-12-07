import SwiftUI
import BucksCore

/// Shown instead of the app until the signed-in person agrees to the current privacy policy and terms (consent.sql). Port of Android
/// ConsentScreen in LegalScreens.kt.
struct ConsentScreen: View {
    @Environment(AppSession.self) private var session
    let version: Int
    @State private var ok = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(version > 1 ? "We've updated our terms" : "Before you start").bucks(.headlineSmall).foregroundStyle(BucksColor.onSurface)
                    Muted("How Bucks uses your data, in short:").padding(.vertical, 8)
                    ForEach(LegalStore.points, id: \.self) { p in
                        HStack(alignment: .top, spacing: 8) { Text("•"); Text(p).bucks(.bodyMedium) }.foregroundStyle(BucksColor.onSurface).padding(.vertical, 4)
                    }
                    HStack(spacing: 8) {
                        SmallButton("Privacy policy", tonal: true) { openSystemURL(LegalStore.privacy) }
                        SmallButton("Terms of use", tonal: true) { openSystemURL(LegalStore.terms) }
                        Spacer(minLength: 0)
                    }.padding(.top, 12)
                    Muted("You can delete your account and its data at any time in Settings. Questions or complaints: our Grievance Officer, listed in the privacy policy.").padding(.top, 12)
                }.padding(.horizontal, Gutter).padding(.top, 40).padding(.bottom, 16).frame(maxWidth: 720, alignment: .leading)
            }
            VStack(spacing: 8) {
                Toggle("I'm 18 or older, and I agree to the Terms of use and the Privacy policy.", isOn: $ok).font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurface)
                PrimaryButton(session.legal.accepting ? "Saving…" : "I agree", enabled: ok && !session.legal.accepting) { Task { await session.legal.accept() } }
                Button("Not now, sign out") { Task { await session.logout() } }.font(.bucks(.labelLarge)).padding(.top, 4)
            }.padding(.horizontal, Gutter).padding(.bottom, 24).frame(maxWidth: 720)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).bucksBackground()
    }
}

/// "By continuing you agree to…" with both links, for the sign-in screen.
struct LegalLinks: View {
    var body: some View {
        VStack(spacing: 0) {
            Muted("By continuing you agree to the Bucks", align: .center)
            HStack(spacing: 4) {
                Button("Terms of use") { openSystemURL(LegalStore.terms) }
                Muted("and")
                Button("Privacy policy") { openSystemURL(LegalStore.privacy) }
            }.font(.bucks(.labelLarge)).frame(minHeight: 44)
        }.frame(maxWidth: .infinity)
    }
}
