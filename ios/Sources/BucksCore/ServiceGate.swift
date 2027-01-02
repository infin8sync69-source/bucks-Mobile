import Foundation

/// Whether the Services tab shows a service as not available here yet (QA BUG-079, docs/SERVICES_UNLOCK.md): dimmed with a padlock,
/// opening the lock sheet (Notify me, List it) instead of a search with nothing in it or a ride nobody can take. Same rule as Android.
/// Only the server's answer for this spot locks a service: before it loads, or when it fails, everything stays as it was.
public enum ServiceGate {
    public static func closed(_ state: ServiceState?, loaded: Bool) -> Bool {
        guard loaded, let state else { return false }
        return state.state == "LOCKED" || state.state == "SOON"
    }
}
