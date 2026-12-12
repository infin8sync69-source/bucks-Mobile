package com.bucks.app.data

import io.github.jan.supabase.postgrest.postgrest
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** One page I run, as the Studio's Activity section sees it (my_listings_activity, listing_activity.sql): what needs me now and the last 7 days. */
@Serializable data class ListingActivity(
    @SerialName("listing_id") val listingId: String, val title: String = "", val kind: String = "BUSINESS", val status: String = "LIVE", val online: Boolean = false,
    @SerialName("orders_waiting") val ordersWaiting: Int = 0, @SerialName("orders_active") val ordersActive: Int = 0,
    @SerialName("applications_new") val applicationsNew: Int = 0, @SerialName("follow_requests") val followRequests: Int = 0,
    @SerialName("docs_attention") val docsAttention: Int = 0, @SerialName("orders_week") val ordersWeek: Int = 0, @SerialName("sales_week") val salesWeek: Int = 0,
    @SerialName("recs_week") val recsWeek: Int = 0, @SerialName("reviews_up_week") val reviewsUpWeek: Int = 0, @SerialName("reviews_down_week") val reviewsDownWeek: Int = 0,
    @SerialName("last_activity") val lastActivity: String? = null,
)

/** Something that happened on one of my pages (my_listings_feed): ORDER, REVIEW, RECOMMEND, APPLICATION, FOLLOW_REQUEST or DOCUMENT. */
@Serializable data class ActivityEvent(
    val at: String, @SerialName("listing_id") val listingId: String, @SerialName("listing_title") val listingTitle: String = "", val kind: String,
    val ref: String? = null, val who: String? = null, val detail: String? = null, val amount: Int? = null,
)

/** One thing that needs me, worked out from the activity rows: which page, how many, and where it leads. */
data class ActivityTodo(val listingId: String, val title: String, val count: Int, val target: Target) {
    enum class Target { ORDERS, JOBS, PAGE, DOCS }
}

/** Orders first (a customer is waiting), then applications, follow requests and documents; within each, the page with the most. */
fun List<ListingActivity>.todos(): List<ActivityTodo> = flatMap { a ->
    listOf(ActivityTodo(a.listingId, a.title, a.ordersWaiting, ActivityTodo.Target.ORDERS), ActivityTodo(a.listingId, a.title, a.applicationsNew, ActivityTodo.Target.JOBS),
           ActivityTodo(a.listingId, a.title, a.followRequests, ActivityTodo.Target.PAGE), ActivityTodo(a.listingId, a.title, a.docsAttention, ActivityTodo.Target.DOCS)).filter { it.count > 0 }
}.sortedWith(compareBy<ActivityTodo>({ it.target.ordinal }, { -it.count }, { it.title }))

object ActivityApi {
    suspend fun activity(): List<ListingActivity> = Backend.client.postgrest.rpc("my_listings_activity").decodeList()
    suspend fun feed(lim: Int = 30): List<ActivityEvent> = Backend.client.postgrest.rpc("my_listings_feed", buildJsonObject { put("lim", lim) }).decodeList()
}
