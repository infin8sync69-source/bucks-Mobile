package com.bucks.app.data

import org.junit.Assert.assertEquals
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

    @Test fun bookRideLocksOnlyWhenNoRideIsOpen() {
        assertEquals(ServiceGate.Ride("AUTO", closed = true), ServiceGate.ride("AUTO", autoClosed = true, cabClosed = true))
        assertEquals(ServiceGate.Ride("TAXI", closed = true), ServiceGate.ride("TAXI", autoClosed = true, cabClosed = true))
        assertEquals(ServiceGate.Ride("AUTO", closed = true), ServiceGate.ride("BIKE", autoClosed = true, cabClosed = true))
    }

    @Test fun bookRideSwitchesToTheKindThatIsOpen() {
        assertEquals(ServiceGate.Ride("TAXI", closed = false), ServiceGate.ride("AUTO", autoClosed = true, cabClosed = false))
        assertEquals(ServiceGate.Ride("AUTO", closed = false), ServiceGate.ride("TAXI", autoClosed = false, cabClosed = true))
        assertEquals(ServiceGate.Ride("AUTO", closed = false), ServiceGate.ride("AUTO", autoClosed = false, cabClosed = false))
        assertEquals(ServiceGate.Ride("BIKE", closed = false), ServiceGate.ride("BIKE", autoClosed = true, cabClosed = false))
    }

    @Test fun nothingLocksBeforeTheServerAnswers() {
        assertFalse(ServiceGate.closed(st("LOCKED"), loaded = false))
        assertFalse(ServiceGate.closed(null, loaded = true))
    }
}
