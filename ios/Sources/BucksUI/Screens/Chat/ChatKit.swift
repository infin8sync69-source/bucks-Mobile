import SwiftUI
import PDFKit
import BucksCore

// The chat screen's parts (ChatScreen): time and day labels, receipt ticks, replies, message info and PDF previews.
// Port of ChatKit.kt.

// MARK: time

private let chatIsoFraction: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
private let chatIsoPlain: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()

/// A message time from the server ("2026-12-10T08:15:30.123456+00:00"), or "now" for a row edited on this phone.
func chatDate(_ iso: String?) -> Date? {
    guard var s = iso?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
    if s == "now" { return Date() }
    s = s.replacingOccurrences(of: " ", with: "T")
    if !(s.hasSuffix("Z") || s.contains("+") || s.dropFirst(10).contains("-")) { s += "Z" }
    if s.range(of: #"[+-]\d\d$"#, options: .regularExpression) != nil { s += ":00" }
    // ISO8601DateFormatter takes at most three fraction digits; Postgres sends six.
    if let r = s.range(of: #"\.\d+"#, options: .regularExpression) { s.replaceSubrange(r, with: String(s[r].prefix(4))) }
    return chatIsoFraction.date(from: s) ?? chatIsoPlain.date(from: s)
}

/// "14:05" or "2:05 PM", following the phone's 12/24-hour setting.
func chatClock(_ iso: String) -> String {
    guard let d = chatDate(iso) else { return "" }
    return d.formatted(date: .omitted, time: .shortened)
}

func chatDayLabel(_ d: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(d) { return "Today" }
    if cal.isDateInYesterday(d) { return "Yesterday" }
    let f = DateFormatter(); f.locale = Locale.current
    f.setLocalizedDateFormatFromTemplate(cal.isDate(d, equalTo: Date(), toGranularity: .year) ? "EEEdMMM" : "dMMMyyyy")
    return f.string(from: d)
}

/// The date pill between days.
struct DaySeparator: View {
    let day: Date
    var body: some View {
        Text(chatDayLabel(day)).bucks(.labelMedium).foregroundStyle(BucksColor.onSurfaceVariant)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Capsule().fill(BucksColor.surfaceContainerHigh))
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .accessibilityAddTraits(.isHeader)
    }
}

/// "New messages": where the unread part of the chat starts when it opens.
struct UnreadDivider: View {
    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(BucksColor.primary.opacity(0.4)).frame(height: 1)
            Text("New messages").bucks(.labelMedium).foregroundStyle(BucksColor.primary).fixedSize()
            Rectangle().fill(BucksColor.primary.opacity(0.4)).frame(height: 1)
        }.padding(.vertical, 10)
    }
}

// MARK: receipts

enum Tick { case sent, delivered, read }

/// Where one of my messages has got to, from the chat's receipts (schema.sql "Receipts").
func tickFor(_ createdAt: String, _ r: ChatReceipts?) -> Tick {
    guard let t = chatDate(createdAt) else { return .sent }
    if let s = chatDate(r?.seenUpTo), s >= t { return .read }
    if let d = chatDate(r?.deliveredUpTo), d >= t { return .delivered }
    return .sent
}

/// Read ticks: my bubble is near-black in light mode and light grey in dark mode, so a light cyan on the first and a deep blue on the second.
let readTickColor = Color(light: 0x7DD3FC, dark: 0x0A6CDB)

struct TickMark: View {
    let tick: Tick
    let fg: Color
    let group: Bool
    var body: some View {
        let label: String = switch tick {
        case .sent: "Sent"
        case .delivered: group ? "Delivered to everyone" : "Delivered"
        case .read: group ? "Read by everyone" : "Read"
        }
        // Two overlapping checkmarks make the double tick; SF Symbols has no single glyph for it.
        ZStack(alignment: .leading) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
            if tick != .sent { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).offset(x: 5) }
        }
        .frame(width: tick == .sent ? 11 : 16, alignment: .leading)
        .foregroundStyle(tick == .read ? readTickColor : fg.opacity(0.75))
        .accessibilityElement().accessibilityLabel("Status: \(label)")
    }
}

// MARK: message text in one line

extension ChatAttachment {
    var isPDF: Bool { mime == "application/pdf" || name.lowercased().hasSuffix(".pdf") || path.lowercased().hasSuffix(".pdf") }
}

/// A message in one line: for a reply quote, the message info sheet and the reply banner.
func messageSummary(_ m: MessageRow) -> String {
    if m.deletedAt != nil { return "Message deleted" }
    // A shared card: its note, or "Shared a post" (social wave 1).
    if let ref = CardRef(m.card) { let n = CardText.note(m.body, ref: ref); return n.isEmpty ? "Shared a \(cardKindLabel(ref.kind).lowercased())" : n }
    if !m.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return m.body }
    guard let a = ChatAttachment(m.attachment) else { return "Attachment" }
    if a.isImage { return "Photo" }
    if a.isVideo { return "Video" }
    if a.isAudio { return a.voiceDurationSec > 0 ? "Voice message · \(formatVoiceClock(a.voiceDurationSec))" : "Voice message" }
    return a.name.isEmpty ? "Attachment" : a.name
}

/// What a reply quotes: who wrote the original, the original in words, and a photo's path for a thumbnail.
struct ReplyPreview {
    let sender: String
    let text: String
    var thumb: String?
}

/// The quoted message: a bar in the accent colour, the sender, the message, and a thumbnail when it was a photo. In a bubble it is
/// framed and tapping it jumps to the original; above the composer it sits bare on one line.
struct ReplyQuote: View {
    let q: ReplyPreview
    let fg: Color
    let accent: Color
    var lines = 2
    var framed = true
    var onTap: (() -> Void)?
    var body: some View {
        let content = HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(q.sender).bucks(.labelMedium).foregroundStyle(accent).lineLimit(1)
                Text(q.text).bucks(.bodySmall).foregroundStyle(fg.opacity(0.85)).lineLimit(lines)
            }.padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
            if let t = q.thumb {
                SignedImage(bucket: "chat", path: t).frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).padding(.trailing, framed ? 4 : 0).accessibilityHidden(true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, framed ? 0 : 6)
        .background(framed ? fg.opacity(0.10) : .clear).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        if let onTap { Button(action: onTap) { content }.buttonStyle(.plain).accessibilityHint("Shows the original message") } else { content }
    }
}

// MARK: message info

/// Who has one of my messages: read by, delivered to, waiting.
struct MessageInfoSheet: View {
    let m: MessageRow
    @Environment(AppSession.self) private var session
    @State private var rows: [MessageReceipt]?
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Message info").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                Text(messageSummary(m)).bucks(.bodyMedium).foregroundStyle(BucksColor.onPrimary).lineLimit(4)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BucksColor.primary)).padding(.top, 12)
                if let d = chatDate(m.createdAt) { Muted("Sent \(d.formatted(date: .abbreviated, time: .shortened))").padding(.vertical, 8) }
                if failed { Muted("Couldn't load message info.").padding(.vertical, 12) }
                else if let rows {
                    section("Read by", double: true, tint: readTickColor, rows.filter { $0.read == true })
                    section("Delivered to", double: true, tint: BucksColor.onSurfaceVariant, rows.filter { $0.delivered && $0.read != true })
                    let waiting = rows.filter { !$0.delivered && $0.read != true }
                    if !waiting.isEmpty { section("Waiting", double: false, tint: BucksColor.onSurfaceVariant, waiting) }
                    if rows.contains(where: { $0.read == nil && $0.delivered }) { Muted("Read receipts are off, so read isn't shown.").padding(.top, 6) }
                } else { BucksLoader().padding(.vertical, 16) }
                Muted("Delivered means it reached their phone. Read shows only when both of you have read receipts on (Settings, Privacy).").padding(.top, 14)
            }.padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 28)
        }
        .bucksBackground()
        .task(id: m.id) { if let r = await session.chat.messageReceipts(m.id) { rows = r } else { failed = true } }
    }

    @ViewBuilder private func section(_ title: String, double: Bool, tint: Color, _ people: [MessageReceipt]) -> some View {
        HStack(spacing: 8) {
            TickMark(tick: double ? .delivered : .sent, fg: tint, group: false).foregroundStyle(tint).accessibilityHidden(true)
            Text(title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
        }.padding(.top, 14).padding(.bottom, 4)
        if people.isEmpty { Muted("Nobody yet") }
        ForEach(people) { p in
            let name = session.social.nameOf(p.profileId)
            HStack(spacing: 12) {
                Avatar(initials: initials(name.isEmpty ? "?" : name), size: 36, photoUrl: session.social.photoOf(p.profileId))
                Text(name).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface).lineLimit(1)
            }.padding(.vertical, 6)
        }
    }
}

// MARK: PDF preview

#if canImport(UIKit)
typealias ChatPlatformImage = UIImage
private func chatImage(_ i: ChatPlatformImage) -> Image { Image(uiImage: i) }
#else
typealias ChatPlatformImage = NSImage
private func chatImage(_ i: ChatPlatformImage) -> Image { Image(nsImage: i) }
#endif

/// First pages and page counts already drawn, so scrolling back doesn't redraw them.
@MainActor private enum PdfThumbs {
    static var cache: [String: (image: ChatPlatformImage, pages: Int)] = [:]
}

/// A PDF in a chat bubble: the first page, the file name, "PDF · 3 pages · 1.2 MB". Tap to read it inside Bucks.
struct PdfCard: View {
    let a: ChatAttachment
    let fg: Color
    let onOpen: () -> Void
    @State private var thumb: (image: ChatPlatformImage, pages: Int)?
    @State private var failed = false
    private let red = Color(red: 0xD3 / 255, green: 0x2F / 255, blue: 0x2F / 255)

    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 0) {
                Color.clear
                    .frame(width: 240, height: 150)
                    .background(Color.white)
                    .overlay {
                        if let t = thumb { chatImage(t.image).resizable().scaledToFill() }
                        else if failed { Image(systemName: "doc.richtext").font(.system(size: 36)).foregroundStyle(red) }
                        else { ProgressView().tint(red) }
                    }
                    .clipped()
                    .contentShape(Rectangle())
                HStack(spacing: 10) {
                    Text("PDF").bucks(.labelSmall).foregroundStyle(.white).frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 6).fill(red))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.name.isEmpty ? "PDF" : a.name).bucks(.titleSmall).foregroundStyle(fg).lineLimit(1)
                        Text(["PDF", thumb.map { $0.pages == 1 ? "1 page" : "\($0.pages) pages" }, a.size > 0 ? humanFileSize(a.size) : nil].compactMap { $0 }.joined(separator: " · "))
                            .bucks(.labelSmall).foregroundStyle(fg.opacity(0.8)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 10).padding(.vertical, 8)
            }
            .frame(width: 240)
            .background(fg.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("PDF, \(a.name)").accessibilityHint("Opens the document")
        .task(id: a.path) { await load() }
    }

    private func load() async {
        if let t = PdfThumbs.cache[a.path] { thumb = t; return }
        guard let file = try? await FileOpener.download(bucket: "chat", path: a.path, name: "preview-\(abs(a.path.hashValue)).pdf"),
              let doc = PDFDocument(url: file), let page = doc.page(at: 0) else { failed = true; return }
        let t = (image: page.thumbnail(of: CGSize(width: 480, height: 600), for: .mediaBox), pages: doc.pageCount)
        PdfThumbs.cache[a.path] = t; thumb = t
    }
}

/// Corner radii that join a run of bubbles from one sender: the inner corners on their side get small.
func bubbleShape(mine: Bool, first: Bool, last: Bool) -> UnevenRoundedRectangle {
    let big: CGFloat = 20, small: CGFloat = 6
    return UnevenRoundedRectangle(topLeadingRadius: !mine && !first ? small : big, bottomLeadingRadius: !mine && !last ? small : big,
                                  bottomTrailingRadius: mine && !last ? small : big, topTrailingRadius: mine && !first ? small : big, style: .continuous)
}

/// Compact Call Card rendered inside the chat timeline for completed, missed, declined, or busy calls.
struct CallCardBubble: View {
    let att: ChatAttachment
    let mine: Bool
    let createdAt: String
    let canCallBack: Bool
    let onCallBack: () -> Void

    var body: some View {
        let video = att.callKind == "VIDEO"
        let missed = att.callStatus == "MISSED" || att.callStatus == "BUSY"
        let label: String = {
            switch att.callStatus {
            case "ENDED":
                let base = video ? "Video call" : "Voice call"
                return att.durationSec > 0 ? "\(base) · \(att.durationSec / 60):\(String(format: "%02d", att.durationSec % 60))" : base
            case "MISSED":
                return mine ? (video ? "No answer · video" : "No answer") : (video ? "Missed video call" : "Missed voice call")
            case "DECLINED":
                return mine ? "Call declined" : "Declined"
            case "BUSY":
                return "Line busy"
            default:
                return video ? "Video call" : "Voice call"
            }
        }()
        let symbol: String = {
            if missed && !mine { return "phone.down.fill" }
            if video { return "video.fill" }
            return mine ? "phone.arrow.up.right" : "phone.arrow.down.left"
        }()
        let isIncomingMissed = missed && !mine
        HStack(spacing: 0) {
            if mine { Spacer(minLength: 40) }
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isIncomingMissed ? BucksColor.bad : BucksColor.primary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(isIncomingMissed ? BucksColor.bad.opacity(0.14) : BucksColor.primary.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).bucks(.titleSmall).foregroundStyle(isIncomingMissed ? BucksColor.bad : BucksColor.onSurface).lineLimit(1)
                    Text(chatClock(createdAt)).bucks(.labelSmall).foregroundStyle(BucksColor.onSurfaceVariant)
                }
                Spacer(minLength: 6)
                if canCallBack {
                    Button(action: onCallBack) {
                        Image(systemName: video ? "video.fill" : "phone.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(BucksColor.primary)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(BucksColor.primary.opacity(0.14)))
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Call back")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(minWidth: 216, maxWidth: 300)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BucksColor.surfaceContainerHigh))
            if !mine { Spacer(minLength: 40) }
        }
    }
}
