package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Tapping an alert opens the exact person or moment when the row says which. Same cases as iOS's AlertRouteTests. */
class AlertRouteTest {
    private val id = "0190a3f2-1c2d-7e3f-8a9b-0c1d2e3f4a5b"

    @Test fun aSyncAlertOpensThePerson() {
        assertEquals("person/$id", Push.tapRoute("person/$id", "sync"))
    }

    @Test fun aReactionOpensTheAuthorsMoments() {
        assertEquals("moments/$id", Push.tapRoute("moments/$id", "feed"))
    }

    @Test fun anOlderRowFallsBackToItsRoute() {
        assertEquals("sync", Push.tapRoute(null, "sync"))
        assertEquals("post/$id", Push.tapRoute("", "post/$id"))
    }

    @Test fun anUnknownOpenRouteFallsBackToo() {
        assertEquals("sync", Push.tapRoute("somewhere/else", "sync"))
        assertEquals("feed", Push.tapRoute("person/", "feed"))
    }

    @Test fun nothingKnownOpensNothing() {
        assertNull(Push.tapRoute(null, null))
        assertNull(Push.tapRoute("https://evil.example", "javascript:x"))
    }
}
