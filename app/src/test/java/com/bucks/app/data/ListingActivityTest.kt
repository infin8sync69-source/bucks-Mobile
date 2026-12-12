package com.bucks.app.data

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Test

/** The Studio's "Needs you" list (QA BUG-075): waiting orders first, then applications, follow requests and documents. */
class ListingActivityTest {
    @Test fun ordersComeFirstThenApplicationsFollowsAndDocuments() {
        val rows = listOf(ListingActivity("a", "Meena Meals", applicationsNew = 1, docsAttention = 1),
                          ListingActivity("b", "Meena Stores", ordersWaiting = 2, followRequests = 3), ListingActivity("c", "Quiet page"))
        assertEquals(listOf(ActivityTodo.Target.ORDERS, ActivityTodo.Target.JOBS, ActivityTodo.Target.PAGE, ActivityTodo.Target.DOCS), rows.todos().map { it.target })
        assertEquals(listOf("b", "a", "b", "a"), rows.todos().map { it.listingId })
    }

    @Test fun decodesTheServerRow() {
        val json = """[{"listing_id":"x","title":"Shop","kind":"BUSINESS","status":"LIVE","online":true,"orders_waiting":2,"orders_active":0,"applications_new":0,"follow_requests":0,"docs_attention":0,"orders_week":5,"sales_week":1200,"recs_week":1,"reviews_up_week":2,"reviews_down_week":0,"last_activity":null}]"""
        val row = Json { ignoreUnknownKeys = true }.decodeFromString<List<ListingActivity>>(json).first()
        assertEquals(2, row.ordersWaiting); assertEquals(1200, row.salesWeek)
    }
}
