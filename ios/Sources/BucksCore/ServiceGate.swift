import Foundation

/// Whether the Services tab shows a service as not available here yet (QA BUG-079, docs/SERVICES_UNLOCK.md): dimmed with a padlock,
/// opening the lock sheet (Notify me, List it) instead of a search with nothing in it or a ride nobody can take. Same rule as Android.
/// Only the server's answer for this spot locks a service: before it loads, or when it fails, everything stays as it was.
public enum ServiceGate {
    public static func closed(_ state: ServiceState?, loaded: Bool) -> Bool {
        guard loaded, let state else { return false }
        return state.state == "LOCKED" || state.state == "SOON"
    }

    /// What Home's "Book ride" does: book the ride service `key` ("AUTO" or "TAXI"), or, when `closed`, show that service's lock sheet.
    public struct Ride: Equatable {
        public let key: String
        public let closed: Bool
        public init(key: String, closed: Bool) { self.key = key; self.closed = closed }
    }

    /// Home's "Book ride" (QA BUG-079 follow-up). It is locked only when neither Auto nor Cab is open here. When only the kind the
    /// rider last picked (`current`: "AUTO", "TAXI", or anything else for a bike) is closed, it books the other one. Same rule as Android.
    public static func ride(current: String, autoClosed: Bool, cabClosed: Bool) -> Ride {
        if autoClosed && cabClosed { return Ride(key: current == "TAXI" ? "TAXI" : "AUTO", closed: true) }
        if current == "AUTO" && autoClosed { return Ride(key: "TAXI", closed: false) }
        if current == "TAXI" && cabClosed { return Ride(key: "AUTO", closed: false) }
        return Ride(key: current, closed: false)
    }

    /// The lock sheet's explanation. With one provider enough (the pilot) "opens once 1 … are live" read badly. Same copy as Android.
    public static func lockedBody(noun: String, minSupply: Int, radius: String) -> String {
        minSupply == 1
            ? "No \(noun) near you have joined Bucks and been recommended by locals yet. It opens as soon as one within \(radius) of you is live."
            : "Not enough \(noun) near you have joined Bucks and been recommended by locals yet. It opens once \(minSupply) within \(radius) of you are live."
    }
}
