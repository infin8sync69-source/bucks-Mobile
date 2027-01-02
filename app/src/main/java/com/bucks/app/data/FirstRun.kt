package com.bucks.app.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * First-run guidance (pilot feedback 1, 2, 3, 8, 26 and 30): intro cards before sign-in, a Home tour, a nudge to open a page or add a
 * vehicle, and the launch prompts (update, location, notifications). At most one launch prompt per launch, in this order: update,
 * location, notifications. Then Home has its turn: the tour on the first Home visit (after the launch prompt has closed), or else the
 * nudge when no launch prompt showed. The rules are pure functions here; the screens ask [LaunchPrompt] before showing.
 * iOS: BucksCore/FirstRun.swift.
 */
object FirstRun {
    enum class Prompt { UPDATE, LOCATION, NOTIFICATIONS, TOUR, NUDGE, NONE }

    const val DAY_MS = 86_400_000L
    const val LOCATION_EVERY_DAYS = 3
    const val NUDGE_EVERY_DAYS = 7
    const val NUDGE_MAX_DISMISSALS = 3

    /** The location explainer on launch: never shown yet, or not in the last 3 days. */
    fun locationDue(lastAskedMs: Long, nowMs: Long): Boolean = lastAskedMs <= 0L || nowMs - lastAskedMs >= LOCATION_EVERY_DAYS * DAY_MS

    /** The nudge: for someone with no page and no vehicle, from the second launch, at most once a week, until dismissed 3 times. */
    fun nudgeDue(launches: Int, lastShownMs: Long, dismissals: Int, nowMs: Long, hasPageOrVehicle: Boolean): Boolean =
        !hasPageOrVehicle && launches >= 2 && dismissals < NUDGE_MAX_DISMISSALS && (lastShownMs <= 0L || nowMs - lastShownMs >= NUDGE_EVERY_DAYS * DAY_MS)

    /** The launch prompt, decided once the update check has answered: the first one due, in priority order. */
    fun launchPick(update: Boolean, location: Boolean, notifications: Boolean): Prompt = when {
        update -> Prompt.UPDATE
        location -> Prompt.LOCATION
        notifications -> Prompt.NOTIFICATIONS
        else -> Prompt.NONE
    }

    /** Home's turn, once [launch] is decided: the tour on the first Home visit whatever the launch prompt was; the nudge only when none showed. */
    fun homePick(launch: Prompt, tourSeen: Boolean, nudgeDue: Boolean): Prompt = when {
        !tourSeen -> Prompt.TOUR
        launch == Prompt.NONE && nudgeDue -> Prompt.NUDGE
        else -> Prompt.NONE
    }
}

/** This launch's prompts: null until decided. The screens show theirs only when it is this. */
object LaunchPrompt {
    /** The launch prompt: update, location, notifications or none. */
    var current by mutableStateOf<FirstRun.Prompt?>(null)
    /** Home's turn: the tour or the nudge. */
    var home by mutableStateOf<FirstRun.Prompt?>(null)
    /** Help → "Show the app tour": the tour shows on Home now, whatever this launch already showed. */
    var tourRequested by mutableStateOf(false)
}
