import BucksCore
import LiveKit
import SwiftUI

/// LiveKit frame encryption (SFrame, AES-GCM) for a 1:1 call, set up with LiveKit's own key provider in shared-key mode and its default
/// ratchet settings. The key comes from BucksCore's CallEncryptionSession; nothing here makes or changes keys. Same as Android's
/// CallRoomEncryption.kt.
enum CallRoomEncryption {
    /// Room options with frame encryption for `key`, or nil (LiveKit's defaults, no encryption) when there is no key.
    /// E2EEOptions rather than EncryptionOptions: EncryptionOptions also encrypts data packets, which the Android SDK doesn't do, and
    /// both phones must encrypt exactly the same things.
    static func roomOptions(key: String?) -> RoomOptions? {
        guard let key else { return nil }
        return RoomOptions(e2eeOptions: E2EEOptions(keyProvider: BaseKeyProvider(isSharedKey: true, sharedKey: key)))
    }

    /// True once the room connected with encryption on.
    static func isEncrypted(_ room: Room, key: String?) -> Bool { key != nil && room.e2eeManager != nil }

    /// For the other phone's tracks: true when its media can't be decrypted, false when it decrypts, nil while it is starting.
    static func trouble(_ state: E2EEState) -> Bool? {
        switch state {
        case .ok, .key_ratcheted: false
        case .missing_key, .encryption_failed, .decryption_failed, .internal_error: true
        case .new: nil
        @unknown default: true
        }
    }
}

/// Watches the other phone's tracks and reports whether they decrypt. Added to the room next to the call screen's own delegate.
final class CallE2EEWatcher: RoomDelegate, @unchecked Sendable {
    let onTrouble: @MainActor (Bool) -> Void
    init(onTrouble: @escaping @MainActor (Bool) -> Void) { self.onTrouble = onTrouble }

    nonisolated func room(_ room: Room, trackPublication: TrackPublication, didUpdateE2EEState state: E2EEState) {
        guard trackPublication is RemoteTrackPublication, let trouble = CallRoomEncryption.trouble(state) else { return }
        Task { @MainActor in onTrouble(trouble) }
    }
}

/// The small line under the call status: a lock only while the call really is encrypted, a warning when decrypting fails.
struct CallLockLine: View {
    let encrypted: Bool
    let trouble: Bool

    var body: some View {
        if encrypted {
            let ok = CallEncryptionRules.showLock(encryptedRoom: encrypted, decryptTrouble: trouble)
            Label(ok ? CallEncryptionCopy.lock : CallEncryptionCopy.trouble, systemImage: ok ? "lock.fill" : "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(ok ? Color.white.opacity(0.6) : Color(red: 0.984, green: 0.749, blue: 0.141))
        }
    }
}
