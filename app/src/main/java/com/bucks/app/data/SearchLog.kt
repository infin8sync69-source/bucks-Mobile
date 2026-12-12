package com.bucks.app.data

import com.bucks.app.BuildConfig
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.util.UUID

/**
 * What people search for and what they open next, sent to log_discovery (supabase/migrations/discovery_log.sql). The server's nightly
 * job learns from it: searches that keep finding nothing, and the words people rephrase to, become new lexicon words a person reviews.
 * Same rule as Analytics: only adults who haven't switched usage sharing off; the server drops anyone else anyway. Fire and forget:
 * a failure never reaches the screen.
 */
object SearchLog {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Logs one search and returns its id, which the result opens refer to; null when nothing is logged. */
    fun query(q: String, at: LatLng?, radiusM: Int, results: Int, ms: Long, ranker: String, surface: String = "SEARCH"): String? {
        if (!Analytics.allowed || q.isBlank()) return null
        val id = UUID.randomUUID().toString()
        send(buildJsonObject {
            put("t", "QUERY"); put("id", id); put("surface", surface); put("q", q.trim().take(100))
            at?.let { put("lat", it.lat); put("lng", it.lng) }
            put("radius_m", radiusM); put("n", results); put("ms", ms); put("app", "android ${BuildConfig.VERSION_NAME}"); put("ranker", ranker)
        })
        return id
    }

    /** A result of that search was opened, at [position] (from 0) in what was shown. */
    fun open(queryId: String?, listingId: String, position: Int) {
        if (queryId == null || !Analytics.allowed) return
        send(buildJsonObject { put("t", "OPEN"); put("query_id", queryId); put("subject_type", "LISTING"); put("subject_id", listingId); put("position", position) })
    }

    /** Usage sharing switched off: the person's search rows go now (discovery_forget_me). */
    fun forgetMe() = scope.launch { runCatching { Backend.client.postgrest.rpc("discovery_forget_me") } }

    private fun send(e: JsonObject) = scope.launch {
        runCatching { Backend.client.postgrest.rpc("log_discovery", buildJsonObject { put("p_events", buildJsonArray { add(e) }) }) }
    }
}
