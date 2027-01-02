import Foundation
#if canImport(BucksCrypto)
import BucksCrypto
#endif

/// Whether this build carries the encrypted-chat core (crypto/, linked from Frameworks/BucksCryptoFFI.xcframework). A build without it
/// can't read or start encrypted chats; it shows "Encrypted message, update Bucks to read it" for them.
public enum E2eeNative {
    public static var available: Bool {
        #if canImport(BucksCrypto)
        return true
        #else
        return false
        #endif
    }

    /// The crate and OpenMLS versions, or nil without the core.
    public static var version: String? {
        #if canImport(BucksCrypto)
        return cryptoVersion()
        #else
        return nil
        #endif
    }
}
