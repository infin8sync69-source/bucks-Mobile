import Foundation
import FirebaseAuth
import FirebaseCore
import BucksCore

/// Phone sign-in on FirebaseAuth: the iOS side of Cloud.kt. Supabase accepts the Firebase ID token (see Backend.swift).
final class FirebasePhoneAuth: PhoneSignIn, @unchecked Sendable {
    private var verificationID: String?

    var uid: String? { Auth.auth().currentUser?.uid }
    var projectName: String? { FirebaseApp.app()?.options.projectID }

    func idToken(forceRefresh: Bool) async throws -> String? {
        guard let user = Auth.auth().currentUser else { return nil }
        return try await user.getIDTokenResult(forcingRefresh: forceRefresh).token
    }

    func sendCode(phone: String, resend: Bool) async throws -> PhoneSendResult {
        #if !targetEnvironment(simulator)
        // Firebase first checks the app is genuine: by a silent push when it has the APNs token, else by a reCAPTCHA web page. The token
        // arrives a moment after launch, so wait up to 5 s for it rather than send someone to the robot check.
        for _ in 0..<20 where APNs.token == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
        #endif
        do {
            verificationID = try await FirebaseAuth.PhoneAuthProvider.provider().verifyPhoneNumber("+91\(phone)", uiDelegate: nil)
            return .codeSent
        } catch {
            #if DEBUG
            // A debug build (the simulator has no APNs token) retries once with the check off, as Android's test builds do. Firebase allows that
            // only for the console's "Phone numbers for testing", so a real number still fails with the original error.
            if (error as NSError).code != AuthErrorCode.tooManyRequests.rawValue {
                Auth.auth().settings?.isAppVerificationDisabledForTesting = true
                do { verificationID = try await FirebaseAuth.PhoneAuthProvider.provider().verifyPhoneNumber("+91\(phone)", uiDelegate: nil); return .codeSent }
                catch let retry { Auth.auth().settings?.isAppVerificationDisabledForTesting = false; throw AuthFailure(retry) }
            }
            #endif
            throw AuthFailure(error)
        }
    }

    func verify(code: String) async throws {
        guard let id = verificationID else { throw AuthFailure.message("Tap Resend code to get a new code.") }
        let credential = FirebaseAuth.PhoneAuthProvider.provider().credential(withVerificationID: id, verificationCode: code)
        do { _ = try await Auth.auth().signIn(with: credential) } catch { throw AuthFailure(error) }
    }

    func signOut() throws { try Auth.auth().signOut() }

    func deleteAccount() async throws {
        guard let user = Auth.auth().currentUser else { return }
        try await user.delete()
    }
}

/// Firebase errors in the words Cloud.kt uses. A wrong code, no signal and an expired code each get their own plain sentence; only an
/// unexpected failure carries the Firebase error code on the end, so a tester can report it.
struct AuthFailure: LocalizedError {
    let text: String
    static func message(_ t: String) -> AuthFailure { AuthFailure(text: t) }
    init(text: String) { self.text = text }
    init(_ error: Error) {
        let ns = error as NSError
        let code = AuthErrorCode(rawValue: ns.code)
        switch code {
        case .networkError: text = "Couldn't reach Bucks. Check your connection and try again."
        case .invalidVerificationCode: text = "Wrong code. Try again."
        case .sessionExpired: text = "Tap Resend code to get a new code."
        case .invalidPhoneNumber, .missingPhoneNumber, .invalidVerificationID, .missingVerificationCode: text = "That code or number isn't valid. Check it and try again."
        case .tooManyRequests, .quotaExceeded: text = "Too many attempts from this phone. Try again later."
        default: text = "Couldn't verify. Try again. (\(code.map { "\($0)" } ?? "error \(ns.code)"))"
        }
    }
    var errorDescription: String? { text }
}
