package com.bucks.app.ui.social

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Brief 5: the short Explore recommendation pill. Same cases as iOS FeedPolishTests. */
class FeedPolishTest {
    @Test fun oneNamedPersonIsTheirFirstName() {
        assertEquals("Zeenath", FeedPolish.recommendPill("Zeenath Basheer", 1))
        assertEquals("Zeenath", FeedPolish.recommendPill("  Zeenath  ", 1))
    }
    @Test fun moreThanOneAddsTheOthersAsACount() {
        assertEquals("Zeenath +2", FeedPolish.recommendPill("Zeenath Basheer", 3))
        assertEquals("Zeenath +1", FeedPolish.recommendPill("Zeenath", 2))
    }
    @Test fun withoutANameOnlyTheCountShows() {
        assertEquals("3", FeedPolish.recommendPill(null, 3))
        assertEquals("1", FeedPolish.recommendPill("   ", 1))
    }
    @Test fun nobodyMeansNoPill() {
        assertNull(FeedPolish.recommendPill("Zeenath", 0))
        assertNull(FeedPolish.recommendPill(null, -1))
    }
}
