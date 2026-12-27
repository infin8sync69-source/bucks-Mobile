package com.bucks.app.data

import com.bucks.app.BuildConfig
import com.google.firebase.auth.FirebaseAuth
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.realtime.PostgresAction
import io.github.jan.supabase.realtime.RealtimeChannel
import io.github.jan.supabase.realtime.channel
import io.github.jan.supabase.realtime.decodeRecord
import io.github.jan.supabase.realtime.postgresChangeFlow
import io.github.jan.supabase.postgrest.query.filter.FilterOperator
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.net.HttpURLConnection
import java.net.URL

@Serializable
data class CallRow(
    val id: String,
    @SerialName("conversation_id") val conversationId: String,
    @SerialName("caller_id") val callerId: String,
    @SerialName("callee_id") val calleeId: String,
    val kind: String = "AUDIO",
    @SerialName("room_name") val roomName: String = "",
    val status: String = "RINGING",
    @SerialName("created_at") val createdAt: String = "",
    @SerialName("answered_at") val answeredAt: String? = null,
    @SerialName("ended_at") val endedAt: String? = null,
)

@Serializable
data class CallToken(
    val url: String,
    val token: String,
    val room: String,
    val kind: String = "AUDIO",
)

private val callJson = Json { ignoreUnknownKeys = true }

suspend fun Backend.startCall(conversationId: String, kind: String): CallRow =
    client.postgrest.rpc(
        "start_call",
        buildJsonObject {
            put("p_conversation", conversationId)
            put("p_kind", kind)
        }
    ).decodeAs()

suspend fun Backend.answerCall(callId: String): CallRow =
    client.postgrest.rpc("answer_call", buildJsonObject { put("p_call", callId) }).decodeAs()

suspend fun Backend.endCall(callId: String, status: String = "ENDED"): CallRow =
    client.postgrest.rpc(
        "end_call",
        buildJsonObject {
            put("p_call", callId)
            put("p_status", status)
        }
    ).decodeAs()

/** Calls the Supabase Edge Function `call-token` to mint a short-lived LiveKit JWT (retries once on 401 with a refreshed token). */
suspend fun Backend.fetchCallToken(callId: String): CallToken = withContext(Dispatchers.IO) {
    val user = FirebaseAuth.getInstance().currentUser
        ?: error("Please sign in again to place a call.")
    suspend fun request(forceRefresh: Boolean): Pair<Int, String> {
        val fb = user.getIdToken(forceRefresh).await()?.token
            ?: error("Please sign in again to place a call.")
        val conn = URL("${BuildConfig.SUPABASE_URL.trimEnd('/')}/functions/v1/call-token").openConnection() as HttpURLConnection
        return try {
            conn.requestMethod = "POST"
            conn.doOutput = true
            conn.connectTimeout = 10_000
            conn.readTimeout = 15_000
            conn.setRequestProperty("apikey", BuildConfig.SUPABASE_ANON_KEY)
            conn.setRequestProperty("Authorization", "Bearer $fb")
            conn.setRequestProperty("Content-Type", "application/json")
            val payload = """{"call_id":"$callId"}"""
            conn.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val body = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            code to body
        } finally {
            conn.disconnect()
        }
    }
    var (code, body) = request(false)
    if (code == 401) {
        val retry = request(true)
        code = retry.first
        body = retry.second
    }
    if (code !in 200..299) {
        val msg = runCatching {
            Regex(""""error"\s*:\s*"([^"]+)"""").find(body)?.groupValues?.get(1)
        }.getOrNull()
        error(msg ?: "Could not connect to calling server ($code).")
    }
    callJson.decodeFromString(CallToken.serializer(), body)
}

suspend fun Backend.fetchCall(callId: String): CallRow? =
    runCatching {
        client.postgrest.from("calls").select {
            filter { eq("id", callId) }
            limit(1)
        }.decodeSingleOrNull<CallRow>()
    }.getOrNull()

suspend fun Backend.pendingIncomingCall(myId: String): CallRow? =
    runCatching {
        val row = client.postgrest.from("calls").select {
            filter {
                eq("callee_id", myId)
                eq("status", "RINGING")
            }
            order("created_at", io.github.jan.supabase.postgrest.query.Order.DESCENDING)
            limit(1)
        }.decodeSingleOrNull<CallRow>() ?: return@runCatching null
        val ageSec = runCatching {
            java.time.Duration.between(java.time.OffsetDateTime.parse(row.createdAt).toInstant(), java.time.Instant.now()).seconds
        }.getOrNull()
        if (ageSec != null && ageSec > 65) null else row
    }.getOrNull()

/** Realtime stream of incoming RINGING calls addressed to [myId]. */
fun Backend.liveIncomingCalls(myId: String): Pair<RealtimeChannel, Flow<CallRow>> {
    val ch = client.channel("calls-in-$myId-${System.nanoTime()}")
    val flow = ch.postgresChangeFlow<PostgresAction.Insert>(schema = "public") {
        table = "calls"
        filter("callee_id", FilterOperator.EQ, myId)
    }.mapNotNull { runCatching { it.decodeRecord<CallRow>() }.getOrNull() }
        .onStart { ch.subscribe() }
    return ch to flow
}

/** Realtime stream of state updates for one active call. */
fun Backend.liveCallUpdates(callId: String): Pair<RealtimeChannel, Flow<CallRow>> {
    val ch = client.channel("call-$callId-${System.nanoTime()}")
    val flow = ch.postgresChangeFlow<PostgresAction.Update>(schema = "public") {
        table = "calls"
        filter("id", FilterOperator.EQ, callId)
    }.mapNotNull { runCatching { it.decodeRecord<CallRow>() }.getOrNull() }
        .onStart { ch.subscribe() }
    return ch to flow
}
