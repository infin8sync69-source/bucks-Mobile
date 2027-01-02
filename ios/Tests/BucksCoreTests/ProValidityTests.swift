import Foundation
import Testing
@testable import BucksCore

/// The Bucks Pro card's validity bar and status pill. Same cases as Android's ProValidityTest.
struct ProValidityTests {
    private let en = Locale(identifier: "en_US_POSIX")

    private func access(paid: Bool = false, remaining: Int = 100, limit: Int = 100, required: Bool = false) -> ProAccess {
        ProAccess(isPro: true, paidActive: paid, ordersUsed: limit - remaining, freeOrdersLimit: limit, ordersRemaining: remaining, subscriptionRequired: required)
    }
    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func freeOrdersShowRemainingOutOfLimit() {
        let v = proValidity(access(remaining: 60), nil, locale: en)
        #expect(!v.paid)
        #expect(abs(v.fraction - 0.6) < 0.0001)
        #expect(v.value == "60 / 100 orders")
        let full = proValidity(access(remaining: 100), nil, locale: en)
        #expect(full.fraction == 1)
        #expect(full.value == "100 / 100 orders")
    }

    @Test func usedUpFreeOrdersShowAnEmptyBar() {
        let v = proValidity(access(remaining: 0, required: true), nil, locale: en)
        #expect(v.fraction == 0)
        #expect(v.value == "0 / 100 orders")
    }

    @Test func zeroLimitNeverDividesByZero() {
        #expect(proValidity(access(remaining: 0, limit: 0), nil, locale: en).fraction == 0)
    }

    @Test func paidShowsTimeLeftInThePeriod() {
        let st = ProStatusRow(planCode: "PRO_3M", planLabel: "3 months", validFrom: "2027-01-01T00:00:00Z", validTill: "2027-01-11T00:00:00Z")
        let v = proValidity(access(paid: true), st, now: date("2027-01-03T00:00:00Z"), locale: en)
        #expect(v.paid)
        #expect(abs(v.fraction - 0.8) < 0.0001)
        #expect(v.value == "Till 11 Jan 2027 · 3 months")
    }

    @Test func paidWithoutValidFromCountsBackThePlanLength() {
        // 6 months before 1 Jul 2027 (India time) is 1 Jan 2027; now is exactly half way.
        let st = ProStatusRow(planCode: "PRO_6M", planLabel: "6 months", validTill: "2027-07-01T00:00:00+05:30")
        let start = date("2026-12-31T18:30:00Z"), end = date("2027-06-30T18:30:00Z")
        let mid = Date(timeIntervalSince1970: (start.timeIntervalSince1970 + end.timeIntervalSince1970) / 2)
        let v = proValidity(access(paid: true), st, now: mid, locale: en)
        #expect(abs(v.fraction - 0.5) < 0.001)
        #expect(v.value == "Till 1 Jul 2027 · 6 months")
    }

    @Test func paidFractionIsClamped() {
        let st = ProStatusRow(planCode: "PRO_1M", planLabel: "1 month", validFrom: "2027-01-01T00:00:00Z", validTill: "2027-02-01T00:00:00Z")
        #expect(proValidity(access(paid: true), st, now: date("2027-03-01T00:00:00Z"), locale: en).fraction == 0)
        #expect(proValidity(access(paid: true), st, now: date("2026-12-01T00:00:00Z"), locale: en).fraction == 1)
    }

    @Test func paidWithoutLabelUsesThePlanLength() {
        let st = ProStatusRow(planCode: "PRO_12M", validFrom: "2027-01-01 00:00:00+00:00", validTill: "2028-01-01 00:00:00+00:00")
        let v = proValidity(access(paid: true), st, now: date("2027-01-01T00:00:00Z"), locale: en)
        #expect(v.fraction == 1)
        #expect(v.value == "Till 1 Jan 2028 · 12 months")
    }

    @Test func planMonthsReadCodesAndLabels() {
        #expect(proPlanMonths(planCode: "PRO_3M", planLabel: nil) == 3)
        #expect(proPlanMonths(planCode: "PRO_12M", planLabel: nil) == 12)
        #expect(proPlanMonths(planCode: nil, planLabel: "6 months") == 6)
        #expect(proPlanMonths(planCode: nil, planLabel: nil) == 1)
    }

    @Test func statusPillHasNoOrdersLeftCount() {
        #expect(proStatusPill(access(remaining: 100), licencePlanLabel: nil, licenceState: nil) == "Active")
        #expect(proStatusPill(access(paid: true), licencePlanLabel: "Business", licenceState: "ACTIVE") == "Active")
        #expect(proStatusPill(access(remaining: 0, required: true), licencePlanLabel: nil, licenceState: nil) == "Renew")
        #expect(proStatusPill(access(remaining: 40), licencePlanLabel: "Business", licenceState: "GRACE") == "Business · Grace")
    }
}
