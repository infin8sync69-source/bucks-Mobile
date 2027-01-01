package com.bucks.app.data

import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Social wave 1: the text a card message carries for older builds, and the Bucks links the app opens. */
class SocialCardsTest {
    private val id = "0B3C5D7E-1111-4222-8333-944455556666"

    @Test fun aCardIsKindAndLowerCaseIdOnly() {
        val ref = CardRef.of(buildJsonObject { put("kind", "post"); put("id", id) })!!
        assertEquals("post", ref.kind); assertEquals(id.lowercase(), ref.id)
        assertEquals(setOf("kind", "id"), ref.json().keys)
        assertNull(CardRef.of(buildJsonObject { put("kind", "person"); put("id", id) }))
        assertNull(CardRef.of(buildJsonObject { put("kind", "post") }))
        assertNull(CardRef.of(null))
    }

    @Test fun theFallbackTextEndsWithTheLinkAndTheNoteComesBack() {
        val ref = CardRef("listing", id.lowercase())
        val body = CardText.body("  try this place ", "Asha's Kitchen", ref)
        assertEquals("try this place\nAsha's Kitchen · https://bucks.app/listing/${id.lowercase()}", body)
        // The server's card_guard needs a link in the body.
        assertTrue(Regex("(?i)(https?://|bucks\\.app/)\\S+").containsMatchIn(body))
        assertEquals("try this place", CardText.note(body, ref))
        assertEquals("", CardText.note(CardText.body("", "Asha's Kitchen", ref), ref))
        // A body someone else wrote (no fallback line of this card) is shown whole.
        assertEquals("just words", CardText.note("just words", ref))
    }

    @Test fun bucksLinksOpenTheirScreen() {
        val l = id.lowercase()
        assertEquals("post/$l", CardText.routeFor("https://bucks.app/post/$l"))
        assertEquals("listing/$l", CardText.routeFor("https://www.bucks.app/listing/$l?utm=x"))
        assertEquals("job/$l", CardText.routeFor("https://bucks.app/job/$l/"))
        assertNull(CardText.routeFor("https://bucks.app/join/ABC123"))
        assertNull(CardText.routeFor("https://evil.example/post/$l"))
        assertNull(CardText.routeFor("https://bucks.app.evil.example/post/$l"))
        assertNull(CardText.routeFor(null))
    }
}
