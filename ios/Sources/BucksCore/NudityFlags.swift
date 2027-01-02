import Foundation
import Observation

// Nudity reports and chat media bans (migration nudity_flags.sql, contract docs/SOCIAL_WAVE_CONTRACT.md). Only people flag: a
// recipient taps "Report nudity" on a photo or video. On iOS, Apple's on-device SensitiveContentAnalysis decides what is blurred, and
// only when the person turned on Sensitive Content Warning in Settings (BucksUI's NudityShield). Nothing about the blur leaves the
// phone. Everything here is hidden while the nudity_flags_on switch is 0. Android's data/NudityFlags.kt has the same rules.

/// The rules, with no UI in them (unit-tested in NudityRulesTests, the same cases as Android's NudityRulesTest).
public enum NudityRules {
    /// Kinds of chat where reports and bans apply. Shop, order and delivery (LISTING) chats never do.
    public static let chatKinds: Set<String> = ["DIRECT", "GROUP"]
    private static let voiceEndings = ["m4a", "aac", "ogg", "opus", "mp3", "wav", "3gp", "amr"]

    public static func isPhotoOrVideo(_ mime: String?) -> Bool { let m = (mime ?? "").lowercased(); return m.hasPrefix("image/") || m.hasPrefix("video/") }
    /// What a ban blocks: any file but a voice note (the server's chat_media_kind).
    public static func isBlockedFile(mime: String?, name: String?) -> Bool {
        let ext = (name ?? "").split(separator: ".").last.map { $0.lowercased() } ?? ""
        return !((mime ?? "").lowercased().hasPrefix("audio/") && (name ?? "").contains(".") && voiceEndings.contains(ext))
    }
    /// Blur an incoming photo or video until tapped: on, not mine, a direct or group chat, and the phone's own check found it sensitive.
    public static func blur(on: Bool, mine: Bool, chatKind: String, mime: String?, sensitive: Bool) -> Bool {
        on && !mine && chatKinds.contains(chatKind) && isPhotoOrVideo(mime) && sensitive
    }
    /// Offer "Report nudity": on, not mine, not deleted, a photo or video in a direct or group chat.
    public static func canReport(on: Bool, mine: Bool, deleted: Bool, chatKind: String, mime: String?) -> Bool {
        on && !mine && !deleted && chatKinds.contains(chatKind) && isPhotoOrVideo(mime)
    }
    /// While a ban runs (and the switch is on), photos, videos and files can't go into direct or group chats.
    public static func mediaBlocked(on: Bool, banUntil: Date?, chatKind: String, now: Date = Date()) -> Bool {
        guard on, let banUntil else { return false }
        return banUntil > now && chatKinds.contains(chatKind)
    }

    /// my_chat_media_ban's answer: a timestamp, or nil.
    public static func parseUntil(_ raw: String?) -> Date? {
        var t = (raw ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\" \n"))
        if t.isEmpty || t == "null" { return nil }
        t = t.replacingOccurrences(of: " ", with: "T")
        if t.range(of: "[+-]\\d{2}$", options: .regularExpression) != nil { t += ":00" }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: t) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: t)
    }
    /// "9 Jan 2027", the same as the server's refusal and the Android app.
    public static func dateText(_ until: Date, zone: TimeZone = .current) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = "d MMM yyyy"
        return f.string(from: until)
    }
    /// The banner and the refusal, word for word on both apps.
    public static func bannedText(_ until: Date?) -> String { "You can't send photos or videos in chats until \(until.map { dateText($0) } ?? "later")." }
}

/// The switch and my ban, as the app knows them now.
@MainActor @Observable
public final class NudityFlags {
    public static let shared = NudityFlags()
    private init() {}
    public var on: Bool { Features.shared.isOn(.nudityFlags) }
    public private(set) var banUntil: Date?
    /// The message whose "Report nudity" confirmation is open.
    public var asking: MessageRow?

    public func refresh() async {
        guard on else { banUntil = nil; return }
        if let v: JSONValue = try? await Backend.shared.rpc("my_chat_media_ban") { banUntil = NudityRules.parseUntil(v.string) }
    }
    public func blocked(_ chatKind: String) -> Bool { NudityRules.mediaBlocked(on: on, banUntil: banUntil, chatKind: chatKind) }
    /// A file that would be refused in `chatKind` right now. Voice notes always go.
    public func refuses(_ chatKind: String?, mime: String?, name: String?) -> Bool {
        guard let chatKind else { return false }
        return blocked(chatKind) && NudityRules.isBlockedFile(mime: mime, name: name)
    }
    /// The recipient's report. `mediaPath`: the file as this phone showed it, so the report still works once chats are encrypted.
    public func report(messageId: String, mediaPath: String) async throws {
        try await Backend.shared.rpcVoid("report_nudity", ["p_message": messageId, "p_media_path": mediaPath])
    }
    public func signedOut() { banUntil = nil; asking = nil }
}
