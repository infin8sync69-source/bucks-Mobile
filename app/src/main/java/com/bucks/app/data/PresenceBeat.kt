package com.bucks.app.data

/**
 * Counts failed presence heartbeats while a driver is online. Presence unseen for 5 minutes drops off the riders' map, and the
 * heartbeat runs once a minute, so after [warnAfter] misses in a row the driver is told (LOST) while there is still time to fix it,
 * and told again (BACK) by the first beat that gets through. One warning per outage. Same rule as iOS BucksCore/PresenceBeat.swift.
 */
class PresenceBeat(private val warnAfter: Int = 2) {
    enum class Event { LOST, BACK }
    private var misses = 0
    private var warned = false

    fun result(ok: Boolean): Event? {
        if (ok) {
            misses = 0
            return if (warned) { warned = false; Event.BACK } else null
        }
        misses++
        if (misses >= warnAfter && !warned) { warned = true; return Event.LOST }
        return null
    }
}
