import Foundation

/// What went wrong talking to Supabase.
public enum BackendError: Error, Sendable {
    /// The server answered with an error status; `body` is the PostgREST error JSON.
    case http(status: Int, body: String)
    /// No usable answer: offline, timeout, dropped connection.
    case transport(String)
    /// The server answered but the reply wasn't what we expected.
    case decoding(String)
    case notSignedIn
}

/// Statuses that say nothing about the request itself: an expired or withheld token (401), a timeout (408), rate limiting (429). Retry them like a lost connection.
private let transientStatus: Set<Int> = [401, 408, 429]

/// True when the server answered and said no (its message is ours to show); false for a lost connection, a timeout, a gateway or server error (5xx), an expired token or a bad reply.
public func isServerRefusal(_ e: Error) -> Bool {
    if case BackendError.http(let status, _) = e { return (400...499).contains(status) && !transientStatus.contains(status) }
    return false
}

/// True when no usable answer came back: no signal, a timeout, a 5xx/401/429 or a dropped connection. The action may or may not have reached the server.
public func isTransportError(_ e: Error) -> Bool {
    if e is CancellationError { return false }
    if case BackendError.decoding = e { return false }
    if case BackendError.notSignedIn = e { return false }
    return !isServerRefusal(e)
}

private struct PostgrestMessage: Decodable { var message: String? }
private struct PostgrestDetails: Decodable { var details: String? }

/// The stable code a server function attached to its refusal (`raise exception ... using detail = 'BK_...'`), or nil. Decide on this,
/// never on the sentence: the sentence is for people and may be reworded or translated.
public func errorCode(_ e: Error) -> String? {
    guard case BackendError.http(_, let body) = e,
          let d = try? JSONDecoder().decode(PostgrestDetails.self, from: Data(body.utf8)).details,
          let r = d.range(of: "BK_[A-Z_]+", options: .regularExpression) else { return nil }
    return String(d[r])
}

/// Database wording that was never meant for people (a constraint, a policy, a missing function), by what it means to them. Same as Errors.kt.
public enum RawDbText: Sendable { case duplicate, notAllowed, unavailable, tooLong, `internal` }

/// What kind of raw database text `msg` is, or nil when it is a sentence we wrote ourselves (`raise exception '...'`).
public func rawDbText(_ msg: String) -> RawDbText? {
    let m = msg.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if m.isEmpty { return nil }
    if m.contains("duplicate key") { return .duplicate }
    if m.contains("row-level security") || m.contains("permission denied for") || m.contains("insufficient_privilege") { return .notAllowed }
    if m.contains("could not find the") || m.contains("schema cache") || m.range(of: "^(function|relation|column) .* does not exist", options: .regularExpression) != nil { return .unavailable }
    if m.contains("value too long for type") { return .tooLong }
    let internalHints = ["violates check constraint", "violates foreign key", "violates not-null", "null value in column", "invalid input syntax", "out of range", "jwt", "syntax error"]
    if m.hasPrefix("{") || m.hasPrefix("<") || m.hasPrefix("pgrst") || internalHints.contains(where: { m.contains($0) }) { return .internal }
    return nil
}

/// The plain sentence for raw database text. Same copy as Android's strings_errors.xml.
public func plainSentence(_ kind: RawDbText) -> String? {
    switch kind {
    case .duplicate: "That's already saved."
    case .notAllowed: "You can't do that here."
    case .unavailable: "This isn't available right now. Try again later."
    case .tooLong: "That's too long. Shorten it and try again."
    case .internal: nil
    }
}

/// The sentence the server sent with its refusal (PostgREST's "message", else the first line of the body), or nil.
public func serverSentence(_ e: Error) -> String? {
    guard case BackendError.http(_, let body) = e else { return nil }
    if let m = try? JSONDecoder().decode(PostgrestMessage.self, from: Data(body.utf8)).message, !m.isEmpty { return m }
    let t = String(body.split(separator: "\n").first.map(String.init)?.prefix(140) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
}

/// Our own database errors come back wrapped; show just the sentence we wrote. Connection problems get one plain sentence instead of
/// an exception name, and raw database text (a constraint, a policy, a JSON body) gets a plain sentence too.
public func friendlyError(_ e: Error, fallback: String = "Something went wrong. Try again.") -> String {
    if case BackendError.notSignedIn = e { return "You're signed out. Sign in again." }
    if isTransportError(e) { return "Couldn't reach Bucks. Check your connection and try again." }
    guard let text = serverSentence(e) else { return fallback }
    if let kind = rawDbText(text) { return plainSentence(kind) ?? fallback }
    return capitalised(text, fallback: fallback)
}

private func capitalised(_ s: String, fallback: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let f = t.first else { return fallback }
    return f.uppercased() + t.dropFirst()
}

/// Whole seconds since an ISO timestamp from PostgREST (with offset); nil when it can't be read.
public func secondsSince(_ iso: String) -> Int? {
    let s = iso.replacingOccurrences(of: " ", with: "T")
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let g = ISO8601DateFormatter(); g.formatOptions = [.withInternetDateTime]
    guard let d = f.date(from: s) ?? g.date(from: s) ?? g.date(from: s + "Z") else { return nil }
    return Int(Date().timeIntervalSince(d))
}
