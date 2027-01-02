package com.bucks.app.data

import com.bucks.app.data.FirstRun.Prompt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FirstRunTest {
    private val day = FirstRun.DAY_MS
    private val now = 100 * day

    @Test fun locationExplainerComesBackEveryThreeDays() {
        assertTrue(FirstRun.locationDue(0L, now))
        assertFalse(FirstRun.locationDue(now - 2 * day, now))
        assertTrue(FirstRun.locationDue(now - 3 * day, now))
    }

    @Test fun nudgeWaitsForTheSecondLaunchAndAWeek() {
        assertFalse(FirstRun.nudgeDue(launches = 1, lastShownMs = 0L, dismissals = 0, nowMs = now, hasPageOrVehicle = false))
        assertTrue(FirstRun.nudgeDue(2, 0L, 0, now, false))
        assertFalse(FirstRun.nudgeDue(5, now - 6 * day, 0, now, false))
        assertTrue(FirstRun.nudgeDue(5, now - 7 * day, 0, now, false))
    }

    @Test fun nudgeStopsAfterThreeDismissalsOrOnceThereIsAPageOrVehicle() {
        assertFalse(FirstRun.nudgeDue(9, 0L, 3, now, false))
        assertTrue(FirstRun.nudgeDue(9, 0L, 2, now, false))
        assertFalse(FirstRun.nudgeDue(9, 0L, 0, now, true))
    }

    @Test fun oneLaunchPromptInPriorityOrder() {
        assertEquals(Prompt.UPDATE, FirstRun.launchPick(update = true, location = true, notifications = true))
        assertEquals(Prompt.LOCATION, FirstRun.launchPick(update = false, location = true, notifications = true))
        assertEquals(Prompt.NOTIFICATIONS, FirstRun.launchPick(update = false, location = false, notifications = true))
        assertEquals(Prompt.NONE, FirstRun.launchPick(update = false, location = false, notifications = false))
    }

    @Test fun homeShowsTheTourOnTheFirstVisitWhateverTheLaunchPrompt() {
        assertEquals(Prompt.TOUR, FirstRun.homePick(Prompt.LOCATION, tourSeen = false, nudgeDue = false))
        assertEquals(Prompt.TOUR, FirstRun.homePick(Prompt.NONE, tourSeen = false, nudgeDue = true))
    }

    @Test fun theNudgeWaitsForALaunchWithNoOtherPrompt() {
        assertEquals(Prompt.NUDGE, FirstRun.homePick(Prompt.NONE, tourSeen = true, nudgeDue = true))
        assertEquals(Prompt.NONE, FirstRun.homePick(Prompt.NOTIFICATIONS, tourSeen = true, nudgeDue = true))
        assertEquals(Prompt.NONE, FirstRun.homePick(Prompt.NONE, tourSeen = true, nudgeDue = false))
    }
}
