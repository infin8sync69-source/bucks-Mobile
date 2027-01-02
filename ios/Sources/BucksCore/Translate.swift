import Foundation
import NaturalLanguage

/// Social wave 2, Translate (docs/SOCIAL_WAVE.md §6). Posts, comments and chat messages are translated on this phone only, with
/// Apple's Translation framework: no text is sent to a server, written to disk or logged. Translations and detected languages are
/// kept in memory only. Every language starts off: a native speaker checks 30 real messages before its switch is turned on
/// (docs/SOCIAL_WAVE_CONTRACT.md). The same rules are in Android's data/Translate.kt; iOS ships Hindi first (docs/PARITY.md).
public enum Translate {
    /// The master switch (settings row, value 1 = on; a missing row is off).
    public static let master = "translate_on"
    /// The languages iOS offers: Hindi first (and English, the other side of most pairs). Android also has kn, ta, te, mr, gu, bn, ur.
    public static let languages = ["en", "hi"]
    /// One switch per language: translate_hi ...
    public static func switchFor(_ lang: String) -> String { "translate_\(lang)" }
    public static var switches: [String] { [master] + languages.map(switchFor) }
    /// About how big one language's model is, for the download sheet.
    public static let modelMB = 30

    private static let names = ["en": "English", "hi": "Hindi", "kn": "Kannada", "ta": "Tamil", "te": "Telugu", "mr": "Marathi",
                                "gu": "Gujarati", "bn": "Bengali", "ur": "Urdu"]
    /// The language's English name ("Translated from Hindi"; the copy is English only).
    public static func name(_ lang: String) -> String { names[lang] ?? lang }

    /// "hi-IN" -> "hi". Latin-letter forms ("hi-Latn"), "und" and blanks -> nil: there is no model for them.
    public static func normalize(_ tag: String?) -> String? {
        let t = (tag ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: "-").lowercased()
        if t.isEmpty || t == "und" || t.contains("-latn") { return nil }
        var lang = String(t.split(separator: "-").first ?? "")
        if lang == "in" { lang = "id" } else if lang == "iw" { lang = "he" }
        return (2...3).contains(lang.count) && lang.allSatisfy(\.isLetter) ? lang : nil
    }

    /// A language can be used when the master switch and its own switch are on, and the phone has it.
    public static func usable(_ lang: String?, on: Set<String>) -> Bool {
        guard let lang else { return false }
        return on.contains(master) && languages.contains(lang) && on.contains(switchFor(lang))
    }

    /// The language to translate into: the one chosen in the app, else the phone's. Nil (show nothing) when it is off or unsupported.
    public static func target(app: String?, device: String?, on: Set<String>) -> String? {
        let pick = (app?.isEmpty == false) ? app : device
        guard let lang = normalize(pick), usable(lang, on: on) else { return nil }
        return lang
    }

    /// Offer Translate only for real text (not a card, a deleted or a call message), from a switched-on language into another one.
    public static func canOffer(text: String?, source: String?, target: String?, on: Set<String>,
                                card: Bool = false, deleted: Bool = false, call: Bool = false) -> Bool {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !card, !deleted, !call,
              let source, let target, source != target else { return false }
        return usable(source, on: on) && usable(target, on: on)
    }

    // MARK: on the phone

    nonisolated(unsafe) private static var detected: [String: String] = [:]
    nonisolated(unsafe) private static var done: [String: String] = [:]
    private static let lock = NSLock()

    /// The text's language (NaturalLanguage), or nil when it is unclear or has no model. Cached in memory.
    public static func detect(_ text: String) -> String? {
        lock.lock(); let hit = detected[text]; lock.unlock()
        if let hit { return hit.isEmpty ? nil : hit }
        let r = NLLanguageRecognizer()
        r.processString(String(text.prefix(1000)))
        let best = r.languageHypotheses(withMaximum: 1).first
        let lang = best.flatMap { $0.value >= 0.5 ? normalize($0.key.rawValue) : nil }
        remember(&detected, text, lang ?? "", max: 500)
        return lang
    }

    public static func cached(_ src: String, _ tgt: String, _ text: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return done["\(src)>\(tgt)\n\(text)"]
    }
    public static func keep(_ src: String, _ tgt: String, _ text: String, _ translation: String) {
        remember(&done, "\(src)>\(tgt)\n\(text)", translation, max: 200)
    }
    private static func remember(_ d: inout [String: String], _ k: String, _ v: String, max: Int) {
        lock.lock(); defer { lock.unlock() }
        if d.count >= max { d.removeAll(keepingCapacity: true) }
        d[k] = v
    }
}
