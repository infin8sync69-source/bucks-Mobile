-- Discovery decisions D1–D7 (docs/DISCOVERY_ALGORITHMS.md §11, decided 2026-12-02 in GLASS_REDESIGN_HANDOFF.md §6d): the server parts that
-- discovery Phase 0 (search_quality2.sql, discovery_log.sql, demand_loop.sql) did not already cover.
--
--   D1  Personalised order for adults with a visible switch: search_v2 moves a page that people I sync with recommend up by up to 6
--       places within its section, only when personalised_for(me()) (social_phase1b.sql: adults with user_settings.personalise on;
--       never under-18s). explore_v2 and suggest_listings follow the same switch (social_phase1b.sql).
--   D2  Search logging under the analytics switch: already built in discovery_log.sql on the stricter side (under-18s, unknown ages and
--       anyone who opted out are not logged at all, not even counted). Nothing changes here.
--   D3  Ships-to-you as its own section after local results: search_v2 returns section LOCAL (within the radius) or SHIPS (a shop that
--       ships India-wide from further away), LOCAL always first.
--   D4  "Online" is one signal, not the first sort key: search_quality2.sql already orders by relevance first and online after it.
--       search_v2 adds p_open_now, a filter on the page's open/online switch (listings.online). Opening hours are free text
--       (details.hours) and are not parsed.
--   D5  English and Hinglish until native reviewers are named: every seed lexicon row in another language (Kannada, Tamil, Telugu,
--       Malayalam and Marathi in Latin letters, and all six scripts) that no person has reviewed is set to 'proposed', so search stops
--       using it. Staff release a language once its reviewer has checked it: select lexicon_release_lang('kn', 'Reviewer name').
--   D6  Demand stats staff-only: demand_report and discovery_report already refuse anyone not in staff (demand_loop.sql,
--       discovery_log.sql). Nothing changes here.
--   D7  The feed stays in time order (plus the owner's filters): feed_v2 defaults to NEWEST (social_phase1b.sql).
--
-- search_listings stays as it is for app builds already out. Safe to run more than once. Apply after social_phase1b.sql.
set search_path = public, extensions;

-- ---------- D5: hold the unreviewed languages ----------
update public.search_lexicon
   set status = 'proposed', note = btrim(coalesce(note, '') || ' [held: D5]')
 where status = 'live' and source = 'seed' and reviewed_at is null and lang not in ('en', 'hi-Latn');

create or replace function public.lexicon_release_lang(p_lang text, p_reviewer text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare n int;
begin
  if not is_staff() then raise exception 'staff only' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reviewer, ''))) < 2 then raise exception 'name the native speaker who reviewed it'; end if;
  update search_lexicon set status = 'live', reviewed_by = btrim(p_reviewer), reviewed_at = now(),
                            note = nullif(btrim(replace(coalesce(note, ''), '[held: D5]', '')), '')
   where lang = p_lang and status = 'proposed' and coalesce(note, '') like '%[held: D5]%';
  get diagnostics n = row_count;
  return n;
end $$;

-- ---------- D1, D3, D4: search_v2 ----------
-- The rows of search_listings (same words, same matching, same order inside a section), plus:
--   section               LOCAL (within radius_m) or SHIPS (ships India-wide from further away); LOCAL comes first.
--   synced_recommenders   how many adults I sync with recommended the page (in person or with a ↑ review).
--   personalised          whether that number moved the page (D1): each such person lifts it 2 places, at most 6.
--   rank                  the position in this answer, from 1.
--   why                   reason codes for the app's own words: PRODUCT:<item>, NEAR:<km>, RECOMMENDED:<↑>, SYNCED:<n>, OPEN_NOW, SHIPS.
-- p_open_now: only pages whose owner has them switched on (listings.online).
create or replace function public.search_v2(q text, lat double precision, lng double precision, radius_m int default 10000, kinds text[] default null,
                                            lim int default 40, services text[] default null, p_open_now boolean default false)
returns table (id uuid, kind text, title text, category text, description text, photo_url text, area text, online boolean, trust_up int, trust_down int,
               details jsonb, distance_m double precision, matched_item text, min_price int, type_key text, group_key text, owner_id uuid, owner_name text,
               matched_price int, section text, synced_recommenders int, personalised boolean, rank int, why text[])
language sql stable security definer set search_path = public, extensions as $$
  with opt as (select least(greatest(coalesce(radius_m, 10000), 0), 50000) r, personalised_for(me()) pers),
  mine as (
    select x.pid from (select case when s.requester_id = me() then s.addressee_id else s.requester_id end pid
                       from syncs s where s.status = 'ACCEPTED' and me() in (s.requester_id, s.addressee_id)) x
    where not is_minor(x.pid)
  ),
  s as (select x.* from public.search_listings(q, lat, lng, radius_m, kinds, 100, services) with ordinality as x),
  e as (
    select s.*, case when s.distance_m is not null and s.distance_m <= opt.r then 'LOCAL' else 'SHIPS' end sect,
           (select count(distinct w.pid) from (select r.recommender_id pid from recommendations r where r.listing_id = s.id
                                               union select v.author_id from reviews v where v.listing_id = s.id and v.vote = 1) w
              join mine on mine.pid = w.pid)::int srec
    from s cross join opt
    where not coalesce(p_open_now, false) or s.online
  ),
  o as (
    select e.*, row_number() over (order by (e.sect = 'SHIPS'),
                                            case when opt.pers then e.ordinality - 2 * least(e.srec, 3) else e.ordinality end,
                                            e.ordinality)::int rk
    from e cross join opt
  )
  select o.id, o.kind, o.title, o.category, o.description, o.photo_url, o.area, o.online, o.trust_up, o.trust_down, o.details, o.distance_m,
         o.matched_item, o.min_price, o.type_key, o.group_key, o.owner_id, o.owner_name, o.matched_price,
         o.sect, o.srec, opt.pers and o.srec > 0, o.rk,
         array_remove(array[
           case when o.matched_item is not null then 'PRODUCT:' || o.matched_item end,
           case when o.sect = 'LOCAL' and o.distance_m is not null then 'NEAR:' || round((o.distance_m / 1000.0)::numeric, 1)::text end,
           case when o.trust_up > 0 then 'RECOMMENDED:' || o.trust_up end,
           case when o.srec > 0 then 'SYNCED:' || o.srec end,
           case when o.online then 'OPEN_NOW' end,
           case when o.sect = 'SHIPS' then 'SHIPS' end], null)
  from o cross join opt
  where me() is not null
  order by o.rk
  limit greatest(1, least(coalesce(lim, 40), 100))
$$;

revoke all on function public.lexicon_release_lang(text, text) from public, anon;
grant execute on function public.lexicon_release_lang(text, text) to authenticated;   -- refuses anyone not in staff
revoke all on function public.search_v2(text, double precision, double precision, int, text[], int, text[], boolean) from public, anon;
grant execute on function public.search_v2(text, double precision, double precision, int, text[], int, text[], boolean) to authenticated;
