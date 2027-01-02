import Testing
@testable import BucksCore

/// A driver hears once when riders stop seeing them, and once when they're back. Same cases as Android's PresenceBeatTest.
@Suite struct PresenceBeatTests {
    @Test func oneMissIsQuiet() {
        var b = PresenceBeat()
        #expect(b.result(false) == nil); #expect(b.result(true) == nil)
    }
    @Test func secondMissInARowWarnsOnce() {
        var b = PresenceBeat()
        #expect(b.result(false) == nil)
        #expect(b.result(false) == .lost)
        #expect(b.result(false) == nil); #expect(b.result(false) == nil)
    }
    @Test func recoveryAfterWarningIsSaid() {
        var b = PresenceBeat()
        _ = b.result(false); _ = b.result(false)
        #expect(b.result(true) == .back)
        #expect(b.result(true) == nil)
    }
    @Test func aNewOutageWarnsAgain() {
        var b = PresenceBeat()
        _ = b.result(false); _ = b.result(false); _ = b.result(true)
        #expect(b.result(false) == nil)
        #expect(b.result(false) == .lost)
    }
    @Test func missesSplitBySuccessDontAddUp() {
        var b = PresenceBeat()
        #expect(b.result(false) == nil); #expect(b.result(true) == nil); #expect(b.result(false) == nil)
    }
}
