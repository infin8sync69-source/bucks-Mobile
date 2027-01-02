import Foundation
import Testing
@testable import BucksCore

/// Raw database wording never reaches people; our own sentences do. Same cases as Android's RawDbTextTest.
@Suite struct RawDbTextTests {
    @Test func ourOwnSentencesPassThrough() {
        #expect(rawDbText("Only the shop can accept this order") == nil)
        #expect(rawDbText("That number is already a trusted contact") == nil)
        #expect(rawDbText("") == nil)
    }
    @Test func constraintsAndPoliciesAreNamedPlainly() {
        #expect(rawDbText(#"duplicate key value violates unique constraint "vehicles_plate_key""#) == .duplicate)
        #expect(rawDbText(#"new row violates row-level security policy for table "posts""#) == .notAllowed)
        #expect(rawDbText("permission denied for table notifications") == .notAllowed)
        #expect(rawDbText("Could not find the function public.save_card(p_id) in the schema cache") == .unavailable)
        #expect(rawDbText("function public.plan_rsvp(uuid, text) does not exist") == .unavailable)
        #expect(rawDbText("value too long for type character varying(120)") == .tooLong)
    }
    @Test func everythingElseInternalGetsTheFallback() {
        #expect(rawDbText(#"new row for relation "listings" violates check constraint "listings_kind_check""#) == .internal)
        #expect(rawDbText(#"insert or update on table "orders" violates foreign key constraint "orders_listing_id_fkey""#) == .internal)
        #expect(rawDbText(#"invalid input syntax for type uuid: "x""#) == .internal)
        #expect(rawDbText("JWT expired") == .internal)
        #expect(rawDbText(#"{"code":"PGRST301"}"#) == .internal)
    }
    @Test func friendlyErrorShowsOurSentenceAndHidesTheRest() {
        #expect(friendlyError(BackendError.http(status: 400, body: #"{"code":"P0001","message":"only the shop can accept this order"}"#)) == "Only the shop can accept this order")
        #expect(friendlyError(BackendError.http(status: 409, body: #"{"code":"23505","message":"duplicate key value violates unique constraint \"vehicles_plate_key\""}"#)) == "That's already saved.")
        #expect(friendlyError(BackendError.http(status: 403, body: #"{"message":"permission denied for table posts"}"#)) == "You can't do that here.")
        #expect(friendlyError(BackendError.http(status: 400, body: #"{"message":"invalid input syntax for type uuid"}"#), fallback: "Couldn't save.") == "Couldn't save.")
        #expect(friendlyError(BackendError.http(status: 400, body: "")) == "Something went wrong. Try again.")
        #expect(friendlyError(BackendError.transport("offline")) == "Couldn't reach Bucks. Check your connection and try again.")
    }
}
