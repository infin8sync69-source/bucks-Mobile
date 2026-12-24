package com.bucks.app.data

import com.bucks.app.BuildConfig
import com.bucks.app.R
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Columns
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * Discover: what Backend.kt lacks for the universal listing profile and cloud search.
 * Sync with a listing (listing_syncs), the public counts a profile shows, a listing's coordinates
 * (through the listing_points view in supabase/migrations/discover.sql) and photo URLs.
 */

/** One row of listing_syncs: [profileId] follows [listingId] (its posts show in their feed). */
@Serializable data class ListingSyncRow(@SerialName("profile_id") val profileId: String, @SerialName("listing_id") val listingId: String)
/** A listing's coordinates as plain numbers (the listing_points view; PostGIS itself comes back as EWKB hex). */
@Serializable data class ListingPoint(val id: String, val lat: Double, val lng: Double)
/** The public numbers on a listing profile, from listing_counts() in supabase/migrations/discover.sql. */
@Serializable data class ListingCounts(val recommendations: Int = 0, val syncs: Int = 0, val members: Int = 0, @SerialName("open_jobs") val openJobs: Int = 0)
@Serializable internal data class RecommenderRow(@SerialName("recommender_id") val recommenderId: String)

// ---------- sync with a listing ----------
/** Listings I follow. */
suspend fun Backend.myListingSyncs(me: String): List<ListingSyncRow> =
    client.postgrest.from("listing_syncs").select { filter { eq("profile_id", me) } }.decodeList()
suspend fun Backend.syncListing(me: String, listingId: String) {
    client.postgrest.from("listing_syncs").insert(buildJsonObject { put("profile_id", me); put("listing_id", listingId) })
}
suspend fun Backend.unsyncListing(me: String, listingId: String) {
    client.postgrest.from("listing_syncs").delete { filter { eq("profile_id", me); eq("listing_id", listingId) } }
}
/** How many people follow a listing (rows are readable by everyone). */
suspend fun Backend.listingSyncCount(listingId: String): Int =
    client.postgrest.from("listing_syncs").select { filter { eq("listing_id", listingId) } }.decodeList<ListingSyncRow>().size

// ---------- public counts ----------
/** How many neighbours recommended a listing in person (recommendations are readable by everyone). */
suspend fun Backend.recommendationCount(listingId: String): Int =
    client.postgrest.from("recommendations").select(Columns.list("recommender_id")) { filter { eq("listing_id", listingId) } }.decodeList<RecommenderRow>().size
/** All four numbers in one call; null when the listing is not visible to me (pending and not mine). */
suspend fun Backend.listingCounts(listingId: String): ListingCounts? =
    client.postgrest.rpc("listing_counts", buildJsonObject { put("p_listing", listingId) }).decodeList<ListingCounts>().firstOrNull()

// ---------- who runs a listing ----------
/** The owner, admins and riders of a listing for its public Team tab (listing_members is readable by everyone; Backend.members is the owner's copy). */
suspend fun Backend.publicMembers(listingId: String): List<MemberRow> =
    client.postgrest.from("listing_members").select { filter { eq("listing_id", listingId) } }.decodeList()

// ---------- where a listing is ----------
/** Where each of [ids] is, in one call (listing_points, so only listings I may see); for search results on the map (QA BUG-072). */
suspend fun Backend.listingPoints(ids: Collection<String>): Map<String, LatLng> =
    if (ids.isEmpty()) emptyMap() else client.postgrest.from("listing_points").select { filter { isIn("id", ids.toList()) } }.decodeList<ListingPoint>().associate { it.id to LatLng(it.lat, it.lng) }
suspend fun Backend.listingPoint(listingId: String): LatLng? =
    client.postgrest.from("listing_points").select { filter { eq("id", listingId) } }.decodeSingleOrNull<ListingPoint>()?.let { LatLng(it.lat, it.lng) }

/** The owner's verified phone when they turned on the Call button (search_quality.sql), else null. */
suspend fun Backend.listingPhone(listingId: String): String? = runCatching {
    client.postgrest.rpc("listing_phone", buildJsonObject { put("p_listing", listingId) })
        .data.trim().trim('"').takeIf { it.isNotBlank() && it != "null" }
}.getOrNull()

// ---------- photos ----------
/** Pure normalizer for listing and product photo references (`http(s)://`, `//host`, storage relative paths, or bare `listing-media` object paths). */
internal fun normalizeListingPhotoUrl(photoUrl: String?, supabaseBaseUrl: String): String? {
    var clean = photoUrl?.trim()?.trim('"', '\'') ?: return null
    if (clean.isBlank() || clean.equals("null", ignoreCase = true)) return null
    clean = clean.replace(" ", "%20")
    if (clean.startsWith("//")) clean = "https:$clean"
    val base = supabaseBaseUrl.trim().trimEnd('/')
    val supabaseHost = base.removePrefix("https://").removePrefix("http://").substringBefore('/')
    if (clean.startsWith("http://", ignoreCase = true)) {
        val rest = clean.removePrefix("http://")
        val upgradesToHttps = rest.startsWith("cdn.shopify.com", ignoreCase = true) ||
            (supabaseHost.isNotBlank() && rest.startsWith(supabaseHost, ignoreCase = true))
        clean = if (upgradesToHttps) "https://$rest" else clean
        return clean
    }
    if (clean.startsWith("https://", ignoreCase = true)) return clean
    val noSlash = clean.trimStart('/')
    if (noSlash.startsWith("storage/v1/object/", ignoreCase = true)) {
        return if (base.isNotBlank()) "$base/$noSlash" else "/$noSlash"
    }
    val (bucket, path) = when {
        noSlash.startsWith("public/listing-media/", ignoreCase = true) -> "listing-media" to noSlash.substring("public/listing-media/".length)
        noSlash.startsWith("listing-media/", ignoreCase = true) -> "listing-media" to noSlash.substring("listing-media/".length)
        noSlash.startsWith("public/avatars/", ignoreCase = true) -> "avatars" to noSlash.substring("public/avatars/".length)
        noSlash.startsWith("avatars/", ignoreCase = true) -> "avatars" to noSlash.substring("avatars/".length)
        else -> "listing-media" to noSlash
    }
    val trimmedPath = path.trimStart('/')
    if (trimmedPath.isBlank()) return null
    return if (base.isNotBlank()) "$base/storage/v1/object/public/$bucket/$trimmedPath" else null
}

/** A listing or product photo: resolves full URLs, protocol-relative URLs, or storage paths inside listing-media/avatars. */
fun Backend.listingPhoto(photoUrl: String?): String? =
    normalizeListingPhotoUrl(photoUrl, BuildConfig.SUPABASE_URL) ?: photoUrl?.trim()?.takeIf {
        it.isNotBlank() && !it.startsWith("http", ignoreCase = true) && !it.startsWith("//") && !it.startsWith("/")
    }?.let { runCatching { publicUrl("listing-media", it.removePrefix("listing-media/")) }.getOrNull() }

/** The human behind a page (server function listing_owner): who they are, how long they have been on Bucks, and how far their identity has been checked. */
@Serializable data class OwnerRow(val id: String, val name: String = Str.get(R.string.g3_owner_default_name), @SerialName("short_code") val shortCode: String = "", @SerialName("photo_url") val photoUrl: String? = null,
    val area: String = "", @SerialName("member_since") val memberSince: String = "",
    /** Bucks staff have checked a photo ID of this person on one of their pages. Phone verification is implicit: every account signs in by OTP. */
    @SerialName("id_checked") val idChecked: Boolean = false, val pages: Int = 0) {
    /** The identity level shown next to the name. Face / biometric checks are a later level on this same line. */
    val identityLabel get() = if (idChecked) Str.get(R.string.g3_owner_id_checked) else Str.get(R.string.g3_owner_phone_verified)
}
suspend fun Backend.listingOwner(listingId: String): OwnerRow? = client.postgrest.rpc("listing_owner", buildJsonObject { put("p_listing", listingId) }).decodeList<OwnerRow>().firstOrNull()
/** The other live pages this person runs, for the owner sheet. */
suspend fun Backend.livePagesOf(ownerId: String): List<ListingRow> = client.postgrest.from("listings").select { filter { eq("owner_id", ownerId); eq("status", "LIVE") } }.decodeList()

// ---------- places maps miss (places.sql) ----------
@Serializable private data class PlaceRow(val source: String, val id: String? = null, val name: String, val detail: String = "", val lat: Double, val lng: Double)

/** Bucks pages and areas, dropped pins and India Post localities matching [q], nearest to [near] first within each kind. */
suspend fun Backend.searchPlaces(q: String, near: LatLng): List<MapServices.PlaceHit> =
    client.postgrest.rpc("search_places", buildJsonObject { put("q", q); put("lat", near.lat); put("lng", near.lng); put("lim", 10) })
        .decodeList<PlaceRow>().map { MapServices.PlaceHit(it.name, it.detail, LatLng(it.lat, it.lng), it.source) }

/** Save a place the maps don't know; the same name within 150 m returns the existing one. */
suspend fun Backend.addPlace(name: String, at: LatLng, area: String) {
    client.postgrest.rpc("add_place", buildJsonObject { put("p_name", name); put("p_lat", at.lat); put("p_lng", at.lng); put("p_area", area) })
}
