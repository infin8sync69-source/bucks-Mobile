package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.ZoneId

/** Social wave 1, Brief 3: the rules of a plan. Same cases as iOS's PlansTests. */
class PlansTest {
    private val now = Instant.parse("2027-01-01T10:00:00Z")
    private val later = Instant.parse("2027-01-02T14:00:00Z")   // Sat 2 Jan, 7:30 PM in India
    private val ist = ZoneId.of("Asia/Kolkata")
    private val id = "0B3C5D7E-1111-4222-8333-944455556666"

    @Test fun onlyChatsWithPeopleTakePlans() {
        assertTrue(PlanRules.canPlan("DIRECT")); assertTrue(PlanRules.canPlan("GROUP"))
        assertTrue(!PlanRules.canPlan("LISTING")); assertTrue(!PlanRules.canPlan(null))
    }

    @Test fun aDraftNeedsATitleOneToThreePlacesAndTimesStillToCome() {
        val ok = PlanDraftOption("Asha's Kitchen", later)
        assertNull(PlanRules.problem("Dinner", listOf(ok), now))
        assertEquals(PlanProblem.TITLE, PlanRules.problem("   ", listOf(ok), now))
        assertEquals(PlanProblem.TITLE, PlanRules.problem("x".repeat(81), listOf(ok), now))
        assertNull(PlanRules.problem("x".repeat(80), listOf(ok), now))
        assertEquals(PlanProblem.OPTION_COUNT, PlanRules.problem("Dinner", emptyList(), now))
        assertEquals(PlanProblem.OPTION_COUNT, PlanRules.problem("Dinner", List(4) { ok }, now))
        assertNull(PlanRules.problem("Dinner", List(3) { ok }, now))
        assertEquals(PlanProblem.PLACE, PlanRules.problem("Dinner", listOf(ok, ok.copy(place = "  ")), now))
        assertEquals(PlanProblem.PLACE, PlanRules.problem("Dinner", listOf(ok.copy(place = "p".repeat(121))), now))
        assertEquals(PlanProblem.TIME, PlanRules.problem("Dinner", listOf(ok.copy(at = null)), now))
        assertEquals(PlanProblem.TIME, PlanRules.problem("Dinner", listOf(ok.copy(at = now)), now))
        assertEquals(PlanProblem.TIME, PlanRules.problem("Dinner", listOf(ok.copy(at = now.minusSeconds(60))), now))
        assertEquals(PlanProblem.TIME, PlanRules.problem("Dinner", listOf(ok.copy(at = now.plusSeconds(366L * 86_400))), now))
    }

    @Test fun anOptionSendsOnlyAPlaceATimeAndAPagesOwnPosition() {
        val typed = PlanDraftOption(" Beach ", later).toOption().json()
        assertEquals(setOf("place", "at"), typed.keys)
        assertEquals("Beach", typed["place"].toString().trim('"')); assertEquals("2027-01-02T14:00:00Z", typed["at"].toString().trim('"'))
        val page = PlanDraftOption("Asha's Kitchen", later, listingId = id.lowercase(), listingTitle = "Asha's Kitchen", lat = 12.93, lng = 77.59).toOption().json()
        assertEquals(setOf("place", "at", "listing_id", "lat", "lng"), page.keys)
        // Half a position is never sent.
        assertEquals(setOf("place", "at"), PlanDraftOption("x", later, lat = 12.9).toOption().json().keys)
    }

    @Test fun theFallbackGivesLocalTimesAndTheirZone() {
        val opts = listOf(PlanOption("Asha's Kitchen", later.toString()), PlanOption("Beach", "2027-01-03T03:00:00+00:00"))
        assertEquals("1. Asha's Kitchen · Sat 2 Jan, 7:30 PM\n2. Beach · Sun 3 Jan, 8:30 AM\nTimes are GMT+5:30.", PlanRules.fallback(opts, ist))
        assertEquals("1. Beach · Sat 2 Jan, 2:00 PM\nTimes are GMT.", PlanRules.fallback(listOf(PlanOption("Beach", later.toString())), ZoneId.of("UTC")))
        assertEquals("GMT-5", PlanRules.offsetText(later, ZoneId.of("America/New_York")))
        assertTrue(PlanRules.fallback(List(3) { PlanOption("p".repeat(120), later.toString()) }, ist).length <= 300)
        assertEquals("", PlanRules.fallback(emptyList(), ist))
    }

    @Test fun theServersTimesParse() {
        assertEquals(later, PlanRules.parseInstant("2027-01-02T14:00:00+00:00"))
        assertEquals(later, PlanRules.parseInstant("2027-01-02T19:30:00+05:30"))
        assertEquals(later.plusMillis(123), PlanRules.parseInstant("2027-01-02T14:00:00.123+00:00"))
        assertEquals(later, PlanRules.parseInstant("2027-01-02 14:00:00+00"))
        assertNull(PlanRules.parseInstant("soon")); assertNull(PlanRules.parseInstant(null))
    }

    private fun plan(choice: Int?, cancelled: Boolean = false) = PlanView(id, "c1", "me", "Dinner",
        listOf(PlanOption("A", later.toString()), PlanOption("B", later.plusSeconds(86_400).toString())),
        cancelledAt = if (cancelled) now.toString() else null, myChoice = choice,
        replies = listOf(PlanReply("u1", "Asha", 0), PlanReply("u2", null, 0), PlanReply("u3", null, -1)))

    @Test fun theReminderRingsAnHourBeforeMyPick() {
        assertEquals(later.minusSeconds(3600), PlanRules.reminderAt(later, now))
        assertNull(PlanRules.reminderAt(now.plusSeconds(1800), now))   // less than an hour to go: no reminder
        assertEquals(0 to later.minusSeconds(3600), PlanRules.reminderFor(plan(0), now))
        assertEquals(1 to later.plusSeconds(86_400 - 3600), PlanRules.reminderFor(plan(1), now))
        assertNull(PlanRules.reminderFor(plan(-1), now))               // "Can't"
        assertNull(PlanRules.reminderFor(plan(null), now))             // not answered
        assertNull(PlanRules.reminderFor(plan(0, cancelled = true), now))
        assertNull(PlanRules.reminderFor(plan(2), now))                // no such option
    }

    @Test fun theCardCountsPicksWithoutNames() {
        assertEquals(listOf(2, 0), plan(0).counts)
    }

    @Test fun planLinksOpenThePlan() {
        val l = id.lowercase()
        assertEquals("plan/$l", CardText.routeFor("https://bucks.app/plan/$id"))
        assertEquals("plan/$l", CardText.routeFor("https://www.bucks.app/plan/$l?x=1"))
        assertEquals(l, PlanLink.id("bucks.app/plan/$l"))
        assertEquals("https://bucks.app/plan/$l", PlanLink.url(id))
        assertNull(PlanLink.id("https://bucks.app/plan/nope")); assertNull(PlanLink.id("https://evil.example/plan/$l"))
        assertEquals("c1" to l, PlanLink.fromCardRoute("chat/c1?plan=$l"))
        assertNull(PlanLink.fromCardRoute("chat/c1"))
        assertEquals("plan/$l", Push.safeRoute("plan/$l"))
    }

    @Test fun aPlanCardShowsNoNote() {
        val ref = CardRef("plan", id.lowercase())
        assertEquals("", CardText.note("📅 Plan: Dinner · A · bucks.app/plan/${id.lowercase()}\n1. A · Sat 2 Jan, 7:30 PM", ref))
    }

    @Test fun aPlanLinkOrReminderFocusesItsChatOnce() {
        val m = MessageRow(id = "m1", conversationId = "c1", senderId = "me", body = "x", createdAt = now.toString(),
            card = kotlinx.serialization.json.buildJsonObject { put("kind", kotlinx.serialization.json.JsonPrimitive("plan")); put("id", kotlinx.serialization.json.JsonPrimitive(id.lowercase())) })
        PlanFocus.pending = "c1" to id.lowercase()
        assertNull(com.bucks.app.ui.social.planFocusTarget("c2", listOf(m)))   // another chat leaves it waiting
        assertEquals("m1", com.bucks.app.ui.social.planFocusTarget("c1", listOf(m)))
        assertNull(com.bucks.app.ui.social.planFocusTarget("c1", listOf(m)))   // taken once
    }
}
