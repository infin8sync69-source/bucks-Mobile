import Foundation

/// Single source of truth for order primary/overflow action state across `VendorOrdersScreen`,
/// `CloudOrderScreen`, and `OrderResilienceUi` (matching Android `OrderUiState.kt`).
public enum OrderPrimaryAction: String, Equatable, Sendable {
    case acceptSmart = "ACCEPT_SMART"
    case accept = "ACCEPT"
    case ringAgain = "RING_AGAIN"
    case markShipped = "MARK_SHIPPED"
    case markDelivered = "MARK_DELIVERED"
    case enterSelfDeliveryPin = "ENTER_PIN"
    case markPacked = "MARK_PACKED"
    case markReadyPickup = "MARK_READY_PICKUP"
    case markCollected = "MARK_COLLECTED"
    case payUpi = "PAY_UPI"
    case confirmReceived = "CONFIRM_RECEIVED"
    case trackDelivery = "TRACK_DELIVERY"
    case none = "NONE"
}

public enum OrderUiState {
    public static func primaryVendorAction(
        status: String,
        deliveryMode: String,
        shipped: Bool,
        deliveryStatus: String?
    ) -> OrderPrimaryAction {
        let byRider = !["PICKUP", "SHIP"].contains(deliveryMode)
        switch status {
        case "PLACED":
            return byRider ? .acceptSmart : .accept
        case "FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP", "SHIPPED":
            if deliveryStatus == "NO_DRIVER" && !["PICKUP", "SHIP", "SELF_DELIVERY"].contains(deliveryMode) {
                return .ringAgain
            }
            if shipped && status == "ACCEPTED" { return .markShipped }
            if shipped && status == "SHIPPED" { return .markDelivered }
            if deliveryMode == "SELF_DELIVERY" && ["ACCEPTED", "READY"].contains(status) { return .enterSelfDeliveryPin }
            if status == "ACCEPTED" { return deliveryMode == "PICKUP" ? .markReadyPickup : .markPacked }
            if status == "READY" && deliveryMode == "PICKUP" { return .markCollected }
            return .none
        default:
            return .none
        }
    }

    public static func canVendorCancel(status: String) -> Bool {
        ["ACCEPTED", "READY"].contains(status)
    }

    public static func canBuyerCancel(status: String) -> Bool {
        status == "PLACED"
    }

    public static func canAssignOrFlagStock(status: String) -> Bool {
        ["PLACED", "FINDING_RIDER", "ACCEPTED"].contains(status)
    }
}
