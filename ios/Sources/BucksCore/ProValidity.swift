import Foundation

/// What the Bucks Pro card's validity bar shows (Android `proValidity` in data/ProValidity.kt):
/// `fraction` is how full the bar is (0...1) and `value` is the VALIDITY line.
public struct ProValidity: Hashable, Sendable {
    public var fraction: Double
    public var value: String
    public var paid: Bool
}

private let proIST = TimeZone(identifier: "Asia/Kolkata")!

private func parseProDate(_ iso: String?) -> Date? {
    guard let raw = iso?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
    let s = raw.replacingOccurrences(of: " ", with: "T")
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    if let d = f.date(from: s) { return d }
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX"); day.timeZone = proIST; day.dateFormat = "yyyy-MM-dd"
    return day.date(from: String(s.prefix(10)))
}

private func firstNumber(in text: String, before suffix: String) -> Int? {
    guard let r = text.range(of: "(\\d+)\\s*" + suffix, options: [.regularExpression, .caseInsensitive]) else { return nil }
    return Int(text[r].prefix { $0.isNumber })
}

/// Length of a plan in months: "PRO_3M" or "3 months"; 1 when nothing says.
public func proPlanMonths(planCode: String?, planLabel: String?) -> Int {
    if let code = planCode, let m = firstNumber(in: code, before: "M"), m > 0 { return m }
    if let label = planLabel, let m = firstNumber(in: label, before: "month"), m > 0 { return m }
    return 1
}

/// Before a paid subscription the bar is the 100 free orders: remaining / limit, "N / 100 orders".
/// Once paid it is the time left in the current period: (till - now) / (till - from), "Till 10 Apr 2027 · 3 months".
/// A missing valid-from counts back the plan's length from valid-till.
public func proValidity(_ access: ProAccess, _ status: ProStatusRow?, now: Date = Date(), locale: Locale = .current) -> ProValidity {
    if !access.paidActive {
        let limit = max(access.freeOrdersLimit, 1)
        let remaining = min(max(access.ordersRemaining, 0), limit)
        return ProValidity(fraction: Double(remaining) / Double(limit), value: "\(remaining) / \(limit) orders", paid: false)
    }
    let months = proPlanMonths(planCode: status?.planCode, planLabel: status?.planLabel)
    let plan = (status?.planLabel).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? (months == 1 ? "1 month" : "\(months) months")
    guard let till = parseProDate(status?.validTill) else { return ProValidity(fraction: 1, value: plan, paid: true) }
    var cal = Calendar(identifier: .gregorian); cal.timeZone = proIST
    let from = parseProDate(status?.validFrom) ?? cal.date(byAdding: .month, value: -months, to: till) ?? till
    let total = till.timeIntervalSince(from)
    let left = till.timeIntervalSince(now)
    let fraction = total <= 0 ? (left > 0 ? 1 : 0) : min(max(left / total, 0), 1)
    let f = DateFormatter(); f.locale = locale; f.timeZone = proIST; f.dateFormat = "d MMM yyyy"
    return ProValidity(fraction: fraction, value: "Till \(f.string(from: till)) · \(plan)", paid: true)
}

/// The Bucks Pro card's status pill: "Active", "Renew" once the free orders are used up, or the licence's plan and state.
public func proStatusPill(_ access: ProAccess, licencePlanLabel: String?, licenceState: String?) -> String {
    if access.paidActive { return "Active" }
    if access.subscriptionRequired { return "Renew" }
    if let label = licencePlanLabel, let state = licenceState { return "\(label) · \(state.capitalized)" }
    return "Active"
}
