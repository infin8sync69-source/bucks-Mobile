package com.bucks.app.data.e2ee

import com.bucks.app.data.Backend
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Order
import io.github.jan.supabase.postgrest.rpc
import io.github.jan.supabase.storage.storage
import io.ktor.http.ContentType
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** The server side of encrypted chats (supabase/migrations/chat_e2ee.sql and e2ee_keys.sql). Binary values travel as base64. */
object BackendE2ee {
    private val db get() = Backend.client.postgrest
    private fun ids(v: List<String>) = buildJsonArray { v.forEach { add(JsonPrimitive(it)) } }

    /** Registers this phone (its identity and a last-resort key package); the answer is its device id. Retires my other phones. */
    suspend fun register(identityKey: String, keyPackage: String, label: String): String =
        db.rpc("e2ee_register_device", buildJsonObject { put("p_identity_key", identityKey); put("p_key_package", keyPackage); put("p_device_label", label.take(60)) }).decodeAs()

    suspend fun state(conv: String): ConversationE2ee? =
        db.from("conversation_e2ee").select { filter { eq("conversation_id", conv) } }.decodeList<ConversationE2ee>().firstOrNull()

    suspend fun handshakes(conv: String, groupId: String): List<Handshake> =
        db.from("e2ee_handshakes").select { filter { eq("conversation_id", conv); eq("group_id", groupId) }; order("epoch", Order.ASCENDING); order("created_at", Order.ASCENDING) }.decodeList()

    suspend fun keyPackages(profiles: List<String>): List<DeviceKeyPackage> =
        db.rpc("fetch_e2ee_key_packages", buildJsonObject { put("p_profiles", ids(profiles)) }).decodeList()

    suspend fun startGroup(conv: String, device: String, groupId: String, welcome: String, recipients: List<String>): Long =
        db.rpc("e2ee_start_group", buildJsonObject { put("p_conversation", conv); put("p_device", device); put("p_group_id", groupId); put("p_welcome", welcome); put("p_recipients", ids(recipients)) }).decodeAs()

    suspend fun commit(conv: String, device: String, groupId: String, fromEpoch: Long, commit: String, welcome: String?, added: List<String>, removed: List<String>): Long =
        db.rpc("e2ee_commit", buildJsonObject {
            put("p_conversation", conv); put("p_device", device); put("p_group_id", groupId); put("p_from_epoch", fromEpoch); put("p_commit", commit)
            welcome?.let { put("p_welcome", it) }; put("p_added", ids(added)); put("p_removed", ids(removed))
        }).decodeAs()

    /** After report_content on an encrypted message: the text this phone decrypted becomes the report's snapshot. */
    suspend fun attachReportText(report: String, text: String) { db.rpc("e2ee_attach_report_text", buildJsonObject { put("p_report", report); put("p_text", text.take(1900)) }) }

    suspend fun upload(path: String, bytes: ByteArray) {
        Backend.client.storage.from(E2eePayloads.BUCKET).upload(path, bytes) { upsert = false; contentType = ContentType.Application.OctetStream }
    }
    suspend fun download(path: String): ByteArray = Backend.client.storage.from(E2eePayloads.BUCKET).downloadAuthenticated(path)
}

@Serializable data class ConversationE2ee(@SerialName("conversation_id") val conversationId: String, val enabled: Boolean = false, val epoch: Long = 0,
                                          @SerialName("mls_group_id") val mlsGroupId: String? = null, @SerialName("mls_devices") val mlsDevices: List<String> = emptyList()) {
    val active get() = enabled && mlsGroupId != null
}
@Serializable data class Handshake(val id: String, val kind: String, val epoch: Long, @SerialName("group_id") val groupId: String,
                                   @SerialName("sender_device") val senderDevice: String? = null, val recipients: List<String> = emptyList(), val payload: String)
@Serializable data class DeviceKeyPackage(@SerialName("device_id") val deviceId: String, @SerialName("profile_id") val profileId: String,
                                          val protocol: String = "OPENMLS_V1", @SerialName("identity_key") val identityKey: String, @SerialName("key_package") val keyPackage: String)
