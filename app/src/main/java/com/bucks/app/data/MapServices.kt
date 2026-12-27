package com.bucks.app.data

import com.bucks.app.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Place search, address lookup and road routes for the live map. Mapbox when a token is built in (every store build: the release
 * workflows refuse to build without one). The public OpenStreetMap servers (Photon, Nominatim, OSRM) don't allow an app's production
 * traffic, so with a token they are an emergency fallback only: used when Mapbox can't be reached, never when it simply found nothing.
 * Builds without a token (local and pilot builds) use them directly.
 * Every call fails soft (null / empty), so the app falls back to straight lines and the built-in place list.
 */
object MapServices {
    /** [source]: MAP (OpenStreetMap / Mapbox), or from Bucks (places.sql): BUCKS a live page, AREA an area pages are in,
     *  PEOPLE a pin someone dropped, POST an India Post locality. */
    data class PlaceHit(val name: String, val detail: String, val at: LatLng, val source: String = "MAP")
    data class GeoAddress(val line1: String = "", val line2: String = "", val city: String = "", val state: String = "", val pincode: String = "")
    data class Step(val text: String, val metres: Double, val at: LatLng, val type: String, val modifier: String)
    data class RoadRoute(val km: Double, val minutes: Int, val points: List<LatLng>, val steps: List<Step> = emptyList())

    private val json = Json { ignoreUnknownKeys = true }

    /**
     * Answers kept in memory for a while, so the same pin, the same search and the same route are not asked for (and billed) again:
     * a pick-up pin that settles where it was, a route redrawn when a screen is reopened, a search typed twice. Only real answers are
     * kept; "couldn't reach the server" is always asked again.
     */
    internal class Memo<V : Any>(private val max: Int, private val ttlMs: Long, private val clock: () -> Long = System::currentTimeMillis) {
        private val map = object : LinkedHashMap<String, Pair<V, Long>>(16, 0.75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Pair<V, Long>>?) = size > max
        }
        @Synchronized fun get(key: String): V? = map[key]?.let { (v, at) -> if (clock() - at < ttlMs) v else { map.remove(key); null } }
        @Synchronized fun put(key: String, v: V) { map[key] = v to clock() }
        suspend fun of(key: String, load: suspend () -> V?): V? = get(key) ?: load()?.also { put(key, it) }
    }
    /** [at] to about 11 m ([places] = 4) or 110 m (3): close enough to be the same answer. */
    internal fun cell(at: LatLng, places: Int = 4) = "%.${places}f,%.${places}f".format(java.util.Locale.ROOT, at.lat, at.lng)
    private val labels = Memo<String>(200, 24 * 3_600_000L)
    private val areas = Memo<String>(100, 24 * 3_600_000L)
    private val reverseAddresses = Memo<GeoAddress>(120, 24 * 3_600_000L)
    private val searches = Memo<List<PlaceHit>>(60, 10 * 60_000L)
    private val routes = Memo<RoadRoute>(40, 10 * 60_000L)
    private val liveRoutes = Memo<RoadRoute>(20, 2 * 60_000L)   // driving-traffic: the minutes change with the traffic
    private const val UA = "Bucks-Android/1.0 (com.bucks.app)"

    private suspend fun get(url: String): JsonElement? = withContext(Dispatchers.IO) {
        runCatching {
            val c = URL(url).openConnection() as HttpURLConnection
            try {
                c.connectTimeout = 8_000; c.readTimeout = 10_000
                c.setRequestProperty("User-Agent", UA); c.setRequestProperty("Accept", "application/json")
                if (c.responseCode != 200) null else json.parseToJsonElement(c.inputStream.bufferedReader().use { it.readText() })
            } finally { c.disconnect() }
        }.getOrNull()
    }
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
    private fun JsonObject.s(k: String) = this[k]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }

    private fun hitOf(f: JsonObject): PlaceHit? {
        val c = f["geometry"]?.jsonObject?.get("coordinates")?.jsonArray ?: return null
        val lng = c.getOrNull(0)?.jsonPrimitive?.doubleOrNull ?: return null; val lat = c.getOrNull(1)?.jsonPrimitive?.doubleOrNull ?: return null
        val p = f["properties"]?.jsonObject ?: return null
        val street = listOfNotNull(p.s("housenumber"), p.s("street")).joinToString(" ").ifBlank { null }
        val name = p.s("name") ?: street ?: p.s("district") ?: p.s("city") ?: return null
        val detail = listOfNotNull(street?.takeIf { it != name }, p.s("locality") ?: p.s("district"), p.s("city"), p.s("state")).distinct().filter { it != name }.joinToString(", ")
        return PlaceHit(name, detail, LatLng(lat, lng))
    }

    /** Nominatim (OpenStreetMap's own search) result row, used when Photon can't be reached. */
    private fun nominatimHit(o: JsonObject): PlaceHit? {
        val lat = o.s("lat")?.toDoubleOrNull() ?: return null; val lon = o.s("lon")?.toDoubleOrNull() ?: return null
        val full = o.s("display_name") ?: return null
        val name = o.s("name") ?: full.substringBefore(",").trim()
        return PlaceHit(name, full.substringAfter(",", "").trim().split(",").map { it.trim() }.filter { it.isNotBlank() }.take(3).joinToString(", "), LatLng(lat, lon))
    }

    private val token get() = com.bucks.app.BuildConfig.MAPBOX_TOKEN

    private fun mapboxHit(f: JsonObject): PlaceHit? {
        val c = f["geometry"]?.jsonObject?.get("coordinates")?.jsonArray ?: return null
        val lng = c.getOrNull(0)?.jsonPrimitive?.doubleOrNull ?: return null; val lat = c.getOrNull(1)?.jsonPrimitive?.doubleOrNull ?: return null
        val p = f["properties"]?.jsonObject ?: return null
        val name = p.s("name") ?: return null
        return PlaceHit(name, p.s("place_formatted").orEmpty(), LatLng(lat, lng))
    }

    /** Places matching [query], nearest to [near] first. Null when no search server could be reached (so "offline" isn't shown as "no places"). */
    suspend fun searchOrNull(query: String, near: LatLng): List<PlaceHit>? {
        val q = query.trim(); if (q.length < 3) return emptyList()
        // Bucks' own places first (pages, areas, dropped pins, India Post localities: what maps miss in small towns), then the map's.
        val ours = runCatching { Backend.searchPlaces(q, near) }.getOrNull()
        val theirs = mapSearch(q, near)
        if (ours == null) return theirs
        return (ours + theirs.orEmpty()).distinctBy { it.name.lowercase() + "@" + Math.round(it.at.lat * 500) + "," + Math.round(it.at.lng * 500) }
    }

    private suspend fun mapSearch(q: String, near: LatLng): List<PlaceHit>? = searches.of(q.lowercase() + "@" + cell(near, 2)) { mapSearchNow(q, near) }
    private suspend fun mapSearchNow(q: String, near: LatLng): List<PlaceHit>? {
        if (token.isNotBlank()) {
            val m = get("https://api.mapbox.com/search/geocode/v6/forward?q=${enc(q)}&proximity=${near.lng},${near.lat}&limit=8&language=en&access_token=$token") as? JsonObject
            // Mapbox answered: its answer stands, even with no places. Only an unreachable Mapbox falls through to the public servers.
            if (m != null) return (m["features"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonObject)?.let(::mapboxHit) }.distinctBy { it.name + it.detail }
        }
        val photon = get("https://photon.komoot.io/api/?q=${enc(q)}&lat=${near.lat}&lon=${near.lng}&limit=8&lang=en") as? JsonObject
        val a = photon?.let { o -> (o["features"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonObject)?.let(::hitOf) } }
        if (!a.isNullOrEmpty()) return a.distinctBy { it.name + it.detail }.sortedBy { Geo.distanceKm(near, it.at) }
        val nom = get("https://nominatim.openstreetmap.org/search?format=jsonv2&limit=8&q=${enc(q)}") as? JsonArray
        val b = nom?.mapNotNull { (it as? JsonObject)?.let(::nominatimHit) }
        if (b != null) return b.distinctBy { it.name + it.detail }.sortedBy { Geo.distanceKm(near, it.at) }
        return if (a != null) emptyList() else null
    }

    /** Places matching [query], nearest first; empty when offline. */
    suspend fun search(query: String, near: LatLng): List<PlaceHit> = searchOrNull(query, near).orEmpty()

    /** A short name for the point: "12th Main, Indiranagar" or a landmark; null when offline. Mapbox when a token is built in (the public
     *  Photon server is only a fallback: it is not meant for an app's traffic, and this runs every time a pick-up pin settles). */
    suspend fun label(at: LatLng): String? = labels.of(cell(at)) { labelNow(at) }
    private suspend fun labelNow(at: LatLng): String? {
        val h = (if (token.isNotBlank()) mapboxPlaceAt(at) else null).let { if (it == null) photonPlaceAt(at) else it.firstOrNull() } ?: return null
        val area = h.detail.split(", ").firstOrNull { it.isNotBlank() }
        return listOfNotNull(h.name, area?.takeIf { it != h.name }).joinToString(", ")
    }
    /** The neighbourhood, locality or town around [at] ("Jayanagar", "Ponnampet"): never a street or a house number. This is what a
     *  profile may show as where someone is based (the Safety centre promises about 2 km, not an address). Null when offline or unnamed.
     *  Like the rest of this file, the public OSM server is asked only when Mapbox can't be reached. */
    suspend fun areaName(at: LatLng): String? = areas.of(cell(at, 3)) { areaNameNow(at) }
    private suspend fun areaNameNow(at: LatLng): String? {
        if (token.isNotBlank()) {
            val o = get("https://api.mapbox.com/search/geocode/v6/reverse?longitude=${at.lng}&latitude=${at.lat}&types=neighborhood,locality,place&limit=1&language=en&access_token=$token") as? JsonObject
            if (o != null) return (o["features"] as? JsonArray)?.firstNotNullOfOrNull { (it as? JsonObject)?.get("properties")?.jsonObject?.s("name") }
        }
        val o = get("https://photon.komoot.io/reverse?lat=${at.lat}&lon=${at.lng}&limit=1&lang=en") as? JsonObject ?: return null
        val p = (o["features"] as? JsonArray)?.firstOrNull()?.let { it as? JsonObject }?.get("properties")?.jsonObject ?: return null
        return p.s("district") ?: p.s("locality") ?: p.s("city") ?: p.s("county")
    }
    /** Full street address + 6-digit Indian pincode at [at], cached per ~11 m cell.
     *  Uses a 4-tier waterfall: Mapbox -> Android native Geocoder -> Photon -> Nominatim (when pincode is missing),
     *  then enriches blank city/state from India Post when a 6-digit pincode is resolved. */
    suspend fun reverseAddress(at: LatLng): GeoAddress? = reverseAddresses.of(cell(at)) { reverseAddressNow(at) }

    private val INDIAN_PINCODE_RE = Regex("^[1-9][0-9]{5}$")
    private fun extractIndianPincode(raw: String?): String {
        val digits = raw.orEmpty().filter { it.isDigit() }
        if (digits.length >= 6) {
            val candidate = digits.take(6)
            if (INDIAN_PINCODE_RE.matches(candidate)) return candidate
        }
        return ""
    }

    private fun mergeAddr(primary: GeoAddress?, fallback: GeoAddress?): GeoAddress? {
        if (primary == null) return fallback
        if (fallback == null) return primary
        return GeoAddress(
            line1 = primary.line1.ifBlank { fallback.line1 },
            line2 = primary.line2.ifBlank { fallback.line2 },
            city = primary.city.ifBlank { fallback.city },
            state = primary.state.ifBlank { fallback.state },
            pincode = primary.pincode.ifBlank { fallback.pincode }
        )
    }

    @Suppress("DEPRECATION")
    private suspend fun nativeReverseAddress(at: LatLng): GeoAddress? = withContext(Dispatchers.IO) {
        val ctx = AppLife.app ?: return@withContext null
        runCatching {
            if (!android.location.Geocoder.isPresent()) return@runCatching null
            val g = android.location.Geocoder(ctx, java.util.Locale("en", "IN"))
            val a = g.getFromLocation(at.lat, at.lng, 1)?.firstOrNull() ?: return@runCatching null
            val street = listOfNotNull(a.subThoroughfare, a.thoroughfare).joinToString(" ").trim()
            val line1 = listOf(a.featureName?.takeIf { it != a.postalCode && it != street && !Regex("^[0-9]+$").matches(it) }.orEmpty(), street)
                .filter { it.isNotBlank() }.distinct().joinToString(", ")
            val line2 = a.subLocality.orEmpty().ifBlank { a.subAdminArea.orEmpty() }
            val city = a.locality.orEmpty().ifBlank { a.subAdminArea.orEmpty() }
            val state = a.adminArea.orEmpty()
            val pin = extractIndianPincode(a.postalCode)
            GeoAddress(line1, line2, city, state, pin).takeIf { it.line1.isNotBlank() || it.city.isNotBlank() || it.pincode.isNotBlank() }
        }.getOrNull()
    }

    private suspend fun nominatimReverseAddress(at: LatLng): GeoAddress? {
        val o = get("https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=${at.lat}&lon=${at.lng}&zoom=18&addressdetails=1") as? JsonObject ?: return null
        val a = o["address"] as? JsonObject ?: return null
        val road = listOfNotNull(a.s("house_number"), a.s("road")).joinToString(" ").ifBlank { null }
        val line1 = listOfNotNull(o.s("name")?.takeIf { it != road }, road, a.s("neighbourhood")).distinct().joinToString(", ")
        val line2 = a.s("suburb") ?: a.s("village") ?: a.s("hamlet") ?: a.s("county").orEmpty()
        val city = a.s("city") ?: a.s("town") ?: a.s("state_district") ?: a.s("county") ?: a.s("village").orEmpty()
        val state = a.s("state").orEmpty()
        val pin = extractIndianPincode(a.s("postcode"))
        return GeoAddress(line1, line2, city, state, pin).takeIf { it.line1.isNotBlank() || it.city.isNotBlank() || it.pincode.isNotBlank() }
    }

    private suspend fun reverseAddressNow(at: LatLng): GeoAddress? {
        var acc: GeoAddress? = null
        // 1. Mapbox (when token is bundled in release builds)
        if (token.isNotBlank()) {
            val o = get("https://api.mapbox.com/search/geocode/v6/reverse?longitude=${at.lng}&latitude=${at.lat}&types=address,street,neighborhood,locality,postcode,place,region&limit=1&language=en&access_token=$token") as? JsonObject
            val props = (o?.get("features") as? JsonArray)?.firstOrNull()?.let { it as? JsonObject }?.get("properties")?.jsonObject
            val ctx = props?.get("context") as? JsonObject
            if (props != null) {
                fun cName(k: String): String = (ctx?.get(k) as? JsonObject)?.s("name").orEmpty()
                val street = props.s("name") ?: cName("street")
                val line1 = listOf(street, cName("neighborhood")).filter { it.isNotBlank() }.distinct().joinToString(", ")
                val line2 = cName("locality")
                val city = cName("place").ifBlank { cName("locality") }
                val state = cName("region")
                val pin = extractIndianPincode(cName("postcode"))
                acc = GeoAddress(line1, line2, city, state, pin).takeIf { it.line1.isNotBlank() || it.city.isNotBlank() || it.pincode.isNotBlank() }
            }
        }
        // 2. Android native Geocoder (strong Indian postalCode support with zero API key needed)
        if (acc == null || acc.pincode.length != 6 || acc.line1.isBlank()) {
            acc = mergeAddr(acc, nativeReverseAddress(at))
        }
        // 3. Photon reverse fallback
        if (acc == null || acc.line1.isBlank() || acc.city.isBlank()) {
            val o = get("https://photon.komoot.io/reverse?lat=${at.lat}&lon=${at.lng}&limit=1&lang=en") as? JsonObject
            val p = (o?.get("features") as? JsonArray)?.firstOrNull()?.let { it as? JsonObject }?.get("properties")?.jsonObject
            if (p != null) {
                val street = listOfNotNull(p.s("housenumber"), p.s("street")).joinToString(" ").ifBlank { null }
                val line1 = listOfNotNull(p.s("name")?.takeIf { it != street }, street).joinToString(", ")
                val line2 = p.s("district") ?: p.s("locality").orEmpty()
                val city = p.s("city") ?: p.s("county") ?: p.s("locality").orEmpty()
                val state = p.s("state").orEmpty()
                val pin = extractIndianPincode(p.s("postcode"))
                acc = mergeAddr(acc, GeoAddress(line1, line2, city, state, pin).takeIf { it.line1.isNotBlank() || it.city.isNotBlank() || it.pincode.isNotBlank() })
            }
        }
        // 4. Nominatim reverse (fills Indian postcodes missed by Mapbox/Photon in towns & rural areas)
        if (acc == null || acc.pincode.length != 6) {
            acc = mergeAddr(acc, nominatimReverseAddress(at))
        }
        // 5. India Post enrichment when we have a 6-digit pincode but blank city/state
        if (acc != null && acc.pincode.length == 6 && (acc.city.isBlank() || acc.state.isBlank())) {
            Pincode.lookupDetails(acc.pincode)?.let { info ->
                acc = acc!!.copy(city = acc!!.city.ifBlank { info.city }, state = acc!!.state.ifBlank { info.state })
            }
        }
        return acc
    }

    /** Mapbox's places at [at] (empty: nothing there); null only when Mapbox couldn't be reached. */
    private suspend fun mapboxPlaceAt(at: LatLng): List<PlaceHit>? {
        val o = get("https://api.mapbox.com/search/geocode/v6/reverse?longitude=${at.lng}&latitude=${at.lat}&types=address,street,neighborhood,locality,place&language=en&access_token=$token") as? JsonObject ?: return null
        return (o["features"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonObject)?.let(::mapboxHit) }
    }
    private suspend fun photonPlaceAt(at: LatLng): PlaceHit? {
        val o = get("https://photon.komoot.io/reverse?lat=${at.lat}&lon=${at.lng}&limit=1&lang=en") as? JsonObject ?: return null
        return (o["features"] as? JsonArray)?.firstOrNull()?.let { it as? JsonObject }?.let(::hitOf)
    }

    /** Road route for [profile] (driving, driving-traffic, cycling, walking) with its turn-by-turn steps; null when offline or no route (the caller draws a straight line instead). */
    suspend fun route(from: LatLng, to: LatLng, profile: String = "driving"): RoadRoute? =
        (if (profile.contains("traffic")) liveRoutes else routes).of(profile + ":" + cell(from) + ">" + cell(to)) { routeNow(from, to, profile) }
    private suspend fun routeNow(from: LatLng, to: LatLng, profile: String): RoadRoute? {
        val xy = "${from.lng},${from.lat};${to.lng},${to.lat}"
        if (token.isNotBlank()) {
            val m = get("https://api.mapbox.com/directions/v5/mapbox/$profile/$xy?overview=full&geometries=geojson&steps=true&language=en&access_token=$token") as? JsonObject
            if (m != null) return parseRoute(m, from, to)   // no route from Mapbox: the caller draws a straight line, OSRM isn't asked
        }
        val host = when { profile.startsWith("cycling") -> "https://routing.openstreetmap.de/routed-bike"; profile.startsWith("walking") -> "https://routing.openstreetmap.de/routed-foot"; else -> "https://router.project-osrm.org" }
        return parseRoute(get("$host/route/v1/driving/$xy?overview=full&geometries=geojson&steps=true") as? JsonObject, from, to)
    }

    private fun dir(mod: String): String = when (mod) {
        "left" -> Str.get(R.string.g3_nav_dir_left); "right" -> Str.get(R.string.g3_nav_dir_right)
        "slight left" -> Str.get(R.string.g3_nav_dir_slight_left); "slight right" -> Str.get(R.string.g3_nav_dir_slight_right)
        "sharp left" -> Str.get(R.string.g3_nav_dir_sharp_left); "sharp right" -> Str.get(R.string.g3_nav_dir_sharp_right)
        "straight" -> Str.get(R.string.g3_nav_dir_straight); "" -> Str.get(R.string.g3_nav_dir_ahead)
        else -> mod
    }

    private fun words(type: String, mod: String, name: String): String {
        val on = name.isNotBlank()
        return when (type) {
            "depart" -> if (on) Str.get(R.string.g3_nav_head_out_on, name) else Str.get(R.string.g3_nav_start)
            "arrive" -> Str.get(R.string.g3_nav_arrived)
            "roundabout", "rotary", "roundabout turn" -> if (on) Str.get(R.string.g3_nav_roundabout_onto, name) else Str.get(R.string.g3_nav_roundabout)
            "merge" -> if (on) Str.get(R.string.g3_nav_merge_onto, name) else Str.get(R.string.g3_nav_merge)
            "fork" -> { val d = dir(mod.ifBlank { "straight" }); if (on) Str.get(R.string.g3_nav_fork_onto, d, name) else Str.get(R.string.g3_nav_fork, d) }
            "end of road" -> { val d = dir(mod); if (on) Str.get(R.string.g3_nav_road_end_onto, d, name) else Str.get(R.string.g3_nav_road_end, d) }
            "on ramp", "off ramp" -> if (on) Str.get(R.string.g3_nav_ramp_onto, name) else Str.get(R.string.g3_nav_ramp)
            "new name", "continue" -> if (mod == "uturn") Str.get(R.string.g3_nav_uturn) else if (on) Str.get(R.string.g3_nav_continue_onto, name) else Str.get(R.string.g3_nav_continue)
            else -> if (mod == "uturn") Str.get(R.string.g3_nav_uturn)
                else if (mod.isBlank() || mod == "straight") { if (on) Str.get(R.string.g3_nav_straight_onto, name) else Str.get(R.string.g3_nav_straight) }
                else { if (on) Str.get(R.string.g3_nav_turn_onto, dir(mod), name) else Str.get(R.string.g3_nav_turn, dir(mod)) }
        }
    }

    /** Mapbox and OSRM answer alike: routes[0] with distance (m), duration (s), a GeoJSON line and legs[].steps[] (maneuver with type, modifier, location, and Mapbox's own instruction text). */
    private fun parseRoute(o: JsonObject?, from: LatLng, to: LatLng): RoadRoute? {
        val r = (o?.get("routes") as? JsonArray)?.firstOrNull() as? JsonObject ?: return null
        val metres = r["distance"]?.jsonPrimitive?.doubleOrNull ?: return null; val seconds = r["duration"]?.jsonPrimitive?.doubleOrNull ?: return null
        val pts = r["geometry"]?.jsonObject?.get("coordinates")?.jsonArray?.mapNotNull { p ->
            val a = p as? JsonArray ?: return@mapNotNull null
            val lng = a.getOrNull(0)?.jsonPrimitive?.doubleOrNull; val lat = a.getOrNull(1)?.jsonPrimitive?.doubleOrNull
            if (lat != null && lng != null) LatLng(lat, lng) else null
        }.orEmpty()
        val steps = (r["legs"] as? JsonArray).orEmpty().flatMap { leg -> ((leg as? JsonObject)?.get("steps") as? JsonArray).orEmpty() }.mapNotNull { st ->
            val so = st as? JsonObject ?: return@mapNotNull null; val mv = so["maneuver"] as? JsonObject ?: return@mapNotNull null
            val loc = mv["location"]?.jsonArray ?: return@mapNotNull null
            val lng = loc.getOrNull(0)?.jsonPrimitive?.doubleOrNull ?: return@mapNotNull null; val lat = loc.getOrNull(1)?.jsonPrimitive?.doubleOrNull ?: return@mapNotNull null
            val type = mv.s("type").orEmpty(); val mod = mv.s("modifier").orEmpty()
            Step(mv.s("instruction") ?: words(type, mod, so.s("name").orEmpty()), so["distance"]?.jsonPrimitive?.doubleOrNull ?: 0.0, LatLng(lat, lng), type, mod)
        }
        return RoadRoute(Math.round(metres / 100.0) / 10.0, maxOf(1, Math.round(seconds / 60.0).toInt()), pts.ifEmpty { listOf(from, to) }, steps)
    }
}
