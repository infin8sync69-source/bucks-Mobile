package com.bucks.app.data

import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.rpc
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** One page on the Home map's overview (map_overview.sql): what a search hit carries, plus where it is. */
@Serializable data class MapSpot(val id: String, val kind: String, val title: String, val category: String = "", val description: String = "",
    @SerialName("photo_url") val photoUrl: String? = null, val area: String = "", val online: Boolean = false,
    @SerialName("trust_up") val trustUp: Int = 0, @SerialName("trust_down") val trustDown: Int = 0, val details: JsonObject = JsonObject(emptyMap()),
    @SerialName("type_key") val typeKey: String? = null, @SerialName("owner_id") val ownerId: String? = null, @SerialName("owner_name") val ownerName: String? = null,
    val lat: Double, val lng: Double) {
    val at: LatLng get() = LatLng(lat, lng)
    /** The same page as a search hit, for the preview card a tapped pin opens. */
    fun hit() = SearchHit(id = id, kind = kind, title = title, category = category, description = description, photoUrl = photoUrl, area = area, online = online,
        trustUp = trustUp, trustDown = trustDown, details = details, typeKey = typeKey, ownerId = ownerId, ownerName = ownerName)
}

/** Every live page I may see, at any distance. Throws when the server doesn't have map_overview yet; Home then centres on me as before. */
suspend fun Backend.mapOverview(limit: Int = 300): List<MapSpot> =
    client.postgrest.rpc("map_overview", buildJsonObject { put("lim", limit) }).decodeList()

/**
 * The points an overview frames: all of them, less any far from the rest, so one page on another continent (a test page made from an
 * emulator's default position) doesn't zoom the map out to the whole world. Keeps what lies within [maxKm] of the median point; when
 * that would drop half or more, it keeps everything. The pages left out are still pins, one pan away.
 */
fun overviewFrame(points: List<LatLng>, maxKm: Double = 1500.0): List<LatLng> {
    if (points.size < 3) return points
    val mid = LatLng(points.map { it.lat }.sorted()[points.size / 2], points.map { it.lng }.sorted()[points.size / 2])
    val near = points.filter { Geo.distanceKm(mid, it) <= maxKm }
    return if (near.size * 2 > points.size) near else points
}

/** A page's photo as a link: `photo_url` is either a full URL or a path inside the public listing-media bucket. */
fun listingPhotoUrl(raw: String?): String? {
    val t = raw?.trim().orEmpty()
    if (t.isEmpty()) return null
    return if (t.startsWith("http://") || t.startsWith("https://")) t else runCatching { Backend.publicUrl("listing-media", t) }.getOrNull()
}
