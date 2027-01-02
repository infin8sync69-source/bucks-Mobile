package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Same cases as iOS ExplorePeopleTests. */
class ExplorePeopleTest {
    private fun p(id: String, mutual: Int = 0) = PersonSuggestion(id, "Name $id", "CODE$id", mutual = mutual)
    private val list = (1..9).map { p("u$it") }

    @Test fun adultsWithFewSyncsSeeUpToSix() {
        assertEquals((1..6).map { "u$it" }, ExplorePeople.pick(list, "ADULT", emptySet(), emptySet()).map { it.id })
    }
    @Test fun minorsAndUnknownAgesSeeNone() {
        assertTrue(ExplorePeople.pick(list, "TEEN", emptySet(), emptySet()).isEmpty())
        assertTrue(ExplorePeople.pick(list, "CHILD", emptySet(), emptySet()).isEmpty())
        assertTrue(ExplorePeople.pick(list, "UNKNOWN", emptySet(), emptySet()).isEmpty())
    }
    @Test fun fiveSyncsHideTheRow() {
        assertEquals(6, ExplorePeople.pick(list, "ADULT", setOf("a", "b", "c", "d"), emptySet()).size)
        assertTrue(ExplorePeople.pick(list, "ADULT", setOf("a", "b", "c", "d", "e"), emptySet()).isEmpty())
    }
    @Test fun syncedAndNotNowAreLeftOutInOrder() {
        assertEquals(listOf("u1", "u4", "u5", "u6", "u7", "u8"), ExplorePeople.pick(list, "ADULT", setOf("u2"), setOf("u3")).map { it.id })
    }
    @Test fun duplicatesShowOnce() {
        assertEquals(listOf("u1", "u2"), ExplorePeople.pick(listOf(p("u1"), p("u1"), p("u2")), "ADULT", emptySet(), emptySet()).map { it.id })
    }
}
