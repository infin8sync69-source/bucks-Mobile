package com.bucks.app.data

/**
 * Single source of truth for order primary/overflow action state across `VendorOrdersScreen`,
 * `CloudOrderScreen`, and `OrderResilienceUi` (matching iOS `OrderUiState.swift`).
 */
enum class OrderPrimaryAction {
    ACCEPT_SMART,
    ACCEPT,
    RING_AGAIN,
    MARK_SHIPPED,
    MARK_DELIVERED,
    ENTER_PIN,
    MARK_PACKED,
    MARK_READY_PICKUP,
    MARK_COLLECTED,
    NONE,
}

object OrderUiState {
    fun primaryVendorAction(
        status: String,
        deliveryMode: String,
        shipped: Boolean,
        deliveryStatus: String?,
    ): OrderPrimaryAction {
        val byRider = deliveryMode !in setOf("PICKUP", "SHIP")
        return when (status) {
            "PLACED" -> if (byRider) OrderPrimaryAction.ACCEPT_SMART else OrderPrimaryAction.ACCEPT
            "FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP", "SHIPPED" -> when {
                deliveryStatus == "NO_DRIVER" && deliveryMode !in setOf("PICKUP", "SHIP", "SELF_DELIVERY") -> OrderPrimaryAction.RING_AGAIN
                shipped && status == "ACCEPTED" -> OrderPrimaryAction.MARK_SHIPPED
                shipped && status == "SHIPPED" -> OrderPrimaryAction.MARK_DELIVERED
                deliveryMode == "SELF_DELIVERY" && status in setOf("ACCEPTED", "READY") -> OrderPrimaryAction.ENTER_PIN
                status == "ACCEPTED" -> if (deliveryMode == "PICKUP") OrderPrimaryAction.MARK_READY_PICKUP else OrderPrimaryAction.MARK_PACKED
                status == "READY" && deliveryMode == "PICKUP" -> OrderPrimaryAction.MARK_COLLECTED
                else -> OrderPrimaryAction.NONE
            }
            else -> OrderPrimaryAction.NONE
        }
    }

    fun canVendorCancel(status: String): Boolean = status in setOf("ACCEPTED", "READY")
    fun canBuyerCancel(status: String): Boolean = status == "PLACED"
    fun canAssignOrFlagStock(status: String): Boolean = status in setOf("PLACED", "FINDING_RIDER", "ACCEPTED")
}
