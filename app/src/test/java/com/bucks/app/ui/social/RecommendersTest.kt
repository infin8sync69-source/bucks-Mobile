package com.bucks.app.ui.social

import org.junit.Assert.assertEquals
import org.junit.Test

class RecommendersTest {
    @Test fun othersNeverGoBelowZero() {
        assertEquals(2, othersCount(5, 2, true))
        assertEquals(3, othersCount(5, 2, false))
        assertEquals(0, othersCount(1, 2, true))
    }
}
