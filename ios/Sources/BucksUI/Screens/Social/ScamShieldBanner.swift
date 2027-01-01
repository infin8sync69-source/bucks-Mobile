import SwiftUI
import BucksCore

/// Messages whose Scam Shield banner was dismissed, on this phone only: message ids, never the text. Kept to the latest 500.
@MainActor @Observable
final class ScamShieldDismissed {
    static let shared = ScamShieldDismissed()
    private static let key = "scam_shield_dismissed", max = 500
    private(set) var ids: [String]
    private init() { ids = UserDefaults.standard.stringArray(forKey: Self.key) ?? [] }
    func has(_ id: String) -> Bool { ids.contains(id) }
    func add(_ id: String) {
        ids = Array((ids.filter { $0 != id } + [id]).suffix(Self.max))
        UserDefaults.standard.set(ids, forKey: Self.key)
    }
}

/// Social wave 1, Brief 4: a quiet warning under an incoming message that asks for an OTP, PIN or card number, or carries a payment
/// or look-alike link. Checked on the phone (`ScamShield`); nothing is sent anywhere. Block asks first; Report opens the usual sheet.
/// Shows nothing while the scam_shield_on switch is off, for my own messages, deleted ones, and ones dismissed here. Same as Android.
struct ScamShieldBanner: View {
    @Environment(AppSession.self) private var session
    let m: MessageRow
    var indent = false
    @State private var confirmBlock = false

    var body: some View {
        if Features.shared.isOn(.scamShield), m.deletedAt == nil, m.senderId != session.me?.id,
           !ScamShieldDismissed.shared.has(m.id), let reason = ScamShield.check(m.body) {
            let name = session.social.nameOf(m.senderId)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "shield.lefthalf.filled").font(.system(size: 15, weight: .semibold)).foregroundStyle(BucksColor.error).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Looks like a scam").bucks(.titleSmall).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                            Text(reason.isLink ? "This link may not be what it says. Never enter an OTP, UPI PIN or card number on it."
                                               : "Never share an OTP or UPI PIN. Receiving money never needs a PIN.")
                                .bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    HStack(spacing: 16) {
                        Spacer(minLength: 0)
                        Button("Block") { confirmBlock = true }.foregroundStyle(BucksColor.error)
                        Button("Report") { session.reportTarget = ReportTarget(kind: "MESSAGE", targetId: m.id, ownerId: m.senderId, ownerName: name) }
                            .foregroundStyle(BucksColor.primary)
                        Button("Dismiss") { ScamShieldDismissed.shared.add(m.id) }.foregroundStyle(BucksColor.primary)
                    }
                    .font(.bucks(.labelLarge)).buttonStyle(.plain).padding(.top, 4)
                }
                .padding(12)
                .frame(maxWidth: 300, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(BucksColor.error.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(BucksColor.error.opacity(0.25), lineWidth: 0.5))
                Spacer(minLength: 40)
            }
            .padding(.leading, indent ? 34 : 0).padding(.top, 4).padding(.bottom, 2)
            .accessibilityElement(children: .contain)
            .confirmationDialog("Block \(name.isEmpty ? "this person" : name)?", isPresented: $confirmBlock, titleVisibility: .visible) {
                Button("Block", role: .destructive) { session.social.block(m.senderId) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("They can't message you, sync with you or see your posts.") }
        }
    }
}
