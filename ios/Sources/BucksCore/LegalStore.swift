import Foundation
import Observation

/// legal_status(): the version everyone must have accepted, and the latest I accepted (0: none).
public struct LegalStatus: Codable, Hashable, Sendable {
    public var required: Int
    public var accepted: Int
}

extension Backend {
    public func legalStatus() async throws -> LegalStatus? { (try await rpcList("legal_status") as [LegalStatus]).first }
    public func acceptLegal(_ version: Int) async throws { try await rpcVoid("accept_legal", ["p_version": version]) }
}

/// The privacy policy and terms of use (web/, supabase/migrations/consent.sql). Port of Android ui/Legal.kt. `required` is set while
/// the signed-in person has not accepted the current version; the root view then shows only the consent screen. A failed check never
/// blocks the app: it is asked again at the next sign-in or launch.
@MainActor @Observable
public final class LegalStore {
    @ObservationIgnored public unowned let session: AppSession
    public init(session: AppSession) { self.session = session }

    public private(set) var required: Int?
    public private(set) var accepting = false

    public func check() async {
        guard session.cloud, session.me != nil else { return }
        do { let s = try await Backend.shared.legalStatus(); required = s.flatMap { $0.accepted < $0.required ? $0.required : nil } }
        catch {}
    }

    public func accept() async {
        guard let v = required else { return }
        accepting = true; defer { accepting = false }
        do { try await Backend.shared.acceptLegal(v); required = nil }
        catch is CancellationError {}
        catch { session.toast("Couldn't save that. Check your connection and try again."); await check() }
    }

    public func signedOut() { required = nil }

    /// Where the pages live: the LegalURL Info.plist key when set (a custom domain), else the Firebase Hosting site.
    public nonisolated static var base: String {
        let v = (Bundle.main.object(forInfoDictionaryKey: "LegalURL") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let b = v.hasPrefix("https://") ? v : "https://gen-lang-client-0213345088.web.app"
        return b.hasSuffix("/") ? String(b.dropLast()) : b
    }
    public nonisolated static var privacy: String { base + "/privacy" }
    public nonisolated static var terms: String { base + "/terms" }
    public nonisolated static var grievance: String { base + "/privacy#grievance" }

    /// Same sentences as Android (CONSENT_POINTS in LegalScreens.kt). Keep them in step with web/privacy.html.
    public nonisolated static let points = [
        "Your mobile number signs you in. People you ride with or buy from see it for that trip or order.",
        "Your location finds rides, shops and services near you. If you drive, it is shared while you are online, also in the background.",
        "Your name, photo and area are on your profile. Your posts, Moments and messages reach the people your settings allow.",
        "Payments go directly between people by UPI or cash. Bucks never sees your bank details.",
        "We don't show ads or sell your data.",
    ]
}
