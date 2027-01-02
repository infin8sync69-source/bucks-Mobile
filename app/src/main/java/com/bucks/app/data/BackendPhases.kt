package com.bucks.app.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/*
 * Calls for backend Phase 1b, Phase 2 and global (branch claude/backend-phases-81f119, docs/backend/PHASE_1b.md, PHASE_2.md, GLOBAL.md).
 * None of these functions is on the live database yet, so every group sits behind its own switch in the `settings` table, off when the
 * row is missing (value >= 1 = on). Each switch is independent of the glass UI switch. Where a switched-on call still fails (the function
 * is missing, or the server refuses), the caller falls back to today's call: feed_synced, explore, search_listings, listing_syncs.
 */

private val pdb get() = Backend.client.postgrest

/** One switch per group of new calls (settings rows `app_<name>`). Read after sign-in; the UI reads them as state. */
object Features {
    const val FEED_V2 = "app_feed_v2"            // Phase 1b B1/B2: synced-only Feed with sort and kind
    const val EXPLORE_V2 = "app_explore_v2"      // Phase 1b B3: Explore Nearby, Popular near you
    const val SEARCH_V2 = "app_search_v2"        // Phase 1b D1/D3/D4: search sections, Open now
    const val SOCIAL_PREFS = "app_social_prefs"  // Phase 1b B4/D1: auto-accept syncs, personalised order
    const val PAGE_SYNC = "app_page_sync"        // Phase 1b B4: page sync requests and approval
    const val PERSON_TRUST = "app_person_trust"  // Phase 1b B5: a person's % recommend, shops rate buyers
    const val BOOKINGS = "app_bookings"          // Phase 2: book with offers (people, goods, rent, equipment)
    const val FLEET = "app_fleet"                // Phase 2: vehicle uses, areas, prices, jobs, fleet dashboard
    const val COUNTRIES = "app_countries"        // Global: countries, currencies, address formats
    val ALL = listOf(FEED_V2, EXPLORE_V2, SEARCH_V2, SOCIAL_PREFS, PAGE_SYNC, PERSON_TRUST, BOOKINGS, FLEET, COUNTRIES) + SocialWave.ALL + ScamShield.SWITCH + Translate.SWITCHES + NudityRules.SWITCH + com.bucks.app.data.e2ee.E2ee.SWITCH

    var on by mutableStateOf<Set<String>>(emptySet()); private set
    fun has(key: String) = key in on

    @Serializable private data class Row(val key: String, val value: Double)
    suspend fun refresh() {
        on = runCatching { pdb.from("settings").select { filter { isIn("key", ALL) } }.decodeList<Row>().filter { it.value >= 1 }.map { it.key }.toSet() }
            .getOrDefault(emptySet())
    }
    fun signedOut() { on = emptySet() }
}

/** True when the error says the function isn't on the server (PostgREST PGRST202 / "Could not find the function"). */
fun Throwable.isMissingFunction(): Boolean = (message ?: "").let { it.contains("PGRST202") || it.contains("Could not find the function", true) }

// ===================================== Phase 1b =====================================

/** Explore row from explore_v2: explore()'s columns + why it is shown + distance. */
@Serializable data class ExploreRow(
    val id: String, @SerialName("author_id") val authorId: String, @SerialName("author_name") val authorName: String = "", @SerialName("author_code") val authorCode: String = "",
    @SerialName("listing_id") val listingId: String? = null, @SerialName("listing_title") val listingTitle: String? = null, val body: String = "",
    val media: kotlinx.serialization.json.JsonArray = kotlinx.serialization.json.JsonArray(emptyList()), val visibility: String = "PUBLIC", val area: String = "",
    val up: Int = 0, val down: Int = 0, val comments: Int = 0, @SerialName("my_vote") val myVote: Int? = null, @SerialName("created_at") val createdAt: String,
    val synced: Boolean = false, val recommenders: Int = 0, @SerialName("recommender_name") val recommenderName: String? = null,
    val reason: String = "PUBLIC", @SerialName("distance_m") val distanceM: Double? = null) {
    fun toFeedRow() = FeedRow(id, authorId, authorName, authorCode, listingId, listingTitle, body, media, visibility, area, up, down, comments, myVote, createdAt, synced, recommenders, recommenderName)
}
@Serializable data class PopularPage(val id: String, val kind: String, val title: String, val category: String = "", val area: String = "",
    @SerialName("photo_url") val photoUrl: String? = null, @SerialName("trust_up") val trustUp: Int = 0, @SerialName("trust_down") val trustDown: Int = 0,
    @SerialName("distance_m") val distanceM: Double? = null)
@Serializable data class SocialPrefs(@SerialName("sync_auto_accept") val syncAutoAccept: Boolean = false, val personalise: Boolean = true, @SerialName("can_change") val canChange: Boolean = true)
@Serializable data class PersonTrust(val up: Int = 0, val down: Int = 0, val votes: Int = 0, val pct: Int? = null, val shown: Boolean = false)
@Serializable data class PageSyncRequest(@SerialName("profile_id") val profileId: String, val name: String = "", @SerialName("short_code") val shortCode: String = "",
    @SerialName("photo_url") val photoUrl: String? = null, val area: String = "", @SerialName("requested_at") val requestedAt: String = "")
@Serializable data class MyPageSyncRequest(@SerialName("listing_id") val listingId: String, val title: String = "", val kind: String = "",
    @SerialName("photo_url") val photoUrl: String? = null, @SerialName("requested_at") val requestedAt: String = "")
/** search_v2 row: search_listings' row + section (LOCAL / SHIPS), synced recommenders, why it ranks. */
@Serializable data class SearchV2Row(val id: String, val kind: String, val title: String, val category: String = "", val description: String = "",
    @SerialName("photo_url") val photoUrl: String? = null, val area: String = "", val online: Boolean = false, @SerialName("trust_up") val trustUp: Int = 0,
    @SerialName("trust_down") val trustDown: Int = 0, val details: JsonObject = JsonObject(emptyMap()), @SerialName("distance_m") val distanceM: Double = 0.0,
    @SerialName("matched_item") val matchedItem: String? = null, @SerialName("min_price") val minPrice: Int? = null, @SerialName("type_key") val typeKey: String? = null,
    @SerialName("group_key") val groupKey: String? = null, @SerialName("owner_id") val ownerId: String? = null, @SerialName("owner_name") val ownerName: String? = null,
    @SerialName("matched_price") val matchedPrice: Int? = null, val section: String = "LOCAL", @SerialName("synced_recommenders") val syncedRecommenders: Int = 0,
    val personalised: Boolean = false, val rank: Int = 0, val why: List<String> = emptyList()) {
    fun toHit() = SearchHit(id, kind, title, category, description, photoUrl, area, online, trustUp, trustDown, details, distanceM, matchedItem, minPrice, typeKey, groupKey, ownerId, ownerName, matchedPrice)
}

object Phase1b {
    /** Feed B1/B2: only me and who I sync with. [sort] NEWEST | RECOMMENDED; [kind] ALL | VIDEO | IMAGE | FILE. */
    suspend fun feedV2(sort: String, kind: String, beforeIso: String?, offset: Int, lim: Int = 30): List<FeedRow> =
        pdb.rpc("feed_v2", buildJsonObject { put("p_sort", sort); put("p_kind", kind); beforeIso?.let { put("before", it) }; put("p_offset", offset); put("lim", lim) }).decodeList()
    /** Explore B3: [scope] RECOMMENDED | NEARBY | POPULAR. */
    suspend fun exploreV2(scope: String, kind: String, q: String?, at: LatLng?, sort: String = "RECOMMENDED", offset: Int = 0, lim: Int = 60): List<ExploreRow> =
        pdb.rpc("explore_v2", buildJsonObject { put("p_scope", scope); put("p_kind", kind); q?.takeIf { it.isNotBlank() }?.let { put("q", it.trim()) }
            at?.let { put("lat", it.lat); put("lng", it.lng) }; put("p_sort", sort); put("p_offset", offset); put("lim", lim) }).decodeList()
    suspend fun popularPagesNear(at: LatLng, radiusM: Int = 15000, lim: Int = 20): List<PopularPage> =
        pdb.rpc("popular_pages_near", buildJsonObject { put("lat", at.lat); put("lng", at.lng); put("radius_m", radiusM); put("lim", lim) }).decodeList()
    suspend fun mySocialPrefs(): SocialPrefs? = pdb.rpc("my_social_prefs").decodeList<SocialPrefs>().firstOrNull()
    suspend fun setSocialPrefs(autoAccept: Boolean? = null, personalise: Boolean? = null): SocialPrefs? =
        pdb.rpc("set_social_prefs", buildJsonObject { autoAccept?.let { put("p_sync_auto_accept", it) }; personalise?.let { put("p_personalise", it) } }).decodeList<SocialPrefs>().firstOrNull()
    suspend fun syncPage(listing: String): String = text(pdb.rpc("sync_page", buildJsonObject { put("p_listing", listing) }).data)
    suspend fun unsyncPage(listing: String) { pdb.rpc("unsync_page", buildJsonObject { put("p_listing", listing) }) }
    suspend fun pageSyncState(listing: String): String = text(pdb.rpc("page_sync_state", buildJsonObject { put("p_listing", listing) }).data)
    suspend fun myPageSyncRequests(): List<MyPageSyncRequest> = pdb.rpc("my_page_sync_requests").decodeList()
    suspend fun pageSyncRequests(listing: String): List<PageSyncRequest> = pdb.rpc("page_sync_requests", buildJsonObject { put("p_listing", listing) }).decodeList()
    suspend fun respondPageSync(listing: String, profile: String, accept: Boolean): String =
        text(pdb.rpc("respond_page_sync", buildJsonObject { put("p_listing", listing); put("p_profile", profile); put("p_accept", accept) }).data)
    suspend fun setPageSyncApproval(listing: String, mode: String): String = text(pdb.rpc("set_page_sync_approval", buildJsonObject { put("p_listing", listing); put("p_mode", mode) }).data)
    /** listings.sync_approval (AUTO | MANUAL); null before Phase 1b is on the server. */
    suspend fun pageSyncApproval(listing: String): String? = pdb.from("listings").select { filter { eq("id", listing) } }.decodeList<JsonObject>().firstOrNull()
        ?.get("sync_approval")?.let { (it as? JsonPrimitive)?.content }
    suspend fun personTrust(profile: String): PersonTrust? = pdb.rpc("person_trust", buildJsonObject { put("p_profile", profile) }).decodeList<PersonTrust>().firstOrNull()
    suspend fun rateBuyer(order: String, vote: Int, comment: String, reason: String?) {
        pdb.rpc("rate_buyer", buildJsonObject { put("p_order", order); put("p_vote", vote); put("p_comment", comment); reason?.let { put("p_reason", it) } })
    }
    suspend fun searchV2(q: String, at: LatLng, radiusM: Int = 10_000, kinds: List<String>? = null, services: List<String>? = null, openNow: Boolean = false): List<SearchV2Row> =
        pdb.rpc("search_v2", buildJsonObject { put("q", q); put("lat", at.lat); put("lng", at.lng); put("radius_m", radiusM); put("p_open_now", openNow)
            kinds?.let { k -> put("kinds", buildJsonArray { k.forEach { add(JsonPrimitive(it)) } }) }
            services?.let { s -> put("services", buildJsonArray { s.forEach { add(JsonPrimitive(it)) } }) } }).decodeList()
}

/** A scalar RPC result ("ACCEPTED", "\"PENDING\"") as plain text. */
internal fun text(raw: String): String = raw.trim().trim('"')

// ===================================== Phase 2 =====================================

@Serializable data class Booking(val id: String, @SerialName("customer_id") val customerId: String = "", val use: String = "GOODS", val kinds: List<String>? = null,
    @SerialName("pickup_label") val pickupLabel: String = "", @SerialName("pickup_country") val pickupCountry: String = "IN", @SerialName("drop_label") val dropLabel: String = "",
    @SerialName("drop_country") val dropCountry: String? = null, val km: Double = 0.0, val hours: Double? = null, @SerialName("scheduled_at") val scheduledAt: String? = null,
    val passengers: Int? = null, val goods: JsonObject = JsonObject(emptyMap()), val photos: List<String> = emptyList(), @SerialName("loading_help") val loadingHelp: Boolean = false,
    val helpers: Int = 0, val notes: String = "", val currency: String = "INR", val status: String = "OPEN", @SerialName("vehicle_id") val vehicleId: String? = null,
    @SerialName("owner_id") val ownerId: String? = null, @SerialName("driver_id") val driverId: String? = null, val price: Double? = null,
    @SerialName("price_parts") val priceParts: JsonElement? = null, @SerialName("respond_by") val respondBy: String? = null, @SerialName("wait_min") val waitMin: Int = 0,
    val tolls: Double = 0.0, @SerialName("final_price") val finalPrice: Double? = null, @SerialName("cancelled_by") val cancelledBy: String? = null,
    @SerialName("expires_at") val expiresAt: String? = null, @SerialName("created_at") val createdAt: String = "")
@Serializable data class BookingOffer(@SerialName("vehicle_id") val vehicleId: String, val kind: String = "", val model: String = "", val seats: Int? = null,
    @SerialName("capacity_kg") val capacityKg: Int? = null, @SerialName("owner_id") val ownerId: String = "", @SerialName("owner_name") val ownerName: String = "",
    @SerialName("owner_trust_up") val ownerTrustUp: Int = 0, @SerialName("owner_trust_down") val ownerTrustDown: Int = 0, @SerialName("area_label") val areaLabel: String = "",
    val scope: String = "CITY", val currency: String = "INR", val price: Double = 0.0, val parts: JsonElement? = null, @SerialName("distance_m") val distanceM: Double? = null,
    val best: Boolean = false, @SerialName("rate_id") val rateId: String? = null)
@Serializable data class VehicleJob(val id: String, @SerialName("vehicle_id") val vehicleId: String? = null, val plate: String = "", val status: String = "",
    val use: String = "", @SerialName("customer_name") val customerName: String = "", @SerialName("pickup_label") val pickupLabel: String = "",
    @SerialName("drop_label") val dropLabel: String = "", val km: Double = 0.0, val hours: Double? = null, @SerialName("scheduled_at") val scheduledAt: String? = null,
    val passengers: Int? = null, val goods: JsonObject = JsonObject(emptyMap()), val photos: List<String> = emptyList(), @SerialName("loading_help") val loadingHelp: Boolean = false,
    val helpers: Int = 0, val notes: String = "", val currency: String = "INR", val price: Double? = null, @SerialName("final_price") val finalPrice: Double? = null,
    @SerialName("respond_by") val respondBy: String? = null, @SerialName("driver_id") val driverId: String? = null, @SerialName("created_at") val createdAt: String = "")
@Serializable data class VehicleArea(val id: String, @SerialName("vehicle_id") val vehicleId: String = "", val label: String = "", @SerialName("radius_m") val radiusM: Int = 10000,
    val scope: String = "CITY", val countries: List<String> = listOf("IN"), val tz: String = "Asia/Kolkata", val active: Boolean = true)
@Serializable data class VehicleRate(val id: String, @SerialName("vehicle_id") val vehicleId: String = "", val use: String = "", @SerialName("area_id") val areaId: String? = null,
    val currency: String = "INR", val base: Double = 0.0, @SerialName("per_km") val perKm: Double = 0.0, @SerialName("per_hour") val perHour: Double = 0.0,
    @SerialName("per_day") val perDay: Double = 0.0, @SerialName("min_fare") val minFare: Double = 0.0, @SerialName("wait_per_min") val waitPerMin: Double = 0.0,
    @SerialName("night_pct") val nightPct: Double = 0.0, @SerialName("empty_return_pct") val emptyReturnPct: Double = 0.0,
    @SerialName("tolls_to_customer") val tollsToCustomer: Boolean = false, val active: Boolean = true)
@Serializable data class RatePreview(val currency: String = "INR", val price: Double? = null, val parts: JsonElement? = null)
@Serializable data class FleetVehicle(val id: String, val kind: String = "", val model: String = "", val plate: String = "", val status: String = "",
    val uses: List<String> = emptyList(), val seats: Int? = null, @SerialName("capacity_kg") val capacityKg: Int? = null, val areas: Int = 0, val rates: Int = 0,
    val online: Boolean = false, val drivers: Int = 0, @SerialName("jobs_30d") val jobs30d: Int = 0, @SerialName("earned_30d") val earned30d: JsonElement? = null)
@Serializable data class FleetDriver(@SerialName("profile_id") val profileId: String, val name: String = "", @SerialName("vehicle_id") val vehicleId: String = "",
    val plate: String = "", val role: String = "", val online: Boolean = false, @SerialName("jobs_30d") val jobs30d: Int = 0, @SerialName("earned_30d") val earned30d: JsonElement? = null)
@Serializable data class FleetJob(val source: String = "", val id: String, @SerialName("vehicle_id") val vehicleId: String? = null, val plate: String = "",
    @SerialName("driver_id") val driverId: String? = null, @SerialName("driver_name") val driverName: String? = null, val status: String = "", val km: Double? = null,
    val amount: Double? = null, val currency: String = "INR", val at: String = "")
@Serializable data class FleetPayout(@SerialName("vehicle_id") val vehicleId: String, val plate: String = "", @SerialName("driver_id") val driverId: String? = null,
    @SerialName("driver_name") val driverName: String? = null, val currency: String = "INR", val jobs: Int = 0, val gross: Double = 0.0)

/** What a customer describes for a booking (create_booking's jsonb). */
data class BookingDraft(val use: String, val kinds: List<String>, val pickup: Pair<LatLng, String>, val drop: Pair<LatLng, String>?, val km: Double?, val hours: Double?,
    val scheduledAt: String?, val passengers: Int?, val goodsSize: String?, val goodsKg: Int?, val goodsWhat: String, val loadingHelp: Boolean, val helpers: Int, val notes: String,
    val pickupCountry: String = "IN", val dropCountry: String? = null)

object Phase2 {
    val USES = listOf("PEOPLE", "GOODS", "RENT", "EQUIPMENT")
    /** vehicle_kinds() as the server lists it; the same list is used offline. */
    val KINDS = listOf("BIKE", "AUTO", "CAB", "CARGO_BIKE", "MINI_TRUCK", "PICKUP", "TRUCK", "TRAILER", "TRACTOR", "TOW_TRUCK", "CRANE", "AMBULANCE", "BUS", "SUV_VAN", "OTHER")

    suspend fun createBooking(d: BookingDraft): Booking = pdb.rpc("create_booking", buildJsonObject {
        put("p", buildJsonObject {
            put("use", d.use); put("kinds", buildJsonArray { d.kinds.forEach { add(JsonPrimitive(it)) } })
            put("pickup", buildJsonObject { put("lat", d.pickup.first.lat); put("lng", d.pickup.first.lng); put("label", d.pickup.second.take(120)); put("country", d.pickupCountry) })
            d.drop?.let { (at, label) -> put("drop", buildJsonObject { put("lat", at.lat); put("lng", at.lng); put("label", label.take(120)); put("country", d.dropCountry ?: d.pickupCountry) }) }
            d.km?.let { put("km", it) }; d.hours?.let { put("hours", it) }; d.scheduledAt?.let { put("scheduled_at", it) }; d.passengers?.let { put("passengers", it) }
            if (d.goodsSize != null || d.goodsKg != null || d.goodsWhat.isNotBlank()) put("goods", buildJsonObject { d.goodsSize?.let { put("size", it) }; d.goodsKg?.let { put("weight_kg", it) }; put("description", d.goodsWhat.take(300)) })
            put("loading_help", d.loadingHelp); put("helpers", d.helpers); put("notes", d.notes.take(500))
        })
    }).decodeAs()
    suspend fun offers(booking: String): List<BookingOffer> = pdb.rpc("booking_offers", buildJsonObject { put("p_booking", booking) }).decodeList()
    suspend fun chooseOffer(booking: String, vehicle: String?): Booking = pdb.rpc("choose_offer", buildJsonObject { put("p_booking", booking); put("p_vehicle", vehicle?.let { JsonPrimitive(it) } ?: JsonNull) }).decodeAs()
    suspend fun cancelBooking(booking: String): Booking = pdb.rpc("cancel_booking", buildJsonObject { put("p_booking", booking) }).decodeAs()
    suspend fun myBookings(): List<Booking> = pdb.rpc("my_bookings").decodeList()
    suspend fun contact(booking: String): String? = text(pdb.rpc("contact_for_booking", buildJsonObject { put("p_booking", booking) }).data).takeIf { it.isNotBlank() && it != "null" }
    suspend fun rateBooking(booking: String, vote: Int, comment: String, reason: String?) {
        pdb.rpc("rate_booking", buildJsonObject { put("p_booking", booking); put("p_vote", vote); put("p_comment", comment); reason?.let { put("p_reason", it) } })
    }
    suspend fun vehicleBookings(): List<VehicleJob> = pdb.rpc("vehicle_bookings").decodeList()
    suspend fun respond(booking: String, accept: Boolean, driver: String?): Booking =
        pdb.rpc("respond_booking", buildJsonObject { put("p_booking", booking); put("p_accept", accept); put("p_driver", driver?.let { JsonPrimitive(it) } ?: JsonNull) }).decodeAs()
    suspend fun start(booking: String): Booking = pdb.rpc("start_booking", buildJsonObject { put("p_booking", booking) }).decodeAs()
    suspend fun complete(booking: String, waitMin: Int, tolls: Double): Booking =
        pdb.rpc("complete_booking", buildJsonObject { put("p_booking", booking); put("p_wait_min", waitMin); put("p_tolls", tolls) }).decodeAs()

    // owner: vehicle profile, areas, prices
    suspend fun setVehicleProfile(vehicle: String, uses: List<String>?, seats: Int?, capacityKg: Int?, body: String?) {
        pdb.rpc("set_vehicle_profile", buildJsonObject { put("p_vehicle", vehicle); uses?.let { u -> put("p_uses", buildJsonArray { u.forEach { add(JsonPrimitive(it)) } }) }
            seats?.let { put("p_seats", it) }; capacityKg?.let { put("p_capacity_kg", it) }; body?.let { put("p_body", it) } })
    }
    suspend fun areas(vehicle: String): List<VehicleArea> = pdb.from("vehicle_areas").select { filter { eq("vehicle_id", vehicle) } }.decodeList()
    suspend fun setArea(vehicle: String, at: LatLng, radiusM: Int, scope: String, label: String, countries: List<String> = listOf("IN"), tz: String = "Asia/Kolkata", id: String? = null): String =
        text(pdb.rpc("set_vehicle_area", buildJsonObject { put("p_vehicle", vehicle); put("p_lat", at.lat); put("p_lng", at.lng); put("p_radius_m", radiusM); put("p_scope", scope)
            put("p_label", label.take(60)); put("p_countries", buildJsonArray { countries.forEach { add(JsonPrimitive(it)) } }); put("p_tz", tz); id?.let { put("p_id", it) } }).data)
    suspend fun deleteArea(id: String) { pdb.rpc("delete_vehicle_area", buildJsonObject { put("p_area", id) }) }
    suspend fun rates(vehicle: String): List<VehicleRate> = pdb.from("vehicle_rates").select { filter { eq("vehicle_id", vehicle) } }.decodeList()
    suspend fun setRate(vehicle: String, r: VehicleRate): String = text(pdb.rpc("set_vehicle_rate", buildJsonObject { put("p_vehicle", vehicle)
        put("p_rate", buildJsonObject { put("use", r.use); r.areaId?.let { put("area_id", it) }; put("currency", r.currency); put("base", r.base); put("per_km", r.perKm)
            put("per_hour", r.perHour); put("per_day", r.perDay); put("min_fare", r.minFare); put("wait_per_min", r.waitPerMin); put("night_pct", r.nightPct)
            put("empty_return_pct", r.emptyReturnPct); put("tolls_to_customer", r.tollsToCustomer); put("active", r.active) }) }).data)
    suspend fun deleteRate(id: String) { pdb.rpc("delete_vehicle_rate", buildJsonObject { put("p_rate", id) }) }
    suspend fun previewRate(rate: String, km: Double = 10.0, hours: Double = 1.0): RatePreview? =
        pdb.rpc("preview_rate", buildJsonObject { put("p_rate", rate); put("p_km", km); put("p_hours", hours) }).decodeList<RatePreview>().firstOrNull()

    // fleet dashboard
    suspend fun fleetVehicles(): List<FleetVehicle> = pdb.rpc("fleet_vehicles").decodeList()
    suspend fun fleetDrivers(): List<FleetDriver> = pdb.rpc("fleet_drivers").decodeList()
    suspend fun fleetJobs(): List<FleetJob> = pdb.rpc("fleet_jobs").decodeList()
    suspend fun fleetPayouts(): List<FleetPayout> = pdb.rpc("fleet_payouts").decodeList()
}

/** {"INR": 1090.00, "AED": 40} as display text, one amount per currency. */
fun perCurrency(e: JsonElement?): String = (e as? JsonObject)?.entries?.joinToString(" · ") { (c, v) -> Money.formatIn(c, (v as? JsonPrimitive)?.content?.toDoubleOrNull() ?: 0.0) }.orEmpty()

// ===================================== Global =====================================

@Serializable data class CountryRow(val code: String, val name: String = "", val enabled: Boolean = false, @SerialName("dial_code") val dialCode: String = "",
    val currency: String = "INR", @SerialName("minor_units") val minorUnits: Int = 2, @SerialName("currency_symbol") val currencySymbol: String = "",
    val tz: String = "", @SerialName("address_format") val addressFormat: JsonObject = JsonObject(emptyMap()))

object Global {
    /** Countries that are switched on (only IN today). Cached for the session; null until read. */
    var countries by mutableStateOf<List<CountryRow>?>(null); private set
    suspend fun refresh() { countries = runCatching { pdb.rpc("countries_list").decodeList<CountryRow>() }.getOrNull() }
    fun signedOut() { countries = null }
    fun country(code: String?): CountryRow? = countries?.firstOrNull { it.code == code }
    suspend fun setListingCurrency(listing: String, currency: String): String =
        text(pdb.rpc("set_listing_currency", buildJsonObject { put("p_listing", listing); put("p_currency", currency) }).data)
    /** {ok, e164, country, reason} for a number typed at sign-in, checked after Firebase sign-in (the server can't be asked before). */
    suspend fun signInCheck(phone: String, country: String): JsonObject? =
        runCatching { pdb.rpc("sign_in_check", buildJsonObject { put("p_phone", phone); put("p_country", country) }).decodeAs<JsonObject>() }.getOrNull()
}
