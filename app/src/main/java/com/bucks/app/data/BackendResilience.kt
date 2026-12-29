package com.bucks.app.data

import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/** Live nearby delivery supply returned by nearby_delivery_supply(). */
@Serializable data class DeliverySupply(
    @SerialName("online_bikes") val onlineBikes: Int = 0,
    @SerialName("online_autos") val onlineAutos: Int = 0,
    @SerialName("nearest_km") val nearestKm: Double? = null
) {
    val total: Int get() = onlineBikes + onlineAutos
}

/** An owner or admin eligible to be assigned an order (team_admins()). */
@Serializable data class TeamAdmin(
    @SerialName("profile_id") val profileId: String,
    val name: String = "Team member",
    val role: String = "ADMIN"
)

/** Resilience columns on tasks granted for direct select to authenticated. */
@Serializable data class TaskResilienceMeta(
    val id: String = "",
    @SerialName("matched_at") val matchedAt: String? = null,
    @SerialName("arrived_at") val arrivedAt: String? = null,
    @SerialName("boost_fee") val boostFee: Int = 0,
    @SerialName("location_note") val locationNote: String = ""
)

/** Parsed orders.item_change payload when a shop flags items unavailable. */
data class ItemChangeOffer(
    val removedNames: List<String>,
    val newSubtotal: Int,
    val keptCount: Int,
    val note: String
)

fun JsonObject.asItemChangeOffer(): ItemChangeOffer? {
    val names = (this["removed_names"] as? JsonArray)?.mapNotNull { it.jsonPrimitive.contentOrNull }.orEmpty()
    val newSub = (this["new_subtotal"] as? JsonPrimitive)?.intOrNull ?: return null
    val kept = (this["kept_count"] as? JsonPrimitive)?.intOrNull ?: 0
    val note = (this["note"] as? JsonPrimitive)?.contentOrNull.orEmpty()
    return ItemChangeOffer(names, newSub, kept, note)
}

/** Clean Supabase error text for snackbars/toasts. */
fun resilienceErr(e: Throwable, fallback: String = "Could not update right now. Try again."): String {
    val m = e.message.orEmpty()
    return Regex("\"message\"\\s*:\\s*\"([^\"]+)\"").find(m)?.groupValues?.get(1)
        ?: m.lineSequence().firstOrNull()?.take(140)?.takeIf { it.isNotBlank() && !it.startsWith("{") }
        ?: fallback
}

@Serializable
data class AutoDeliveryQuote(
    @SerialName("distance_km") val distanceKm: Double = 0.0,
    @SerialName("bike_fee") val bikeFee: Int = 0,
    @SerialName("auto_fee") val autoFee: Int = 0,
    @SerialName("extra_fee") val extraFee: Int = 0,
    @SerialName("autos_online") val autosOnline: Int = 0,
    @SerialName("auto_suggested") val autoSuggested: Boolean = false,
    @SerialName("auto_suggest_reason") val autoSuggestReason: String? = null,
)

@Serializable
data class DeliveryBriefItem(
    val name: String = "Item",
    val qty: Int = 1,
    val note: String = "",
)

@Serializable
data class DeliveryBrief(
    @SerialName("order_id") val orderId: String = "",
    @SerialName("order_code") val orderCode: String = "",
    @SerialName("order_status") val orderStatus: String = "",
    @SerialName("delivery_mode") val deliveryMode: String = "MARKETPLACE",
    @SerialName("is_prepaid") val isPrepaid: Boolean = true,
    @SerialName("collect_amount") val collectAmount: Int = 0,
    val payment: String = "UPI",
    val items: List<DeliveryBriefItem> = emptyList(),
    @SerialName("handover_mode") val handoverMode: String = "HAND_TO_ME",
    @SerialName("ring_bell") val ringBell: Boolean = true,
    @SerialName("location_note") val locationNote: String = "",
    @SerialName("proof_photo_url") val proofPhotoUrl: String? = null,
    @SerialName("return_status") val returnStatus: String? = null,
    @SerialName("arrived_at") val arrivedAt: String? = null,
    @SerialName("shop_wait_s") val shopWaitS: Int = 0,
    @SerialName("shop_delay_wait_s") val shopDelayWaitS: Int = 600,
    @SerialName("buyer_unreachable_wait_s") val buyerUnreachableWaitS: Int = 300,
    @SerialName("buyer_name") val buyerName: String = "",
    @SerialName("shop_name") val shopName: String = "",
    @SerialName("listing_id") val listingId: String = "",
)

@Serializable
data class TaskChat(
    @SerialName("conversation_id") val conversationId: String,
    @SerialName("peer_id") val peerId: String,
    @SerialName("peer_name") val peerName: String = "",
    val party: String = "SHOP",
)

@Serializable
data class LocalityReadiness(
    @SerialName("bikes_registered") val bikesRegistered: Int = 0,
    @SerialName("bikes_online") val bikesOnline: Int = 0,
    @SerialName("autos_registered") val autosRegistered: Int = 0,
    @SerialName("autos_online") val autosOnline: Int = 0,
    @SerialName("cabs_registered") val cabsRegistered: Int = 0,
    @SerialName("cabs_online") val cabsOnline: Int = 0,
    @SerialName("delivery_state") val deliveryState: String = "AVAILABLE",
    @SerialName("bike_ride_state") val bikeRideState: String = "AVAILABLE",
    @SerialName("auto_ride_state") val autoRideState: String = "AVAILABLE",
    @SerialName("cab_ride_state") val cabRideState: String = "AVAILABLE",
    @SerialName("delivery_radius_m") val deliveryRadiusM: Int = 6000,
) {
    fun rideState(kind: VehicleKind): String = when (kind) {
        VehicleKind.BIKE -> bikeRideState
        VehicleKind.AUTO -> autoRideState
        VehicleKind.CAB -> cabRideState
    }
}

@Serializable
data class ShopDeliveryReadiness(
    @SerialName("bikes_registered") val bikesRegistered: Int = 0,
    @SerialName("bikes_online") val bikesOnline: Int = 0,
    @SerialName("autos_online") val autosOnline: Int = 0,
    @SerialName("store_riders_total") val storeRidersTotal: Int = 0,
    @SerialName("store_riders_online") val storeRidersOnline: Int = 0,
    @SerialName("marketplace_state") val marketplaceState: String = "AVAILABLE",
    @SerialName("store_rider_state") val storeRiderState: String = "NO_LOCAL_SUPPLY",
    @SerialName("ships_india") val shipsIndia: Boolean = false,
    @SerialName("delivery_radius_m") val deliveryRadiusM: Int = 6000,
    @SerialName("auto_suggested") val autoSuggested: Boolean = false,
    @SerialName("auto_suggest_reason") val autoSuggestReason: String? = null,
)

@Serializable
data class InviteLink(
    val id: String = "",
    val code: String = "",
    val role: String = "GENERAL",
    val area: String = "",
    val url: String = "",
)

@Serializable
data class InviteProgress(
    val code: String = "",
    val role: String = "GENERAL",
    @SerialName("service_key") val serviceKey: String = "",
    @SerialName("area_label") val areaLabel: String = "",
    val signups: Int = 0,
    @SerialName("created_at") val createdAt: String = "",
)

@Serializable
data class ReferralPreview(
    val valid: Boolean = false,
    val reason: String? = null,
    @SerialName("referrer_id") val referrerId: String? = null,
    @SerialName("display_name") val displayName: String? = null,
    val area: String = "",
    val source: String = "",
    val role: String = "",
)

@Serializable
data class ReferralClaimResult(
    val ok: Boolean = false,
    @SerialName("already_claimed") val alreadyClaimed: Boolean = false,
    @SerialName("referrer_id") val referrerId: String? = null,
    @SerialName("display_name") val displayName: String? = null,
    val source: String = "",
    val status: String = "JOINED",
)

@Serializable
data class ReferralEntry(
    @SerialName("display_name") val displayName: String = "Bucks member",
    val area: String = "",
    val source: String = "",
    val status: String = "JOINED",
    @SerialName("claimed_at") val claimedAt: String = "",
)

@Serializable
data class ReferralHub(
    @SerialName("my_uuid") val myUuid: String = "",
    @SerialName("my_short_code") val myShortCode: String = "",
    @SerialName("total_joined") val totalJoined: Int = 0,
    @SerialName("total_qualified") val totalQualified: Int = 0,
    @SerialName("can_claim") val canClaim: Boolean = false,
    @SerialName("already_claimed") val alreadyClaimed: Boolean = false,
    @SerialName("claimed_by_name") val claimedByName: String? = null,
    @SerialName("claimed_by_area") val claimedByArea: String? = null,
    val recent: List<ReferralEntry> = emptyList(),
)

/** RPC wrappers for supabase/migrations/marketplace_resilience.sql, delivery_p1.sql, locality_readiness.sql, referral_invites.sql, and referral_engine.sql (keep in parity with BackendResilience.swift). */
object ResilienceBackend {
    private val db get() = Backend.client.postgrest

    suspend fun previewReferral(ref: String): ReferralPreview =
        db.rpc("preview_referral", buildJsonObject { put("p_ref", ref.trim()) }).decodeAs()

    suspend fun claimReferral(ref: String, source: String = "MANUAL"): ReferralClaimResult =
        db.rpc("claim_referral", buildJsonObject {
            put("p_ref", ref.trim())
            put("p_source", source)
        }).decodeAs()

    suspend fun myReferralHub(): ReferralHub? =
        runCatching { db.rpc("my_referral_hub").decodeAs<ReferralHub>() }.getOrNull()

    suspend fun createInviteLink(role: String, service: String = "", area: String = "", lat: Double? = null, lng: Double? = null, listingId: String? = null): InviteLink? =
        runCatching {
            db.rpc("create_invite_link", buildJsonObject {
                put("p_role", role)
                put("p_service", service)
                put("p_area", area)
                if (lat != null) put("p_lat", lat)
                if (lng != null) put("p_lng", lng)
                if (listingId != null) put("p_listing", listingId)
            }).decodeAs<InviteLink>()
        }.getOrNull()

    suspend fun claimInvite(code: String): JsonObject =
        db.rpc("claim_invite", buildJsonObject { put("p_code", code.trim()) }).decodeAs()

    suspend fun myInviteProgress(): List<InviteProgress> =
        runCatching { db.rpc("my_invite_progress").decodeList<InviteProgress>() }.getOrDefault(emptyList())

    suspend fun localityReadiness(lat: Double, lng: Double): LocalityReadiness? =
        runCatching {
            db.rpc("locality_readiness", buildJsonObject {
                put("p_lat", lat)
                put("p_lng", lng)
            }).decodeList<LocalityReadiness>().firstOrNull()
        }.getOrNull()

    suspend fun shopDeliveryReadiness(listingId: String): ShopDeliveryReadiness? =
        runCatching {
            db.rpc("shop_delivery_readiness", buildJsonObject {
                put("p_listing", listingId)
            }).decodeList<ShopDeliveryReadiness>().firstOrNull()
        }.getOrNull()

    suspend fun reportSupplyGap(kind: String, lat: Double, lng: Double) {
        runCatching {
            db.rpc("report_supply_gap", buildJsonObject {
                put("p_kind", kind)
                put("p_lat", lat)
                put("p_lng", lng)
            })
        }
    }

    /** Existing demand_loop.sql RPC: notify when a matching live listing joins within radiusM. */
    suspend fun wantNotify(q: String, lat: Double, lng: Double, radiusM: Int = 10_000): String? =
        db.rpc("want_notify", buildJsonObject {
            put("q", q.trim())
            put("lat", lat)
            put("lng", lng)
            put("radius_m", radiusM.coerceIn(1_000, 50_000))
        }).decodeAs<String>().takeIf { it.isNotBlank() }

    suspend fun deliveryTaskBrief(taskId: String): DeliveryBrief? =
        runCatching {
            db.rpc("delivery_task_brief", buildJsonObject { put("p_task", taskId) }).decodeAs<DeliveryBrief>()
        }.getOrNull()

    suspend fun setDropInstructions(orderId: String, handover: String, ringBell: Boolean, note: String? = null) {
        db.rpc("set_drop_instructions", buildJsonObject {
            put("p_order", orderId)
            put("p_handover", handover)
            put("p_ring_bell", ringBell)
            if (note != null) put("p_note", note.trim())
        })
    }

    suspend fun pingCustomerOutside(taskId: String) {
        db.rpc("ping_customer_outside", buildJsonObject { put("p_task", taskId) })
    }

    suspend fun submitDeliveryProof(taskId: String, photoPath: String) {
        db.rpc("submit_delivery_proof", buildJsonObject {
            put("p_task", taskId)
            put("p_photo_path", photoPath.trim())
        })
    }

    suspend fun myOrderReturnPin(orderId: String): String? =
        runCatching {
            db.rpc("my_order_return_pin", buildJsonObject { put("p_order", orderId) }).decodeAs<String>()
        }.getOrNull()?.takeIf { it.length == 4 }

    suspend fun confirmDeliveryReturn(orderId: String, pin: String? = null) {
        db.rpc("confirm_delivery_return", buildJsonObject {
            put("p_order", orderId)
            if (!pin.isNullOrBlank()) put("p_pin", pin.trim())
        })
    }

    suspend fun ensureTaskChat(taskId: String, party: String = "AUTO"): TaskChat =
        db.rpc("ensure_task_chat", buildJsonObject {
            put("p_task", taskId)
            put("p_party", party)
        }).decodeAs()

    suspend fun nearbyDeliverySupply(listingId: String): DeliverySupply? =
        db.rpc("nearby_delivery_supply", buildJsonObject { put("p_listing", listingId) })
            .decodeList<DeliverySupply>().firstOrNull()

    suspend fun acceptOrderSmart(orderId: String, mode: String, riderId: String? = null): JsonObject =
        db.rpc("accept_order_smart", buildJsonObject {
            put("p_order", orderId)
            put("p_mode", mode)
            if (riderId != null) put("p_rider", riderId)
        }).decodeAs()

    suspend fun myDeliveryPin(orderId: String): String? =
        runCatching {
            db.rpc("my_delivery_pin", buildJsonObject { put("p_order", orderId) }).decodeAs<String>()
        }.getOrNull()?.takeIf { it.length == 4 }

    suspend fun completeSelfDelivery(orderId: String, pin: String) {
        db.rpc("complete_self_delivery", buildJsonObject { put("p_order", orderId); put("p_pin", pin.trim()) })
    }

    suspend fun respondPickupOffer(orderId: String, accept: Boolean): String =
        db.rpc("respond_pickup_offer", buildJsonObject { put("p_order", orderId); put("p_accept", accept) }).decodeAs()

    suspend fun teamAdmins(listingId: String): List<TeamAdmin> =
        db.rpc("team_admins", buildJsonObject { put("p_listing", listingId) }).decodeList()

    suspend fun assignOrderHandler(orderId: String, memberId: String) {
        db.rpc("assign_order_handler", buildJsonObject { put("p_order", orderId); put("p_member", memberId) })
    }

    suspend fun proposeOrderItemChange(orderId: String, unavailableIds: List<String>, note: String = "") {
        db.rpc("propose_order_item_change", buildJsonObject {
            put("p_order", orderId)
            put("p_unavailable_ids", buildJsonArray { unavailableIds.forEach { add(it) } })
            put("p_note", note.trim())
        })
    }

    suspend fun approveOrderItemChange(orderId: String, accept: Boolean): String =
        db.rpc("approve_order_item_change", buildJsonObject { put("p_order", orderId); put("p_accept", accept) }).decodeAs()

    suspend fun buyerEscapeOrder(orderId: String, action: String, boost: Int = 0): String =
        db.rpc("buyer_escape_order", buildJsonObject {
            put("p_order", orderId)
            put("p_action", action)
            put("p_boost", boost)
        }).decodeAs()

    /** Upfront price quote for voluntary Auto delivery when no delivery bikes are nearby. */
    suspend fun autoDeliveryQuote(orderId: String): AutoDeliveryQuote? =
        runCatching {
            db.rpc("auto_delivery_quote", buildJsonObject { put("p_order", orderId) })
                .decodeList<AutoDeliveryQuote>().firstOrNull()
        }.getOrNull()

    /** Buyer-only consent to upgrade a waiting delivery to Auto delivery at the upfront quoted price. */
    suspend fun buyerChooseAutoDelivery(orderId: String): JsonObject =
        db.rpc("buyer_choose_auto_delivery", buildJsonObject { put("p_order", orderId) }).decodeAs()

    suspend fun boostRide(taskId: String, add: Int): TaskRow =
        db.rpc("boost_ride", buildJsonObject { put("p_task", taskId); put("p_add", add) }).decodeAs()

    suspend fun reportOrderIssue(orderId: String, issue: String, note: String = "") {
        db.rpc("report_order_issue", buildJsonObject {
            put("p_order", orderId)
            put("p_issue", issue)
            put("p_note", note.trim())
        })
    }

    suspend fun resolveOrderIssue(orderId: String, note: String = "") {
        db.rpc("resolve_order_issue", buildJsonObject {
            put("p_order", orderId)
            put("p_note", note.trim())
        })
    }

    suspend fun riderNoShowCancel(taskId: String): TaskRow =
        db.rpc("rider_no_show_cancel", buildJsonObject { put("p_task", taskId) }).decodeAs()

    suspend fun shopDelayRelease(taskId: String): TaskRow =
        db.rpc("shop_delay_release", buildJsonObject { put("p_task", taskId) }).decodeAs()

    suspend fun markDeliveryFailed(taskId: String, reason: String = "Customer unreachable") {
        db.rpc("mark_delivery_failed", buildJsonObject { put("p_task", taskId); put("p_reason", reason.trim()) })
    }

    suspend fun confirmLocationNote(targetType: String, targetId: String, note: String) {
        db.rpc("confirm_location_note", buildJsonObject {
            put("p_target_type", targetType)
            put("p_target_id", targetId)
            put("p_note", note.trim())
        })
    }

    suspend fun taskMeta(taskId: String): TaskResilienceMeta? =
        runCatching {
            Backend.client.postgrest.from("tasks").select(io.github.jan.supabase.postgrest.query.Columns.list("id", "matched_at", "arrived_at", "boost_fee", "location_note")) {
                filter { eq("id", taskId) }
                limit(1)
            }.decodeList<TaskResilienceMeta>().firstOrNull()
        }.getOrNull()
}
