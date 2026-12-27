import Foundation
import Testing
@testable import BucksCore

@Suite struct PhaseRoadmapTests {
    @Test func versionGateEncodesAndFormatsSemver() {
        #expect(VersionGate.code(from: "1.2.3") == 10203)
        #expect(VersionGate.code(from: "2.0.10") == 20010)
        #expect(VersionGate.code(from: "1.2") == 10200)
        #expect(VersionGate.format(code: 10203) == "1.2.3")
        #expect(VersionGate.format(code: 0) == "")
        #expect(VersionGate.code(from: "1.2.2") < VersionGate.code(from: "1.2.3"))
    }

    @Test func orderUiStateMapsPrimaryActionsConsistently() {
        #expect(OrderUiState.primaryVendorAction(status: "PLACED", deliveryMode: "MARKETPLACE", shipped: false, deliveryStatus: nil) == .acceptSmart)
        #expect(OrderUiState.primaryVendorAction(status: "PLACED", deliveryMode: "PICKUP", shipped: false, deliveryStatus: nil) == .accept)
        #expect(OrderUiState.primaryVendorAction(status: "ACCEPTED", deliveryMode: "MARKETPLACE", shipped: false, deliveryStatus: "NO_DRIVER") == .ringAgain)
        #expect(OrderUiState.primaryVendorAction(status: "ACCEPTED", deliveryMode: "SELF_DELIVERY", shipped: false, deliveryStatus: nil) == .enterSelfDeliveryPin)
        #expect(OrderUiState.primaryVendorAction(status: "ACCEPTED", deliveryMode: "SHIP", shipped: true, deliveryStatus: nil) == .markShipped)
        #expect(OrderUiState.primaryVendorAction(status: "SHIPPED", deliveryMode: "SHIP", shipped: true, deliveryStatus: nil) == .markDelivered)
        #expect(OrderUiState.primaryVendorAction(status: "READY", deliveryMode: "PICKUP", shipped: false, deliveryStatus: nil) == .markCollected)
        #expect(OrderUiState.canVendorCancel(status: "READY"))
        #expect(!OrderUiState.canVendorCancel(status: "PICKED_UP"))
        #expect(OrderUiState.canBuyerCancel(status: "PLACED"))
        #expect(!OrderUiState.canBuyerCancel(status: "ACCEPTED"))
    }
}
