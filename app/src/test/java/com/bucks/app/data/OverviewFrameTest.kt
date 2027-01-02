package com.bucks.app.data

import com.bucks.app.ui.components.pinLetter
import org.junit.Assert.assertEquals
import org.junit.Test

class OverviewFrameTest {
    private val gonikoppal = LatLng(12.186, 75.926)
    private val virajpet = LatLng(12.196, 75.804)
    private val kochi = LatLng(10.159, 76.404)
    private val pune = LatLng(18.559, 73.787)
    private val mountainView = LatLng(37.422, -122.084)

    @Test fun keepsEveryPageAcrossIndia() {
        val pts = listOf(gonikoppal, virajpet, kochi, pune)
        assertEquals(pts, overviewFrame(pts))
    }

    @Test fun leavesOutOnePageOnAnotherContinent() {
        val pts = listOf(gonikoppal, virajpet, kochi, pune, mountainView)
        assertEquals(listOf(gonikoppal, virajpet, kochi, pune), overviewFrame(pts))
    }

    @Test fun keepsEverythingWhenThePagesAreSplitEvenly() {
        val pts = listOf(gonikoppal, virajpet, mountainView, LatLng(37.4, -122.1))
        assertEquals(pts, overviewFrame(pts))
    }

    @Test fun twoOrFewerPointsAreKeptAsTheyAre() {
        assertEquals(listOf(gonikoppal, mountainView), overviewFrame(listOf(gonikoppal, mountainView)))
        assertEquals(emptyList<LatLng>(), overviewFrame(emptyList()))
    }

    @Test fun pinLetterIsTheFirstLetterOrDigit() {
        assertEquals("H", pinLetter("hill view bakery"))
        assertEquals("7", pinLetter("  7 Hills Cafe"))
        assertEquals("ക", pinLetter("(കട)"))
        assertEquals("•", pinLetter("  --  "))
    }
}
