import Testing
@testable import BucksCore

/// Same cases as Android's ServiceGateTest.
struct ServiceGateTests {
    private func st(_ s: String) -> ServiceState { ServiceState(key: "FOOD", label: "Food", state: s) }

    @Test func lockedAndSoonAreClosed() {
        #expect(ServiceGate.closed(st("LOCKED"), loaded: true))
        #expect(ServiceGate.closed(st("SOON"), loaded: true))
    }

    @Test func openAndQuietStayOpen() {
        #expect(!ServiceGate.closed(st("OPEN"), loaded: true))
        #expect(!ServiceGate.closed(st("QUIET"), loaded: true))
    }

    @Test func nothingLocksBeforeTheServerAnswers() {
        #expect(!ServiceGate.closed(st("LOCKED"), loaded: false))
        #expect(!ServiceGate.closed(nil, loaded: true))
    }
}
