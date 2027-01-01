package com.bucks.app.data

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Social wave 1, Brief 2 (Ask my Syncs): the pure rules, the same as iOS's AsksTests. */
class AsksTest {
    private val id = "0B3C5D7E-1111-4222-8333-944455556666"

    @Test fun aSyncCountShowsOnlyFromTwoPeople() {
        assertNull(Asks.syncsShown(0)); assertNull(Asks.syncsShown(1))
        assertEquals(2, Asks.syncsShown(2)); assertEquals(7, Asks.syncsShown(7))
    }

    @Test fun aPastedLinkBecomesAnAnswerCardButNeverAPlan() {
        assertEquals(CardRef("listing", id.lowercase()), Asks.cardFromLink("https://bucks.app/listing/$id"))
        assertEquals(CardRef("post", id.lowercase()), Asks.cardFromLink("look: www.bucks.app/post/$id?x=1"))
        assertEquals(CardRef("item", id.lowercase()), Asks.cardFromLink("bucks.app/item/$id"))
        assertEquals(CardRef("job", id.lowercase()), Asks.cardFromLink("HTTPS://BUCKS.APP/job/$id"))
        assertNull(Asks.cardFromLink("https://bucks.app/plan/$id"))
        assertNull(Asks.cardFromLink("https://example.com/listing/$id"))
        assertNull(Asks.cardFromLink("https://bucks.app/listing/not-an-id"))
        assertNull(Asks.cardFromLink(null))
    }

    @Test fun anAnswerWithACardCarriesItsLinkAndGivesBackTheNote() {
        val ref = CardRef("listing", id.lowercase())
        val body = Asks.answerBody(" they fixed mine ", ref, "Cool Air AC")
        assertEquals("they fixed mine\nCool Air AC · https://bucks.app/listing/${id.lowercase()}", body)
        // card_guard needs a link in the body.
        assertTrue(Regex("(?i)(https?://|bucks\\.app/)\\S+").containsMatchIn(body))
        val a = AskAnswer(commentId = "c", authorId = "a", body = body, card = ref.json(), createdAt = "2027-01-01T00:00:00Z")
        assertEquals(ref, a.cardRef); assertEquals("they fixed mine", a.note)
        assertEquals("just a note", Asks.answerBody(" just a note ", null, ""))
        assertTrue(Asks.canSend("", ref)); assertTrue(Asks.canSend("hi", null)); assertFalse(Asks.canSend("  ", null))
    }

    @Test fun tellMeWhenOneJoinsWaitsForTheQuestionsWords() {
        assertEquals("Who fixes ACs near Kakkanad", Asks.notifyQuery("  Who fixes ACs near Kakkanad??  "))
        assertEquals(60, Asks.notifyQuery("a".repeat(100)).length)
    }

    @Test fun askAlertsAreOffUnlessTurnedOn() {
        fun n(s: String): JsonObject = Json.parseToJsonElement(s).jsonObject
        assertFalse(Asks.alertsOn(n("{}")))
        assertFalse(Asks.alertsOn(n("""{"messages": true}""")))
        assertTrue(Asks.alertsOn(n("""{"asks": true}""")))
        assertFalse(Asks.alertsOn(n("""{"asks": false}""")))
    }

    @Test fun askStateIsAskedOnceAMinuteAtMost200AtATime() {
        val now = 1_000_000L
        assertEquals(listOf("a", "c"), Asks.due(listOf("a", "b", "a", "c"), mapOf("b" to now - 10_000), now, 60_000))
        assertEquals(listOf("b"), Asks.due(listOf("b"), mapOf("b" to now - 61_000), now, 60_000))
        assertEquals(200, Asks.due((1..300).map { "p$it" }, emptyMap(), now, 60_000).size)
    }

    @Test fun anAskStateDecodesAndKnowsWhenSolved() {
        val j = Json { ignoreUnknownKeys = true }
        val s = j.decodeFromString(AskState.serializer(), """{"post_id":"p","solved_comment_id":null,"answers":3}""")
        assertEquals(3, s.answers); assertFalse(s.solved)
        assertTrue(s.copy(solvedCommentId = "c").solved)
        val a = j.decodeFromString(AskAnswer.serializer(), """{"comment_id":"c","author_id":"a","author_name":null,"author_photo":null,"body":"hi","card":null,"created_at":"t","syncs_up":0,"up":0,"solved":false}""")
        assertNull(a.cardRef); assertEquals("hi", a.note)
    }
}
