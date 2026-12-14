package com.bucks.app.data

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Test

/** Choose your ride (ride_picker.sql): what the picker shows for each free auto or cab. */
class RideOptionTest {
    private val json = Json { ignoreUnknownKeys = true }

    @Test fun decodesTheServerRow() {
        val rows = json.decodeFromString<List<RideOption>>("""[{"pick":"5f0c","kind":"CAB","model":"Maruti Dzire","plate":"••3333","up":4,"down":0,"distance_m":1200,"base":20,"per_km":18}]""")
        val o = rows.first()
        assertEquals(VehicleKind.CAB, o.vehicle); assertEquals("••3333", o.plate); assertEquals(1200, o.distanceM); assertEquals(18, o.perKm)
    }

    @Test fun fareRoundsTheDistanceLikeTheServer() {
        val auto = RideOption("p", "AUTO", distanceM = 300, base = 20, perKm = 12)
        assertEquals(106, auto.fare(7.24))   // 7.2 km
        assertEquals(108, auto.fare(7.26))   // 7.3 km
        assertEquals(150, RideOption("p", "CAB", base = 20, perKm = 18).fare(7.2))
    }

    @Test fun distanceAndMinutesAway() {
        assertEquals("300 m", RideOption("p", "AUTO", distanceM = 300).distanceText)
        assertEquals("1.2 km", RideOption("p", "AUTO", distanceM = 1200).distanceText)
        assertEquals(1, RideOption("p", "AUTO", distanceM = 100).minutesAway)
        assertEquals(3, RideOption("p", "AUTO", distanceM = 1200).minutesAway)
    }
}
