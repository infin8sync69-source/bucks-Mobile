package com.bucks.app.data

import io.github.jan.supabase.postgrest.postgrest
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Compact row returned by `pending_shop_orders()` for the global in-app order ring banner. */
@Serializable
data class PendingShopOrder(
    val id: String,
    @SerialName("listing_id") val listingId: String,
    @SerialName("listing_title") val listingTitle: String = "Your shop",
    @SerialName("buyer_id") val buyerId: String = "",
    @SerialName("buyer_name") val buyerName: String = "Customer",
    val subtotal: Int = 0,
    @SerialName("delivery_fee") val deliveryFee: Int = 0,
    @SerialName("delivery_mode") val deliveryMode: String = "MARKETPLACE",
    val payment: String = "UPI",
    val status: String = "PLACED",
    @SerialName("accept_by") val acceptBy: String? = null,
    @SerialName("created_at") val createdAt: String = "",
    @SerialName("assigned_to") val assignedTo: String? = null,
    @SerialName("lines_summary") val linesSummary: String = "Order",
)

suspend fun Backend.pendingShopOrders(): List<PendingShopOrder> =
    client.postgrest.rpc("pending_shop_orders").decodeList()
