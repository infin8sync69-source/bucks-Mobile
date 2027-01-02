package com.bucks.app.data

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ServiceGateTest {
    private fun st(state: String) = ServiceState("FOOD", "Food", state = state)

    @Test fun lockedAndSoonAreClosed() {
        assertTrue(ServiceGate.closed(st("LOCKED"), loaded = true))
        assertTrue(ServiceGate.closed(st("SOON"), loaded = true))
    }

    @Test fun openAndQuietStayOpen() {
        assertFalse(ServiceGate.closed(st("OPEN"), loaded = true))
        assertFalse(ServiceGate.closed(st("QUIET"), loaded = true))
    }

    @Test fun nothingLocksBeforeTheServerAnswers() {
        assertFalse(ServiceGate.closed(st("LOCKED"), loaded = false))
        assertFalse(ServiceGate.closed(null, loaded = true))
    }
}
