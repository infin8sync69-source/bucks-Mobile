package com.bucks.app.data

import com.bucks.app.BuildConfig
import com.google.firebase.auth.FirebaseAuth
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.net.HttpURLConnection
import java.net.URL

@Serializable
data class CallRoomRow(
    val id: String,
    @SerialName("conversation_id") val conversationId: String? = null,
    @SerialName("order_id") val orderId: String? = null,
    @SerialName("source_call_id") val sourceCallId: String? = null,
    @SerialName("host_id") val hostId: String,
    @SerialName("room_name") val roomName: String,
    val mode: String = "GROUP",
    val kind: String = "AUDIO",
    val title: String = "",
    val status: String = "LIVE",
    @SerialName("waiting_room") val waitingRoom: Boolean = false,
    @SerialName("join_code") val joinCode: String? = null,
    @SerialName("max_participants") val maxParticipants: Int = 12,
)

@Serializable
data class CallParticipantRow(
    @SerialName("room_id") val roomId: String,
    @SerialName("profile_id") val profileId: String,
    val role: String = "SPEAKER",
    val state: String = "INVITED",
    @SerialName("hand_raised") val handRaised: Boolean = false,
)

private val groupCallJson = Json { ignoreUnknownKeys = true }

suspend fun Backend.createCallRoom(
    conversationId: String? = null,
    kind: String = "AUDIO",
    mode: String = "GROUP",
    title: String = "",
    invitees: List<String> = emptyList(),
    orderId: String? = null,
    waitingRoom: Boolean = false,
): CallRoomRow = client.postgrest.rpc(
    "create_call_room",
    buildJsonObject {
        conversationId?.let { put("p_conversation", it) }
        put("p_kind", kind)
        put("p_mode", mode)
        put("p_title", title)
        put("p_invitees", buildJsonArray { invitees.forEach { add(JsonPrimitive(it)) } })
        orderId?.let { put("p_order", it) }
        put("p_waiting_room", waitingRoom)
    }
).decodeAs()

/** Seamlessly upgrades an active 1:1 call into a multi-party room reusing the exact same LiveKit room_name. */
suspend fun Backend.promoteCallToRoom(callId: String, invitees: List<String>): CallRoomRow =
    client.postgrest.rpc(
        "promote_call_to_room",
        buildJsonObject {
            put("p_call", callId)
            put("p_invitees", buildJsonArray { invitees.forEach { add(JsonPrimitive(it)) } })
        }
    ).decodeAs()

suspend fun Backend.inviteToCallRoom(roomId: String, invitees: List<String>): Int =
    client.postgrest.rpc(
        "invite_to_call_room",
        buildJsonObject {
            put("p_room", roomId)
            put("p_invitees", buildJsonArray { invitees.forEach { add(JsonPrimitive(it)) } })
        }
    ).decodeAs()

suspend fun Backend.respondCallRoom(roomId: String, state: String): CallParticipantRow =
    client.postgrest.rpc(
        "respond_call_room",
        buildJsonObject {
            put("p_room", roomId)
            put("p_state", state)
        }
    ).decodeAs()

suspend fun Backend.endCallRoom(roomId: String): CallRoomRow =
    client.postgrest.rpc("end_call_room", buildJsonObject { put("p_room", roomId) }).decodeAs()

suspend fun Backend.fetchCallRoom(roomId: String): CallRoomRow? =
    runCatching {
        client.postgrest.from("call_rooms").select {
            filter { eq("id", roomId) }
            limit(1)
        }.decodeSingleOrNull<CallRoomRow>()
    }.getOrNull()

suspend fun Backend.fetchCallRoomToken(roomId: String): CallToken = withContext(Dispatchers.IO) {
    val user = FirebaseAuth.getInstance().currentUser
        ?: error("Please sign in again to join the call.")
    val fb = user.getIdToken(false).await()?.token
        ?: error("Please sign in again to join the call.")
    val conn = URL("${BuildConfig.SUPABASE_URL.trimEnd('/')}/functions/v1/call-token").openConnection() as HttpURLConnection
    try {
        conn.requestMethod = "POST"
        conn.doOutput = true
        conn.connectTimeout = 10_000
        conn.readTimeout = 15_000
        conn.setRequestProperty("apikey", BuildConfig.SUPABASE_ANON_KEY)
        conn.setRequestProperty("Authorization", "Bearer $fb")
        conn.setRequestProperty("Content-Type", "application/json")
        conn.outputStream.use { it.write("""{"room_id":"$roomId"}""".toByteArray(Charsets.UTF_8)) }
        val code = conn.responseCode
        val stream = if (code in 200..299) conn.inputStream else conn.errorStream
        val body = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
        if (code !in 200..299) error("Could not join call room ($code).")
        groupCallJson.decodeFromString(CallToken.serializer(), body)
    } finally {
        conn.disconnect()
    }
}
