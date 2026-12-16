import Foundation
import SwiftUI

/// Web links in message text: http(s)://… or www.…, so "see bucks.app" stays plain but "www.bucks.app" opens. Same rules as Android's Links.kt.
public enum Links {
    private static let pattern = try! NSRegularExpression(pattern: #"(?i)\b(?:https?://|www\.)[^\s<>"]+"#)
    private static let trailing: Set<Character> = [".", ",", ";", ":", "!", "?", "'", "\"", "*", "_"]

    /// Each link's place in `text` and the address it opens (www. gets https://).
    public static func find(_ text: String) -> [(range: Range<String.Index>, url: URL)] {
        pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let r = Range(m.range, in: text) else { return nil }
            var part = text[r]
            // Leave sentence punctuation and an unmatched closing bracket outside the link: "(see www.a.com/x)." opens www.a.com/x.
            while let c = part.last {
                let unmatched = (c == ")" && part.filter { $0 == "(" }.count < part.filter { $0 == ")" }.count)
                    || (c == "]" && part.filter { $0 == "[" }.count < part.filter { $0 == "]" }.count)
                if trailing.contains(c) || unmatched { part = part.dropLast() } else { break }
            }
            let raw = String(part)
            guard pattern.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw))?.range.length == (raw as NSString).length else { return nil }
            let address = raw.lowercased().hasPrefix("www.") ? "https://" + raw : raw
            guard let url = URL(string: address) else { return nil }
            return (part.startIndex..<part.endIndex, url)
        }
    }

    /// `text` with its links underlined in `color`; SwiftUI's Text opens them in the browser when tapped.
    public static func attributed(_ text: String, color: Color) -> AttributedString {
        var out = AttributedString(text)
        for (range, url) in find(text) {
            guard let lo = AttributedString.Index(range.lowerBound, within: out), let hi = AttributedString.Index(range.upperBound, within: out) else { continue }
            out[lo..<hi].link = url
            out[lo..<hi].foregroundColor = color
            out[lo..<hi].underlineStyle = .single
        }
        return out
    }
}
