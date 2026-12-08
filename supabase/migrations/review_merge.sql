-- One review() again. trust_phase0.sql renamed the 5-argument review() to review_v0 and added review(..., p_reason text default null);
-- hardening_dispatch.sql then re-created a 5-argument review() with its own checks. Two overloads meant a call with the five common
-- named arguments matched both ("function review(...) is not unique"): the iOS app's reviews failed, and the 5-argument version also
-- added to listings.trust_up/down by hand on top of recount_listing_trust (trust_phase0.sql), counting each review twice.
-- This keeps the 6-argument signature (p_reason optional) with trust_phase0's rules (vote is 1 or -1, a down needs a reason, the
-- trigger recounts trust) plus hardening_dispatch's checks (a ride is paid before it's reviewed, no review of a trip or order that
-- was too short, at most 3 reviews a day), and drops the 5-argument one. Safe to run more than once. Apply after pilot_grants.sql.
set search_path = public, extensions;

drop function if exists public.review(uuid, uuid, uuid, integer, text);

revoke execute on function public.review(uuid, uuid, uuid, int, text, text) from public, anon;
grant execute on function public.review(uuid, uuid, uuid, int, text, text) to authenticated;

-- A review through the old 5-argument version left its listing one too high (the trigger's recount, then the hand-made +1). Recount
-- every listing once from its reviews, which is what recount_listing_trust maintains from here on.
update public.listings l set trust_up = c.up, trust_down = c.down
  from (select x.id, (select count(*) from public.reviews r where r.listing_id = x.id and r.vote > 0)::int as up,
                     (select count(*) from public.reviews r where r.listing_id = x.id and r.vote < 0)::int as down from public.listings x) c
 where c.id = l.id and (l.trust_up, l.trust_down) is distinct from (c.up, c.down);
