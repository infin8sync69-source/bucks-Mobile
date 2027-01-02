package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PresenceBeatTest {
    @Test fun oneMissIsQuiet() {
        val b = PresenceBeat()
        assertNull(b.result(false)); assertNull(b.result(true))
    }
    @Test fun secondMissInARowWarnsOnce() {
        val b = PresenceBeat()
        assertNull(b.result(false))
        assertEquals(PresenceBeat.Event.LOST, b.result(false))
        assertNull(b.result(false)); assertNull(b.result(false))
    }
    @Test fun recoveryAfterWarningIsSaid() {
        val b = PresenceBeat()
        b.result(false); b.result(false)
        assertEquals(PresenceBeat.Event.BACK, b.result(true))
        assertNull(b.result(true))
    }
    @Test fun aNewOutageWarnsAgain() {
        val b = PresenceBeat()
        b.result(false); b.result(false); b.result(true)
        assertNull(b.result(false))
        assertEquals(PresenceBeat.Event.LOST, b.result(false))
    }
    @Test fun missesSplitBySuccessDontAddUp() {
        val b = PresenceBeat()
        assertNull(b.result(false)); assertNull(b.result(true)); assertNull(b.result(false))
    }
}
