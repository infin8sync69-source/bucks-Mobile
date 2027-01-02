package com.bucks.app.data

/**
 * Whether the Services tab shows a service as not available here yet (QA BUG-079, docs/SERVICES_UNLOCK.md): dimmed with a padlock,
 * opening the lock sheet (Notify me, List it) instead of a search with nothing in it or a ride nobody can take. Same rule as iOS.
 * Only the server's answer for this spot locks a service: before it loads, or when it fails, everything stays as it was.
 */
object ServiceGate {
    fun closed(state: ServiceState?, loaded: Boolean): Boolean = loaded && state != null && (state.state == "LOCKED" || state.state == "SOON")

    /** What Home's "Book ride" does: book the ride service [key] ("AUTO" or "TAXI"), or, when [closed], show that service's lock sheet. */
    data class Ride(val key: String, val closed: Boolean)

    /**
     * Home's "Book ride" (QA BUG-079 follow-up). It is locked only when neither Auto nor Cab is open here. When only the kind the
     * rider last picked ([current]: "AUTO", "TAXI", or anything else for a bike) is closed, it books the other one. Same rule as iOS.
     */
    fun ride(current: String, autoClosed: Boolean, cabClosed: Boolean): Ride = when {
        autoClosed && cabClosed -> Ride(if (current == "TAXI") "TAXI" else "AUTO", closed = true)
        current == "AUTO" && autoClosed -> Ride("TAXI", closed = false)
        current == "TAXI" && cabClosed -> Ride("AUTO", closed = false)
        else -> Ride(current, closed = false)
    }
}
