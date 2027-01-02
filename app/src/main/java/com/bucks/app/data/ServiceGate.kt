package com.bucks.app.data

/**
 * Whether the Services tab shows a service as not available here yet (QA BUG-079, docs/SERVICES_UNLOCK.md): dimmed with a padlock,
 * opening the lock sheet (Notify me, List it) instead of a search with nothing in it or a ride nobody can take. Same rule as iOS.
 * Only the server's answer for this spot locks a service: before it loads, or when it fails, everything stays as it was.
 */
object ServiceGate {
    fun closed(state: ServiceState?, loaded: Boolean): Boolean = loaded && state != null && (state.state == "LOCKED" || state.state == "SOON")
}
