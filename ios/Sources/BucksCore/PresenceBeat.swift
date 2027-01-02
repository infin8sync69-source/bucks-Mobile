import Foundation

/// Counts failed presence heartbeats while a driver is online. Presence unseen for 5 minutes drops off the riders' map, and the
/// heartbeat runs once a minute, so after `warnAfter` misses in a row the driver is told (`.lost`) while there is still time to fix it,
/// and told again (`.back`) by the first beat that gets through. One warning per outage. Same rule as Android data/PresenceBeat.kt.
public struct PresenceBeat: Sendable {
    public enum Event: Equatable, Sendable { case lost, back }
    private let warnAfter: Int
    private var misses = 0
    private var warned = false

    public init(warnAfter: Int = 2) { self.warnAfter = warnAfter }

    public mutating func result(_ ok: Bool) -> Event? {
        if ok {
            misses = 0
            if warned { warned = false; return .back }
            return nil
        }
        misses += 1
        if misses >= warnAfter && !warned { warned = true; return .lost }
        return nil
    }
}
