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

    @Test func lockedCopyReadsWellForOneAndForMany() {
        #expect(ServiceGate.lockedBody(noun: "cabs", minSupply: 1, radius: "5 km")
                == "No cabs near you have joined Bucks and been recommended by locals yet. It opens as soon as one within 5 km of you is live.")
        #expect(ServiceGate.lockedBody(noun: "restaurants", minSupply: 10, radius: "5 km")
                == "Not enough restaurants near you have joined Bucks and been recommended by locals yet. It opens once 10 within 5 km of you are live.")
    }

    @Test func nothingLocksBeforeTheServerAnswers() {
        #expect(!ServiceGate.closed(st("LOCKED"), loaded: false))
        #expect(!ServiceGate.closed(nil, loaded: true))
    }
}
