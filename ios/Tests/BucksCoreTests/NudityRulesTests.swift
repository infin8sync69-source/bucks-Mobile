import Foundation
import Testing
@testable import BucksCore

/// Nudity reports and chat media bans: the same cases as Android's NudityRulesTest, except the blur rule (iOS: Apple's on-device check;
/// Android: senders I don't Sync with, docs/PARITY.md).
struct NudityRulesTests {
    private func at(_ s: String) -> Date { NudityRules.parseUntil(s)! }

    @Test func blursOnlyIncomingPhotosAndVideosTheCheckFoundSensitive() {
        #expect(NudityRules.blur(on: true, mine: false, chatKind: "DIRECT", mime: "image/jpeg", sensitive: true))
        #expect(NudityRules.blur(on: true, mine: false, chatKind: "GROUP", mime: "video/mp4", sensitive: true))
        #expect(!NudityRules.blur(on: true, mine: false, chatKind: "DIRECT", mime: "image/jpeg", sensitive: false))
        #expect(!NudityRules.blur(on: false, mine: false, chatKind: "DIRECT", mime: "image/jpeg", sensitive: true))
        #expect(!NudityRules.blur(on: true, mine: true, chatKind: "DIRECT", mime: "image/jpeg", sensitive: true))
        #expect(!NudityRules.blur(on: true, mine: false, chatKind: "LISTING", mime: "image/jpeg", sensitive: true))
        #expect(!NudityRules.blur(on: true, mine: false, chatKind: "DIRECT", mime: "application/pdf", sensitive: true))
    }

    @Test func reportNudityIsOfferedOnEveryIncomingPhotoOrVideoInDirectAndGroupChats() {
        #expect(NudityRules.canReport(on: true, mine: false, deleted: false, chatKind: "GROUP", mime: "image/png"))
        #expect(NudityRules.canReport(on: true, mine: false, deleted: false, chatKind: "DIRECT", mime: "video/mp4"))
        #expect(!NudityRules.canReport(on: false, mine: false, deleted: false, chatKind: "DIRECT", mime: "image/png"))
        #expect(!NudityRules.canReport(on: true, mine: true, deleted: false, chatKind: "DIRECT", mime: "image/png"))
        #expect(!NudityRules.canReport(on: true, mine: false, deleted: true, chatKind: "DIRECT", mime: "image/png"))
        #expect(!NudityRules.canReport(on: true, mine: false, deleted: false, chatKind: "LISTING", mime: "image/png"))
        #expect(!NudityRules.canReport(on: true, mine: false, deleted: false, chatKind: "DIRECT", mime: nil))
    }

    @Test func aBanBlocksFilesInDirectAndGroupChatsOnlyWhileItRuns() {
        let now = at("2027-01-02T10:00:00Z"), later = at("2027-01-09T10:00:00Z")
        #expect(NudityRules.mediaBlocked(on: true, banUntil: later, chatKind: "DIRECT", now: now))
        #expect(NudityRules.mediaBlocked(on: true, banUntil: later, chatKind: "GROUP", now: now))
        #expect(!NudityRules.mediaBlocked(on: true, banUntil: later, chatKind: "LISTING", now: now))
        #expect(!NudityRules.mediaBlocked(on: true, banUntil: now.addingTimeInterval(-1), chatKind: "DIRECT", now: now))
        #expect(!NudityRules.mediaBlocked(on: true, banUntil: nil, chatKind: "DIRECT", now: now))
        #expect(!NudityRules.mediaBlocked(on: false, banUntil: later, chatKind: "DIRECT", now: now))
    }

    @Test func voiceNotesStillGoEverythingElseIsAFile() {
        #expect(!NudityRules.isBlockedFile(mime: "audio/mp4", name: "voice.m4a"))
        #expect(NudityRules.isBlockedFile(mime: "image/jpeg", name: "a.jpg"))
        #expect(NudityRules.isBlockedFile(mime: "application/pdf", name: "a.pdf"))
        #expect(NudityRules.isBlockedFile(mime: "audio/mp4", name: "a.jpg"))
    }

    @Test func readsTheServersTimestamp() {
        #expect(NudityRules.parseUntil("\"2027-01-09T10:00:00+00:00\"") == at("2027-01-09T10:00:00Z"))
        #expect(NudityRules.parseUntil("2027-01-09 10:00:00.5+00") == at("2027-01-09T10:00:00.5Z"))
        #expect(NudityRules.parseUntil("null") == nil); #expect(NudityRules.parseUntil("") == nil); #expect(NudityRules.parseUntil(nil) == nil)
        #expect(NudityRules.dateText(at("2027-01-09T10:00:00Z"), zone: TimeZone(identifier: "UTC")!) == "9 Jan 2027")
        #expect(NudityRules.bannedText(at("2027-01-09T10:00:00Z")).hasPrefix("You can't send photos or videos in chats until "))
    }
}
