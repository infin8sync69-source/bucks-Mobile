import SwiftUI
import BucksCore

/// Cloud AI notice and consent (Android AiConsentScreen; DPDP): what is sent, to whom, what Bucks keeps, the daily limit, adults only,
/// how to withdraw. The server enforces it again (supabase/migrations/ai_cloud.sql: ai_consent_give refuses minors and old notices).
struct CloudAiConsentView: View {
    @Environment(Router.self) private var router
    @State private var quota: CloudQuota?
    @State private var loaded = false
    @State private var busy = false
    @State private var failed = false

    private let sections: [(String, String)] = [
        ("What is sent", "The words you type or say to the assistant (as text), the name of your area, the language you use, and what you are about to confirm. To search, Bucks uses your location on its own server; the AI model sees only distances."),
        ("What is never sent", "Phone numbers, UPI ids, PINs, OTPs and card numbers are removed before anything leaves Bucks. Never your voice recording, contacts, photos, documents, payments or exact location."),
        ("Who processes it", "Anthropic (Claude) and Google (Gemini), on servers that may be outside India, only to answer your question. They may keep it for a short time for safety checks and don't use it to train their models."),
        ("What Bucks keeps", "How many questions you asked each day and what they cost, so we can apply the daily limit. Not your questions or the answers."),
        ("Daily limit", "5 cloud questions a day free, 50 with an active provider licence (vehicle, skill or business). Resets at midnight. Commands the phone understands and lines Gemini handles don't count."),
        ("Your choice", "You can turn this off here at any time; the assistant then keeps working on your phone. For questions or complaints, contact the Grievance Officer named in the Privacy Policy."),
    ]

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Cloud AI", onBack: { router.pop() })
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Bucks answers most commands on your phone. For questions, requests with several steps, and lines in your language that the phone can't work out, it can ask a cloud AI model. This is off until you agree.")
                            .font(.bucks(.bodyLarge)).foregroundStyle(BucksColor.onSurface)
                        if let q = quota, q.consented {
                            BucksCard(tint: true) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Cloud AI: \(q.remaining) of \(q.limit) left today").font(.bucks(.titleSmall)).fontWeight(.bold)
                                    Muted(q.pro ? "Pro: \(q.limit) a day with your active licence." : "Free: \(q.limit) a day. With an active provider licence: 50 a day.")
                                }
                            }
                        }
                        ForEach(sections, id: \.0) { s in
                            BucksCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(s.0).font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                                    Muted(s.1)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        Muted("Cloud AI is for people aged 18 and over.")
                        if failed { Muted("Couldn't change this. Check your connection and try again.") }
                    }.padding(Gutter)
                }
                VStack(spacing: 8) {
                    if let q = quota {
                        if !q.adult { Muted("Cloud AI is only for adults. The assistant still works on your phone.") }
                        else if q.consented {
                            GhostButton("Turn off Cloud AI", enabled: !busy) { run { await CloudAssistant.withdrawConsent() } }
                        } else {
                            DarkButton("I'm 18 or older and I agree", enabled: !busy) { run(close: true) { await CloudAssistant.giveConsent(version: q.consentVersion) } }
                            GhostButton("Not now") { router.pop() }
                        }
                    } else if loaded {
                        Muted("Connect to the internet and sign in to set up Cloud AI.")
                    }
                }.padding(Gutter)
            }.frame(maxHeight: .infinity, alignment: .top)
        }
        .bucksBackground().bucksHideNavigationBar()
        .task { quota = await CloudAssistant.quota(); loaded = true }
    }

    private func run(close: Bool = false, _ op: @escaping () async -> CloudQuota?) {
        busy = true; failed = false
        Task {
            let q = await op(); busy = false
            if let q { quota = q; if close && q.consented { router.pop() } } else { failed = true }
        }
    }
}
