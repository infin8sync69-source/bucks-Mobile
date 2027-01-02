package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.ZoneOffset

/** Nudity reports and chat media bans: the same cases as iOS's NudityRulesTests. */
class NudityRulesTest {
    @Test fun blursOnlyIncomingPhotosAndVideosFromPeopleINeverSynced() {
        assertTrue(NudityRules.blur(on = true, mine = false, chatKind = "DIRECT", mime = "image/jpeg", senderSynced = false))
        assertTrue(NudityRules.blur(true, false, "GROUP", "video/mp4", false))
        assertFalse("switch off", NudityRules.blur(false, false, "DIRECT", "image/jpeg", false))
        assertFalse("my own", NudityRules.blur(true, true, "DIRECT", "image/jpeg", false))
        assertFalse("synced", NudityRules.blur(true, false, "DIRECT", "image/jpeg", true))
        assertFalse("shop chat", NudityRules.blur(true, false, "LISTING", "image/jpeg", false))
        assertFalse("pdf", NudityRules.blur(true, false, "DIRECT", "application/pdf", false))
        assertFalse("voice", NudityRules.blur(true, false, "DIRECT", "audio/mp4", false))
    }

    @Test fun reportNudityIsOfferedOnEveryIncomingPhotoOrVideoInDirectAndGroupChats() {
        assertTrue(NudityRules.canReport(on = true, mine = false, deleted = false, chatKind = "GROUP", mime = "image/png"))
        assertTrue("synced senders can be reported too", NudityRules.canReport(true, false, false, "DIRECT", "video/mp4"))
        assertFalse(NudityRules.canReport(false, false, false, "DIRECT", "image/png"))
        assertFalse(NudityRules.canReport(true, true, false, "DIRECT", "image/png"))
        assertFalse(NudityRules.canReport(true, false, true, "DIRECT", "image/png"))
        assertFalse(NudityRules.canReport(true, false, false, "LISTING", "image/png"))
        assertFalse(NudityRules.canReport(true, false, false, "DIRECT", null))
    }

    @Test fun aBanBlocksFilesInDirectAndGroupChatsOnlyWhileItRuns() {
        val now = Instant.parse("2027-01-02T10:00:00Z"); val later = Instant.parse("2027-01-09T10:00:00Z")
        assertTrue(NudityRules.mediaBlocked(true, later, "DIRECT", now))
        assertTrue(NudityRules.mediaBlocked(true, later, "GROUP", now))
        assertFalse("shop chats never", NudityRules.mediaBlocked(true, later, "LISTING", now))
        assertFalse("ended", NudityRules.mediaBlocked(true, now.minusSeconds(1), "DIRECT", now))
        assertFalse("no ban", NudityRules.mediaBlocked(true, null, "DIRECT", now))
        assertFalse("switch off", NudityRules.mediaBlocked(false, later, "DIRECT", now))
    }

    @Test fun voiceNotesStillGoEverythingElseIsAFile() {
        assertFalse(NudityRules.isBlockedFile("audio/mp4", "voice.m4a"))
        assertTrue(NudityRules.isBlockedFile("image/jpeg", "a.jpg"))
        assertTrue(NudityRules.isBlockedFile("application/pdf", "a.pdf"))
        assertTrue("an audio type on a photo name is still a file", NudityRules.isBlockedFile("audio/mp4", "a.jpg"))
    }

    @Test fun readsTheServersTimestamp() {
        assertEquals(Instant.parse("2027-01-09T10:00:00Z"), NudityRules.parseUntil("\"2027-01-09T10:00:00+00:00\""))
        assertEquals(Instant.parse("2027-01-09T10:00:00.5Z"), NudityRules.parseUntil("2027-01-09 10:00:00.5+00"))
        assertNull(NudityRules.parseUntil("null")); assertNull(NudityRules.parseUntil("")); assertNull(NudityRules.parseUntil(null))
        assertEquals("9 Jan 2027", NudityRules.dateText(Instant.parse("2027-01-09T10:00:00Z"), ZoneOffset.UTC))
    }
}
