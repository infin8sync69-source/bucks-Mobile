package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Raw database wording never reaches people; our own sentences do. Same cases as iOS's RawDbTextTests. */
class RawDbTextTest {
    @Test fun ourOwnSentencesPassThrough() {
        assertNull(rawDbText("Only the shop can accept this order"))
        assertNull(rawDbText("That number is already a trusted contact"))
        assertNull(rawDbText(""))
    }

    @Test fun constraintsAndPoliciesAreNamedPlainly() {
        assertEquals(RawDbText.DUPLICATE, rawDbText("duplicate key value violates unique constraint \"vehicles_plate_key\""))
        assertEquals(RawDbText.NOT_ALLOWED, rawDbText("new row violates row-level security policy for table \"posts\""))
        assertEquals(RawDbText.NOT_ALLOWED, rawDbText("permission denied for table notifications"))
        assertEquals(RawDbText.UNAVAILABLE, rawDbText("Could not find the function public.save_card(p_id) in the schema cache"))
        assertEquals(RawDbText.UNAVAILABLE, rawDbText("function public.plan_rsvp(uuid, text) does not exist"))
        assertEquals(RawDbText.TOO_LONG, rawDbText("value too long for type character varying(120)"))
    }

    @Test fun everythingElseInternalGetsTheFallback() {
        assertEquals(RawDbText.INTERNAL, rawDbText("new row for relation \"listings\" violates check constraint \"listings_kind_check\""))
        assertEquals(RawDbText.INTERNAL, rawDbText("insert or update on table \"orders\" violates foreign key constraint \"orders_listing_id_fkey\""))
        assertEquals(RawDbText.INTERNAL, rawDbText("invalid input syntax for type uuid: \"x\""))
        assertEquals(RawDbText.INTERNAL, rawDbText("JWT expired"))
        assertEquals(RawDbText.INTERNAL, rawDbText("{\"code\":\"PGRST301\"}"))
    }

    @Test fun theServerSentenceIsUnwrapped() {
        val e = RuntimeException("""{"code":"P0001","details":null,"hint":null,"message":"Only the shop can accept this order"}""")
        assertEquals("Only the shop can accept this order", serverSentence(e))
        assertEquals("Quoted \"name\" here", serverSentence(RuntimeException("""{"message":"Quoted \"name\" here"}""")))
        assertNull(serverSentence(RuntimeException("")))
    }
}
