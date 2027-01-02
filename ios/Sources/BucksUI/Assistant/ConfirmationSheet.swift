import SwiftUI
import LocalAuthentication
import BucksCore
#if canImport(UIKit)
import UIKit
#endif

/// Holds the action waiting for a yes. The assistant (or any screen) can only propose; `ConfirmationSheet` is where the person confirms.
@MainActor @Observable
public final class ConfirmationCenter {
    public static let shared = ConfirmationCenter()
    public var pending: PendingAction?
    public init() {}
}

public extension AppSession {
    /// Proposes `action`; the confirmation gate (`.confirmationGate()`) shows it and runs it only after the person confirms
    /// (and, when `needsBiometric`, proves it is them). Nothing moves money before that.
    func confirmAction(_ action: PendingAction) { ConfirmationCenter.shared.pending = action }

    /// What is waiting for a yes: a proposed action, else the ride booking (`pending`).
    var pendingAction: PendingAction? { ConfirmationCenter.shared.pending ?? pending.map(PendingAction.init(booking:)) }

    /// Runs the waiting action if it is still `action` (Called after the person tapped Confirm and passed the check).
    func confirmPendingAction(_ action: PendingAction) {
        let c = ConfirmationCenter.shared
        if let p = c.pending, p.id == action.id { c.pending = nil; p.run() }
        else if let b = pending, b.id == action.id { confirmPending(b) }
    }
    func cancelPendingAction() {
        if ConfirmationCenter.shared.pending != nil { ConfirmationCenter.shared.pending = nil } else { cancelPending() }
    }
}

public extension View {
    /// Presents the confirmation sheet for `session.confirmAction(_)` proposals and for the ride booking (`session.pending`).
    func confirmationGate() -> some View { modifier(ConfirmationGate()) }
}

private struct ConfirmationGate: ViewModifier {
    @Environment(AppSession.self) private var session
    func body(content: Content) -> some View {
        content.sheet(item: Binding(
            get: { session.pendingAction },
            set: { if $0 == nil { session.cancelPendingAction() } }
        )) { p in ConfirmationSheet(pending: p) }
    }
}

/// Device-owner check (fingerprint, face or the device passcode) before a protected action.
@MainActor
enum DeviceAuth {
    static func canAuthenticate() -> Bool {
        var err: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
    }
    /// nil when the person passed; "" when they chose to cancel (nothing to say); otherwise a plain reason it did not.
    static func authenticate(reason: String) async -> String? {
        let ctx = LAContext()
        do { _ = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason); return nil }
        catch let e as LAError {
            switch e.code {
            case .userCancel, .appCancel, .systemCancel, .userFallback: return ""
            case .biometryLockout: return "Face ID is locked. Unlock your phone with its passcode, then try again."
            case .passcodeNotSet: return "Set a screen lock (PIN, pattern or fingerprint) in Settings to confirm this."
            default: return "Couldn't check it's you. Try again."
            }
        }
        catch { return "Couldn't check it's you. Try again." }
    }
}

/// The gate every money-moving action passes through (Confirm.kt's ConfirmationSheet): what is being done, the amount and who with,
/// and above ₹500 or with a first-time counterparty a biometric / passcode check before Confirm runs it.
public struct ConfirmationSheet: View {
    @Environment(AppSession.self) private var session
    let pending: PendingAction
    var embedded: Bool = false
    var onConfirmed: (() -> Void)? = nil
    @State private var checking = false
    @State private var speaker = Speaker.shared

    public init(pending: PendingAction, embedded: Bool = false, onConfirmed: (() -> Void)? = nil) {
        self.pending = pending
        self.embedded = embedded
        self.onConfirmed = onConfirmed
    }

    private var isVoiceOverRunning: Bool {
        #if os(iOS)
        return UIAccessibility.isVoiceOverRunning
        #else
        return false
        #endif
    }

    private var spokenSummary: String {
        "\(pending.title). \(pending.summary)."
    }

    public var body: some View {
        Group {
            if embedded {
                BucksCard { cardContent }
            } else {
                ScrollView {
                    cardContent
                        .padding(Gutter).padding(.top, 8)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .task(id: pending.id) {
            if !isVoiceOverRunning {
                speaker.say(spokenSummary, lang: VoiceSettings.shared.lang)
            }
        }
        .onDisappear { speaker.stop() }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(pending.title).bucks(.headlineSmall).foregroundStyle(BucksColor.onSurface)
            Muted(pending.summary).padding(.top, 6)
            BucksCard(tint: true) {
                VStack(spacing: 10) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 0) {
                            Muted("Amount")
                            Text("₹\(pending.amount)").bucks(.headlineMedium).foregroundStyle(BucksColor.onSurface)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 0) {
                            Muted("With", align: .trailing)
                            Text(pending.counterparty).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).multilineTextAlignment(.trailing)
                        }
                    }
                    // The full badge on its own row under the counterparty name, so it never shares width with the amount.
                    if let t = pending.counterpartyTrust {
                        HStack { Spacer(); TrustBadge(up: t.up, down: t.down) }
                    }
                }
            }.padding(.vertical, 16)
            if !isVoiceOverRunning {
                HStack(spacing: 8) {
                    if speaker.speaking {
                        Button {
                            speaker.stop()
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                                .font(.bucks(.labelLarge))
                                .foregroundStyle(BucksColor.error)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Stop reading summary")
                    } else {
                        Button {
                            speaker.say(spokenSummary, lang: VoiceSettings.shared.lang)
                        } label: {
                            Label("Read aloud", systemImage: "speaker.wave.2")
                                .font(.bucks(.labelLarge))
                                .foregroundStyle(BucksColor.primary)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Read confirmation summary aloud")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 8)
            }
            if pending.needsBiometric {
                Notice("This needs your fingerprint, face or device PIN because it's over ₹500 or your first time with this provider.").padding(.bottom, 12)
            }
            PrimaryButton(pending.needsBiometric ? "Confirm with biometrics" : "Confirm", enabled: !checking) { confirm() }
            GhostButton("Cancel") {
                speaker.stop()
                session.cancelPendingAction()
            }.padding(.top, 10)
            Muted("Nothing is booked or ordered until you confirm. The assistant can only propose.", align: .center).frame(maxWidth: .infinity).padding(.top, 12)
        }
    }

    private func confirm() {
        speaker.stop()
        guard pending.needsBiometric else {
            session.confirmPendingAction(pending)
            onConfirmed?()
            return
        }
        guard DeviceAuth.canAuthenticate() else {
            return session.toast("Set a screen lock (PIN, pattern or fingerprint) in Settings to confirm this.")
        }
        checking = true
        Task {
            let failure = await DeviceAuth.authenticate(reason: "Confirm ₹\(pending.amount) · \(pending.title)")
            checking = false
            if let failure {
                if !failure.isEmpty { session.toast("Not confirmed. \(failure)") }
            } else {
                session.confirmPendingAction(pending)
                onConfirmed?()
            }
        }
    }
}
