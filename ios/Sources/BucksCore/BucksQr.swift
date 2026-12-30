import Foundation

/// QR codes Bucks shows and reads. The prefix says what a scanned code is for (Android's `BucksQr`).
public enum BucksQr {
    public enum Scanned: Equatable, Sendable {
        case bucksId(String), recommendation(String), referral(String), upi(String), other(String)
    }
    private static let idPrefix = "bucks:id:", recPrefix = "bucks:rec:", refPrefix = "bucks:ref:"

    public static let playStoreUrl = "https://play.google.com/store/apps/details?id=com.bucks.app&pcampaignid=web_share"
    private static let referrerAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    public static func encodeReferrer(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: referrerAllowed) ?? value
    }

    public static func forBucksId(_ code: String) -> String { idPrefix + code.uppercased() }
    public static func forRecommendation(_ token: String) -> String { recPrefix + token }
    public static func forReferral(_ uuid: String) -> String { refPrefix + uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    public static func referralUrl(_ uuid: String) -> String {
        let clean = uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return playStoreUrl }
        return "\(playStoreUrl)&referrer=\(encodeReferrer("ref=\(clean)"))"
    }

    private static func isUUID(_ s: String) -> Bool {
        s.range(of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#, options: .regularExpression) != nil
    }
    private static func extractQueryRef(_ s: String) -> String? {
        guard let comps = URLComponents(string: s), let items = comps.queryItems else { return nil }
        if let val = items.first(where: { $0.name.lowercased() == "ref" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !val.isEmpty { return val }
        if let rawRef = items.first(where: { $0.name.lowercased() == "referrer" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawRef.isEmpty,
           let inner = URLComponents(string: "bucks://join?\(rawRef.trimmingCharacters(in: CharacterSet(charactersIn: "?")))"),
           let val = inner.queryItems?.first(where: { $0.name.lowercased() == "ref" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !val.isEmpty { return val }
        return nil
    }

    public static func parse(_ raw: String) -> Scanned {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let q = extractQueryRef(t) { return .referral(q) }
        let low = t.lowercased()
        if low.hasPrefix(refPrefix) { return .referral(String(t.dropFirst(refPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)) }
        if low.hasPrefix(idPrefix) { return .bucksId(String(t.dropFirst(idPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()) }
        if low.hasPrefix(recPrefix) { return .recommendation(String(t.dropFirst(recPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)) }
        if low.hasPrefix("upi://pay") { return .upi(t) }
        if isUUID(t) { return .referral(low) }
        return .other(t)
    }

    /// A typed Bucks ID: 8 characters, no I/L/O/U, case-insensitive.
    public static func looksLikeBucksId(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return t.count == 8 && t.allSatisfy { "0123456789ABCDEFGHJKMNPQRSTVWXYZ".contains($0) }
    }

    /// True when an invite target needs `invite_by_ref` (UUID, referral QR/URL, `bucks:id:`, or hyphenated code).
    /// Plain short codes (like legacy Bucks IDs) continue to use `invite()`.
    public static func needsRefInvite(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = t.lowercased()
        if extractQueryRef(t) != nil || low.hasPrefix(refPrefix) || low.hasPrefix(idPrefix) { return true }
        return isUUID(t) || t.contains("-")
    }

    /// True when `s` looks like a UUID, Bucks ID, campaign code, referral QR, or join URL.
    public static func looksLikeReferral(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        if extractQueryRef(t) != nil { return true }
        let low = t.lowercased()
        let body: String
        if low.hasPrefix(refPrefix) { body = String(t.dropFirst(refPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
        else if low.hasPrefix(idPrefix) { body = String(t.dropFirst(idPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
        else { body = t }
        if isUUID(body) { return true }
        let compact = body.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        return (6...12).contains(compact.count) && compact.allSatisfy { $0.isLetter || $0.isNumber }
    }
}
