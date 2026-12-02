-- Phase 1b of the glass redesign: the social backend (docs/design/GLASS_REDESIGN_HANDOFF.md §6a, §6d; SOCIAL_AND_ALGORITHMS_AUDIT.md §6).
--
--   B1  feed_v2: only posts from me, the people I sync with and the pages I sync with. feed() and feed_synced() stay for older builds;
--       feed() keeps its Public and Local branches until settings.feed_legacy_public is set to 0.
--   B2  feed_v2(p_sort, p_kind): NEWEST (default, D7: the feed stays in time order) or RECOMMENDED (the Wilson lower bound of the post's
--       ↑/↓ over the last p_days days); ALL, VIDEO, IMAGE or FILE.
--   B3  explore_v2(p_scope, p_kind, ...): RECOMMENDED (today's explore), NEARBY (Public and Local posts within the radius from people
--       and pages I don't sync with) and POPULAR (the same pool, only posts with ↑, best first: "Popular near you" when my syncs have
--       recommended nothing). Every row says why it is there (reason). explore() now answers through explore_v2.
--       popular_pages_near: pages near me by trust, never from syncs, for the same fallback.
--   B4  People: user_settings.sync_auto_accept (off by default). request_sync accepts at once when the other person switched it on,
--       except when either of the two is under 18. Pages: listings.sync_approval AUTO (as today) or MANUAL. With MANUAL, a sync
--       (sync_page, or an older build's direct insert into listing_syncs) waits in listing_sync_requests until the page's owner or an
--       admin answers (respond_page_sync). listing_syncs keeps holding accepted syncs only, so every reader of it stays right.
--   B5  Person trust: profiles.trust_up / trust_down were already recounted from profile_votes (trust_phase0.sql), but only drivers
--       could vote (rate_rider). Shops can now rate the buyer of a delivered order (rate_buyer), and person_trust(p) returns the
--       numbers with a percentage only from person_trust_min_votes (5) votes.
--   Under-18s (§6d, strict):
--       their votes never count: post ↑/↓, page and person trust, product ↑/↓ and every "N people you sync with recommended" leave them
--       out (the votes are kept, and count once the person is 18 and anything is recounted);
--       sync auto-accept is off and can't be switched on (and is ignored at request time for a minor on either side);
--       no personalised ranking (user_settings.personalise is forced off; personalised_for() is false for them whatever is stored);
--       never shown to strangers in Explore (NEARBY, POPULAR and the public part of RECOMMENDED leave out a minor's posts unless I
--       sync with them or their page).
--   D1  user_settings.personalise (on by default for adults, the visible switch). Read with personalised_for(); used by explore_v2,
--       suggest_listings and search_v2 (discovery_phase1b.sql).
--
-- Unknown ages (no date of birth yet) are treated as adults, as suggest_people already does.
-- Safe to run more than once. Apply after search_quality2.sql (it uses search_trust) and the files before it (supabase/apply_all.sh does).
set search_path = public, extensions;

insert into public.settings (key, value) values
  ('feed_legacy_public', 1),          -- 1: feed() still shows Public and Local posts (older builds); 0: feed() is synced-only like feed_v2
  ('person_trust_min_votes', 5),      -- person_trust shows a percentage from this many counted votes
  ('page_sync_request_cap', 50)       -- pending page-sync requests one person may have at once
on conflict (key) do nothing;

-- ---------- 1. preferences: sync auto-accept (B4) and personalised order (D1) ----------
alter table public.user_settings add column if not exists sync_auto_accept boolean not null default false;
alter table public.user_settings add column if not exists personalise boolean not null default true;

-- settings_of built its default row by position, which breaks as soon as user_settings gains a column. Now by name; a column added later
-- takes null here unless it is listed.
create or replace function public.settings_of(p uuid) returns public.user_settings language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select s from user_settings s where s.profile_id = p),
                  jsonb_populate_record(null::user_settings, jsonb_build_object(
                    'profile_id', p, 'who_can_message', 'SYNCED', 'who_can_sync', 'EVERYONE', 'moments_audience', 'SYNCED',
                    'read_receipts', true, 'show_online', true, 'discoverable', true, 'notify', '{}'::jsonb, 'quiet_hours', null,
                    'app', '{}'::jsonb, 'updated_at', now(), 'sync_auto_accept', false, 'personalise', true)))
$$;

-- social_safety.sql's guard, plus: a minor's auto-accept and personalised order are always off.
create or replace function public.guard_minor_settings() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare band text := age_band_of(new.profile_id);
begin
  if band in ('CHILD', 'TEEN') then
    if new.who_can_message = 'EVERYONE' then new.who_can_message := 'SYNCED'; end if;
    if new.moments_audience = 'LOCAL' then new.moments_audience := 'SYNCED'; end if;
    if band = 'CHILD' then new.discoverable := false; new.who_can_sync := 'NOBODY'; end if;
    new.sync_auto_accept := false;
    new.personalise := false;
  end if;
  return new;
end $$;

-- Personalised order (D1): adults who left the switch on. Under-18s never, whatever is stored.
create or replace function public.personalised_for(p uuid) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select p is not null and not is_minor(p) and coalesce((select s.personalise from user_settings s where s.profile_id = p), true)
$$;

-- What the Settings screen shows: the effective values (a minor sees both off and can't change them).
create or replace function public.my_social_prefs() returns table (sync_auto_accept boolean, personalise boolean, can_change boolean)
language sql stable security definer set search_path = public, extensions as $$
  select coalesce(s.sync_auto_accept, false) and not is_minor(me()), personalised_for(me()), not is_minor(me())
  from (select me() m) x left join user_settings s on s.profile_id = x.m
  where me() is not null
$$;

create or replace function public.set_social_prefs(p_sync_auto_accept boolean default null, p_personalise boolean default null)
returns table (sync_auto_accept boolean, personalise boolean, can_change boolean)
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me();
begin
  if my is null then raise exception 'sign in first'; end if;
  if is_minor(my) and (coalesce(p_sync_auto_accept, false) or coalesce(p_personalise, false)) then
    raise exception 'this setting is off for people under 18';
  end if;
  insert into user_settings (profile_id) values (my) on conflict (profile_id) do nothing;
  update user_settings u set sync_auto_accept = coalesce(p_sync_auto_accept, u.sync_auto_accept),
                             personalise = coalesce(p_personalise, u.personalise), updated_at = now()
   where u.profile_id = my;
  return query select * from my_social_prefs();
end $$;

-- ---------- 2. people: sync requests honour auto-accept (B4) ----------
-- schema.sql's request_sync, plus: when the other person accepts automatically (and neither of us is under 18), the sync is accepted at
-- once. The row is written as ACCEPTED, so the "wants to sync" push (notify: INSERT of a PENDING row) is not sent; they get an in-app
-- note instead.
create or replace function public.request_sync(p_other uuid) returns text language plpgsql security definer set search_path = public, extensions as $$
declare other_setting text; auto boolean;
begin
  if me() is null then raise exception 'sign in first'; end if;
  if p_other = me() then raise exception 'that is you'; end if;
  if blocked_between(me(), p_other) then raise exception 'you cannot sync with this person'; end if;
  if exists (select 1 from syncs where status = 'ACCEPTED' and ((requester_id = me() and addressee_id = p_other) or (requester_id = p_other and addressee_id = me()))) then
    return 'ACCEPTED';
  end if;
  if exists (select 1 from syncs where requester_id = p_other and addressee_id = me() and status = 'PENDING') then
    update syncs set status = 'ACCEPTED' where requester_id = p_other and addressee_id = me(); return 'ACCEPTED';   -- they asked first
  end if;
  select who_can_sync, sync_auto_accept into other_setting, auto from settings_of(p_other);
  if other_setting = 'NOBODY' then raise exception 'this person is not accepting sync requests'; end if;
  if coalesce(auto, false) and not is_minor(p_other) and not is_minor(me()) then
    insert into syncs (requester_id, addressee_id, status) values (me(), p_other, 'ACCEPTED')
      on conflict (requester_id, addressee_id) do update set status = 'ACCEPTED';
    perform push_note(p_other, 'SYNC_AUTO', pname(me()) || ' synced with you', 'You accept sync requests automatically. Change it in Settings.', 'sync');
    return 'ACCEPTED';
  end if;
  insert into syncs (requester_id, addressee_id) values (me(), p_other) on conflict do nothing;
  return 'PENDING';
end $$;

-- ---------- 3. pages: AUTO or MANUAL approval of syncs (B4) ----------
alter table public.listings add column if not exists sync_approval text not null default 'AUTO';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'listings_sync_approval_ok') then
    alter table public.listings add constraint listings_sync_approval_ok check (sync_approval in ('AUTO', 'MANUAL'));
  end if;
end $$;

create table if not exists public.listing_sync_requests (
  profile_id  uuid not null references public.profiles on delete cascade,
  listing_id  uuid not null references public.listings on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (profile_id, listing_id)
);
create index if not exists listing_sync_requests_by_listing on public.listing_sync_requests (listing_id, created_at);
alter table public.listing_sync_requests enable row level security;
drop policy if exists lsync_req_read on public.listing_sync_requests;
create policy lsync_req_read on public.listing_sync_requests for select to authenticated
  using (profile_id = public.me() or public.can_manage_listing(listing_id));
revoke all on public.listing_sync_requests from public, anon, authenticated;
grant select on public.listing_sync_requests to authenticated;

-- Every new row of listing_syncs passes here, from sync_page or from an older build's direct insert. A MANUAL page's sync becomes a
-- request instead (the insert writes nothing); its team is told once. Members of the page, and respond_page_sync, pass straight through.
create or replace function public.listing_sync_gate() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare l listings; n int;
begin
  if coalesce(current_setting('bucks.page_sync_approved', true), '') = 'on' then return new; end if;
  select * into l from listings where id = new.listing_id;
  if not found then return new; end if;
  if blocked_between(new.profile_id, l.owner_id) then raise exception 'you cannot sync with this page'; end if;
  if l.sync_approval = 'MANUAL' and not exists (select 1 from listing_members m where m.listing_id = l.id and m.profile_id = new.profile_id) then
    select count(*) into n from listing_sync_requests where profile_id = new.profile_id;
    if n >= coalesce(setting('page_sync_request_cap'), 50) then raise exception 'too many sync requests waiting; try again when some are answered'; end if;
    insert into listing_sync_requests (profile_id, listing_id) values (new.profile_id, new.listing_id) on conflict do nothing;
    if found then
      perform push_note_team(l.id, 'PAGE_SYNC_REQUEST', pname(new.profile_id) || ' wants to sync with ' || l.title,
                             'Approve or decline in the page''s sync requests.', 'page_sync/' || l.id);
    end if;
    return null;
  end if;
  delete from listing_sync_requests where profile_id = new.profile_id and listing_id = new.listing_id;
  return new;
end $$;
drop trigger if exists listing_sync_gate on public.listing_syncs;
create trigger listing_sync_gate before insert on public.listing_syncs for each row execute function public.listing_sync_gate();

-- ACCEPTED (synced now), PENDING (waiting for the page) or NONE.
create or replace function public.page_sync_state(p_listing uuid) returns text language sql stable security definer set search_path = public, extensions as $$
  select case when exists (select 1 from listing_syncs where profile_id = me() and listing_id = p_listing) then 'ACCEPTED'
              when exists (select 1 from listing_sync_requests where profile_id = me() and listing_id = p_listing) then 'PENDING'
              else 'NONE' end
  where me() is not null
$$;

create or replace function public.sync_page(p_listing uuid) returns text language plpgsql security definer set search_path = public, extensions as $$
begin
  if me() is null then raise exception 'sign in first'; end if;
  if not exists (select 1 from listings where id = p_listing and (status = 'LIVE' or listing_role(id) is not null)) then
    raise exception 'this page is not live';
  end if;
  insert into listing_syncs (profile_id, listing_id) values (me(), p_listing) on conflict do nothing;
  return page_sync_state(p_listing);
end $$;

-- Leaves the page, or withdraws a request that is still waiting.
create or replace function public.unsync_page(p_listing uuid) returns void language sql security definer set search_path = public, extensions as $$
  delete from listing_syncs where profile_id = me() and listing_id = p_listing;
  delete from listing_sync_requests where profile_id = me() and listing_id = p_listing;
$$;

-- For the page's owner and admins: who is waiting, oldest first.
create or replace function public.page_sync_requests(p_listing uuid, lim int default 50)
returns table (profile_id uuid, name text, short_code text, photo_url text, area text, requested_at timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  select p.id, p.name, p.short_code, p.photo_url, p.area, r.created_at
  from listing_sync_requests r join profiles p on p.id = r.profile_id
  where r.listing_id = p_listing and can_manage_listing(p_listing) and p.status = 'ACTIVE'
  order by r.created_at, p.id
  limit greatest(1, least(coalesce(lim, 50), 200))
$$;

create or replace function public.respond_page_sync(p_listing uuid, p_profile uuid, p_accept boolean) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare t text;
begin
  if not can_manage_listing(p_listing) then raise exception 'only the page''s owner or an admin can answer sync requests'; end if;
  delete from listing_sync_requests where listing_id = p_listing and profile_id = p_profile;
  if not found then raise exception 'no such request'; end if;
  if not coalesce(p_accept, false) then return 'DECLINED'; end if;
  perform set_config('bucks.page_sync_approved', 'on', true);
  insert into listing_syncs (profile_id, listing_id) values (p_profile, p_listing) on conflict do nothing;
  perform set_config('bucks.page_sync_approved', '', true);
  select title into t from listings where id = p_listing;
  perform push_note(p_profile, 'PAGE_SYNC_ACCEPTED', coalesce(t, 'A page') || ' accepted your sync', 'Its posts now show in your Feed.', 'listing/' || p_listing);
  return 'ACCEPTED';
end $$;

-- AUTO or MANUAL. Switching back to AUTO accepts everyone still waiting.
create or replace function public.set_page_sync_approval(p_listing uuid, p_mode text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare m text := upper(btrim(coalesce(p_mode, '')));
begin
  if not can_manage_listing(p_listing) then raise exception 'only the page''s owner or an admin can change this'; end if;
  if m not in ('AUTO', 'MANUAL') then raise exception 'choose AUTO or MANUAL'; end if;
  update listings set sync_approval = m where id = p_listing;
  if m = 'AUTO' then
    perform set_config('bucks.page_sync_approved', 'on', true);
    insert into listing_syncs (profile_id, listing_id) select r.profile_id, r.listing_id from listing_sync_requests r where r.listing_id = p_listing on conflict do nothing;
    perform set_config('bucks.page_sync_approved', '', true);
    delete from listing_sync_requests where listing_id = p_listing;
  end if;
  return m;
end $$;

-- The requests I sent that are still waiting.
create or replace function public.my_page_sync_requests()
returns table (listing_id uuid, title text, kind text, photo_url text, requested_at timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  select l.id, l.title, l.kind, l.photo_url, r.created_at
  from listing_sync_requests r join listings l on l.id = r.listing_id
  where r.profile_id = me()
  order by r.created_at desc
$$;

-- ---------- 4. under-18s' votes never count (§6d) ----------
-- Counters leave minors' votes out. The votes themselves are kept (a minor still sees their own arrow).
create or replace function public.post_counts() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare pid uuid := coalesce(new.post_id, old.post_id);
begin
  update posts set up = (select count(*) from post_votes where post_id = pid and vote = 1 and not is_minor(profile_id)),
                   down = (select count(*) from post_votes where post_id = pid and vote = -1 and not is_minor(profile_id)),
                   comments = (select count(*) from post_comments where post_id = pid) where id = pid;
  return null;
end $$;

create or replace function public.recount_listing_trust() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare lid uuid := coalesce(new.listing_id, old.listing_id);
begin
  update listings set trust_up = (select count(*) from reviews where listing_id = lid and vote > 0 and not is_minor(author_id)),
                      trust_down = (select count(*) from reviews where listing_id = lid and vote < 0 and not is_minor(author_id))
   where id = lid;
  return new;
end $$;

create or replace function public.recount_profile_trust() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare sid uuid := coalesce(new.subject_id, old.subject_id);
begin
  update profiles set trust_up = (select count(*) from profile_votes where subject_id = sid and vote > 0 and not is_minor(voter_id)),
                      trust_down = (select count(*) from profile_votes where subject_id = sid and vote < 0 and not is_minor(voter_id))
   where id = sid;
  return null;
end $$;

create or replace function public.product_ratings_summary(p_listing uuid) returns table (product_key text, up int, down int, comments int, mine int)
language sql stable security definer set search_path = public, extensions as $$
  select r.product_key, (count(*) filter (where r.vote = 1 and not public.is_minor(r.profile_id)))::int,
         (count(*) filter (where r.vote = -1 and not public.is_minor(r.profile_id)))::int,
         (count(*) filter (where r.comment <> ''))::int, (max(r.vote) filter (where r.profile_id = public.me()))::int
  from public.product_ratings r
  where r.listing_id = p_listing and not public.blocked_between(public.me(), r.profile_id)
  group by r.product_key
$$;

-- Everything one person voted on, counted again. Runs when their date of birth is first recorded (or corrected by staff).
create or replace function public.recount_votes_of(p uuid) returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  update posts x set up = (select count(*) from post_votes v where v.post_id = x.id and v.vote = 1 and not is_minor(v.profile_id)),
                     down = (select count(*) from post_votes v where v.post_id = x.id and v.vote = -1 and not is_minor(v.profile_id))
   where x.id in (select post_id from post_votes where profile_id = p);
  update listings x set trust_up = (select count(*) from reviews r where r.listing_id = x.id and r.vote > 0 and not is_minor(r.author_id)),
                        trust_down = (select count(*) from reviews r where r.listing_id = x.id and r.vote < 0 and not is_minor(r.author_id))
   where x.id in (select listing_id from reviews where author_id = p);
  update profiles x set trust_up = (select count(*) from profile_votes v where v.subject_id = x.id and v.vote > 0 and not is_minor(v.voter_id)),
                        trust_down = (select count(*) from profile_votes v where v.subject_id = x.id and v.vote < 0 and not is_minor(v.voter_id))
   where x.id in (select subject_id from profile_votes where voter_id = p);
end $$;
create or replace function public.recount_on_band() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if tg_op = 'INSERT' or new.age_band is distinct from old.age_band then perform recount_votes_of(new.profile_id); end if;
  return null;
end $$;
drop trigger if exists profile_safety_recount on public.profile_safety;
create trigger profile_safety_recount after insert or update of age_band on public.profile_safety for each row execute function public.recount_on_band();

-- ---------- 5. person trust (B5) ----------
alter table public.profile_votes add column if not exists order_id uuid references public.orders(id) on delete set null;
create unique index if not exists profile_votes_one_per_order on public.profile_votes (voter_id, order_id) where order_id is not null;

-- The shop (owner or admin) rates the buyer of a delivered order, within 30 days. A ↓ needs a reason.
create or replace function public.rate_buyer(p_order uuid, p_vote int, p_comment text default '', p_reason text default null) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare o orders;
begin
  if p_vote not in (1, -1) then raise exception 'choose recommend or not recommend'; end if;
  select * into o from orders where id = p_order;
  if not found or not can_manage_listing(o.listing_id) or o.status <> 'DELIVERED' then raise exception 'you can rate the customer after the order is delivered'; end if;
  if o.created_at < now() - interval '30 days' then raise exception 'this order is too old to rate'; end if;
  if o.buyer_id = me() then raise exception 'you cannot rate yourself'; end if;
  if p_vote < 0 and coalesce(p_reason, '') not in ('LATE', 'QUALITY', 'PRICE', 'BEHAVIOUR', 'SAFETY', 'OTHER') then raise exception 'pick what went wrong'; end if;
  if exists (select 1 from profile_votes where order_id = p_order and voter_id in (select m.profile_id from listing_members m where m.listing_id = o.listing_id)) then
    raise exception 'this order''s customer is already rated';
  end if;
  insert into profile_votes (subject_id, voter_id, order_id, vote, reason, comment)
  values (o.buyer_id, me(), p_order, p_vote, case when p_vote < 0 then p_reason end, left(btrim(coalesce(p_comment, '')), 500));
end $$;

-- A person's trust as the apps show it. pct is null until there are person_trust_min_votes counted votes (then the app may show
-- "N% recommend"); minors' votes are never counted. Blocked people get nothing.
create or replace function public.person_trust(p_profile uuid)
returns table (up int, down int, votes int, pct int, shown boolean)
language sql stable security definer set search_path = public, extensions as $$
  select p.trust_up, p.trust_down, p.trust_up + p.trust_down,
         case when p.trust_up + p.trust_down >= coalesce(setting('person_trust_min_votes'), 5)
              then round(100.0 * p.trust_up / (p.trust_up + p.trust_down))::int end,
         p.trust_up + p.trust_down >= coalesce(setting('person_trust_min_votes'), 5)
  from profiles p
  where p.id = p_profile and p.status = 'ACTIVE' and me() is not null and not blocked_between(me(), p_profile)
$$;

-- ---------- 6. Feed (B1, B2) ----------
-- Which posts a media filter keeps (the rules explore() used).
create or replace function public.post_media_is(media jsonb, k text) returns boolean language sql immutable parallel safe set search_path = public, extensions as $$
  select case upper(coalesce(k, 'ALL'))
    when 'VIDEO' then exists (select 1 from jsonb_array_elements(case when jsonb_typeof(media) = 'array' then media else '[]'::jsonb end) m
                              where m->>'mime' like 'video/%' or m->>'path' ilike '%.mp4')
    when 'IMAGE' then exists (select 1 from jsonb_array_elements(case when jsonb_typeof(media) = 'array' then media else '[]'::jsonb end) m
                              where m->>'mime' like 'image/%' and m->>'path' not ilike '%.mp4')
    when 'FILE'  then exists (select 1 from jsonb_array_elements(case when jsonb_typeof(media) = 'array' then media else '[]'::jsonb end) m
                              where m->>'mime' <> '' and m->>'mime' not like 'image/%' and m->>'mime' not like 'video/%' and m->>'path' not ilike '%.mp4')
    else true end
$$;

-- p_sort NEWEST (default): newest first, page with [before] = the last row's created_at.
--        RECOMMENDED: posts of the last p_days days (default 30), best first by the Wilson lower bound of ↑/↓; page with p_offset.
-- p_kind ALL (default), VIDEO, IMAGE or FILE. Unknown values fall back to the defaults.
create or replace function public.feed_v2(p_sort text default 'NEWEST', p_kind text default 'ALL', before timestamptz default null,
                                          p_offset int default 0, lim int default 30, p_days int default 30)
returns table (id uuid, author_id uuid, author_name text, author_code text, listing_id uuid, listing_title text, body text, media jsonb, visibility text, area text,
               up int, down int, comments int, my_vote smallint, created_at timestamptz, synced boolean)
language sql stable security definer set search_path = public, extensions as $$
  with o as (select upper(coalesce(p_sort, 'NEWEST')) = 'RECOMMENDED' rec)
  select p.id, p.author_id, a.name, a.short_code, p.listing_id, l.title, p.body, p.media, p.visibility, p.area, p.up, p.down, p.comments,
         (select v.vote from post_votes v where v.post_id = p.id and v.profile_id = me()), p.created_at, synced(me(), p.author_id)
  from posts p join profiles a on a.id = p.author_id left join listings l on l.id = p.listing_id cross join o
  where me() is not null and can_see_post(p)
    and (p.author_id = me() or synced(me(), p.author_id)
         or (p.listing_id is not null and exists (select 1 from listing_syncs s where s.profile_id = me() and s.listing_id = p.listing_id)))
    and post_media_is(p.media, p_kind)
    and (o.rec or p.created_at < coalesce(before, now()))
    and (not o.rec or p.created_at > now() - make_interval(days => least(greatest(coalesce(p_days, 30), 1), 365)))
  order by case when o.rec then search_trust(p.up, p.down) end desc nulls last,
           case when o.rec then p.up - p.down end desc nulls last,
           p.created_at desc, p.id
  offset case when upper(coalesce(p_sort, 'NEWEST')) = 'RECOMMENDED' then least(greatest(coalesce(p_offset, 0), 0), 1000) else 0 end
  limit greatest(1, least(coalesce(lim, 30), 100))
$$;

-- hardening_platform.sql's feed, plus the switch: with feed_legacy_public = 0 older builds get the synced-only Feed too.
create or replace function public.feed(lat double precision, lng double precision, radius_m int default 5000, before timestamptz default now(), lim int default 30)
returns table (id uuid, author_id uuid, author_name text, author_code text, listing_id uuid, listing_title text, body text, media jsonb, visibility text, area text,
               up int, down int, comments int, my_vote smallint, created_at timestamptz, synced boolean)
language sql stable security definer set search_path = public, extensions as $$
  select p.id, p.author_id, a.name, a.short_code, p.listing_id, l.title, p.body, p.media, p.visibility, p.area, p.up, p.down, p.comments,
         (select v.vote from post_votes v where v.post_id = p.id and v.profile_id = me()), p.created_at, synced(me(), p.author_id)
  from posts p join profiles a on a.id = p.author_id left join listings l on l.id = p.listing_id
  where p.created_at < before and can_see_post(p)
    and (p.author_id = me() or synced(me(), p.author_id)
         or (p.listing_id is not null and exists (select 1 from listing_syncs s where s.profile_id = me() and s.listing_id = p.listing_id))
         or (coalesce(setting('feed_legacy_public'), 1) >= 1
             and (p.visibility = 'PUBLIC'
                  or (p.visibility = 'LOCAL' and p.location is not null and st_dwithin(p.location, geo(lat, lng), least(greatest(coalesce(radius_m, 5000), 0), 50000))))))
  order by p.created_at desc
  limit greatest(1, least(coalesce(lim, 30), 100))
$$;

-- ---------- 7. Explore (B3) ----------
-- p_scope RECOMMENDED (default): today's Explore: posts my synced people voted up, public posts, and posts from people and pages I sync with.
--         NEARBY: Public and Local posts within radius_m (default 10 km, at most 50 km) of lat/lng from people and pages I don't sync with.
--         POPULAR: the NEARBY pool with at least one ↑, best first ("Popular near you", never labelled as from syncs).
-- p_kind  ALL, VIDEO, IMAGE or FILE.   q: words in the post, its author's name or its page's title.
-- p_sort  RECOMMENDED (default): for adults with personalised order on, RECOMMENDED scope orders as before (synced ↑ count, then newest);
--         otherwise, and in the other scopes, by the Wilson lower bound of ↑/↓ with a one-week half-life. NEWEST: newest first.
-- reason  SYNCED_RECOMMENDED, SYNCED (person or page I sync with), PUBLIC, NEARBY or POPULAR.
-- recommenders / recommender_name: how many adults I sync with voted it up, and one of their names.
-- A minor's posts never reach someone who doesn't sync with them (or their page) here. Page through with p_offset.
create or replace function public.explore_v2(p_scope text default 'RECOMMENDED', p_kind text default 'ALL', q text default null,
                                             lat double precision default null, lng double precision default null, radius_m int default 10000,
                                             p_sort text default 'RECOMMENDED', p_offset int default 0, lim int default 60)
returns table (id uuid, author_id uuid, author_name text, author_code text, listing_id uuid, listing_title text, body text, media jsonb, visibility text, area text,
               up int, down int, comments int, my_vote smallint, created_at timestamptz, synced boolean, recommenders int, recommender_name text,
               reason text, distance_m double precision)
language sql stable security definer set search_path = public, extensions as $$
  with opt as (
    select case when upper(coalesce(p_scope, '')) in ('NEARBY', 'POPULAR') then upper(p_scope) else 'RECOMMENDED' end s,
           upper(coalesce(p_sort, 'RECOMMENDED')) = 'NEWEST' newest,
           personalised_for(me()) pers,
           case when lat is not null and lng is not null then geo(lat, lng) end g,
           least(greatest(coalesce(radius_m, 10000), 500), 50000) r),
  mine as (
    select x.pid from (select case when s.requester_id = me() then s.addressee_id else s.requester_id end pid
                       from syncs s where s.status = 'ACCEPTED' and me() in (s.requester_id, s.addressee_id)) x
    where not is_minor(x.pid)
  ),
  term as (select nullif(replace(replace(btrim(coalesce(q, '')), '%', ''), '_', ''), '') t),   -- LIKE wildcards are dropped, not escaped
  base as (
    select p.id, p.author_id, a.name author_name, a.short_code author_code, p.listing_id, l.title listing_title, p.body, p.media, p.visibility, p.area,
           p.up, p.down, p.comments, p.created_at,
           synced(me(), p.author_id) is_synced,
           (p.listing_id is not null and exists (select 1 from listing_syncs s where s.profile_id = me() and s.listing_id = p.listing_id)) page_synced,
           (select count(*)::int from post_votes v join mine on mine.pid = v.profile_id where v.post_id = p.id and v.vote = 1) recs,
           case when opt.g is not null and p.location is not null then st_distance(p.location, opt.g) end dist
    from posts p join profiles a on a.id = p.author_id left join listings l on l.id = p.listing_id cross join opt
    where me() is not null and p.author_id <> me() and can_see_post(p)
      and p.created_at > now() - case when opt.s = 'RECOMMENDED' then interval '180 days' else interval '30 days' end
      and post_media_is(p.media, p_kind)
      and ((select t from term) is null or p.body ilike '%' || (select t from term) || '%'
           or a.name ilike '%' || (select t from term) || '%' or l.title ilike '%' || (select t from term) || '%')
  ),
  picked as (
    select b.*,
           case when b.recs > 0 then 'SYNCED_RECOMMENDED' when b.is_synced or b.page_synced then 'SYNCED'
                when opt.s = 'RECOMMENDED' then 'PUBLIC' else opt.s end reason
    from base b cross join opt
    where (b.is_synced or b.page_synced or not is_minor(b.author_id))
      and case opt.s
            when 'RECOMMENDED' then b.recs > 0 or b.visibility = 'PUBLIC' or b.is_synced or b.page_synced
            else not b.is_synced and not b.page_synced and b.visibility in ('PUBLIC', 'LOCAL') and b.dist is not null and b.dist <= opt.r
                 and (opt.s = 'NEARBY' or b.up > 0)
          end
  )
  select k.id, k.author_id, k.author_name, k.author_code, k.listing_id, k.listing_title, k.body, k.media, k.visibility, k.area, k.up, k.down, k.comments,
         (select v.vote from post_votes v where v.post_id = k.id and v.profile_id = me()), k.created_at, k.is_synced, k.recs,
         case when k.recs > 0 then (select pr.name from post_votes v join mine on mine.pid = v.profile_id join profiles pr on pr.id = v.profile_id
                                    where v.post_id = k.id and v.vote = 1 and pr.name <> '' order by pr.name limit 1) end,
         k.reason, k.dist
  from picked k cross join opt
  order by case when not opt.newest and opt.s = 'RECOMMENDED' and opt.pers then (k.recs > 0)::int end desc nulls last,
           case when not opt.newest and opt.s = 'RECOMMENDED' and opt.pers then k.recs end desc nulls last,
           case when not opt.newest and not (opt.s = 'RECOMMENDED' and opt.pers)
                then search_trust(k.up, k.down) * power(0.5, extract(epoch from now() - k.created_at) / 604800.0) end desc nulls last,
           k.created_at desc, k.id
  offset least(greatest(coalesce(p_offset, 0), 0), 1000)
  limit greatest(1, least(coalesce(lim, 60), 100))
$$;

-- explore.sql's explore, now answered by explore_v2 (RECOMMENDED scope), so older builds get the under-18 rules too.
create or replace function public.explore(p_kind text default 'ALL', q text default null, lim int default 60)
returns table (id uuid, author_id uuid, author_name text, author_code text, listing_id uuid, listing_title text, body text, media jsonb, visibility text, area text,
               up int, down int, comments int, my_vote smallint, created_at timestamptz, synced boolean, recommenders int, recommender_name text)
language sql stable security definer set search_path = public, extensions as $$
  select e.id, e.author_id, e.author_name, e.author_code, e.listing_id, e.listing_title, e.body, e.media, e.visibility, e.area, e.up, e.down, e.comments,
         e.my_vote, e.created_at, e.synced, e.recommenders, e.recommender_name
  from explore_v2('RECOMMENDED', p_kind, q, null, null, null, 'RECOMMENDED', 0, lim) e
$$;

-- Pages near me for the "Popular near you" fallback: live pages within radius_m, best trust first (the Wilson lower bound of ↑/↓; minors'
-- votes are not in the counts), then nearest. Never my own, a blocked owner's, a screened one, or one I already sync with.
create or replace function public.popular_pages_near(lat double precision, lng double precision, radius_m int default 15000, kinds text[] default null, lim int default 20)
returns table (id uuid, kind text, title text, category text, area text, photo_url text, trust_up int, trust_down int, distance_m double precision)
language sql stable security definer set search_path = public, extensions as $$
  select l.id, l.kind, l.title, l.category, l.area, l.photo_url, l.trust_up, l.trust_down, st_distance(l.location, geo(lat, lng))
  from listings l
  where me() is not null and l.status = 'LIVE' and l.location is not null and l.owner_id <> me()
    and st_dwithin(l.location, geo(lat, lng), least(greatest(coalesce(radius_m, 15000), 500), 50000))
    and (kinds is null or l.kind = any(kinds))
    and not blocked_between(me(), l.owner_id)
    and not exists (select 1 from content_screened s where s.kind = 'LISTING' and s.ref = l.id)
    and not exists (select 1 from listing_syncs s where s.profile_id = me() and s.listing_id = l.id)
  order by search_trust(l.trust_up, l.trust_down) desc, st_distance(l.location, geo(lat, lng)), l.id
  limit greatest(1, least(coalesce(lim, 20), 60))
$$;

-- content_screen.sql's suggest_listings, plus: minors' recommendations are not counted, and the synced count orders the list only for
-- people with personalised order on (a minor gets trust, then distance).
create or replace function public.suggest_listings(lat double precision, lng double precision, lim integer default 20)
returns table (id uuid, kind text, title text, category text, area text, synced_recommenders integer, distance_m double precision)
language sql stable security definer set search_path = public, extensions as $$
  with mine as (select x.f from (select case when requester_id = me() then addressee_id else requester_id end f
                                 from syncs where status = 'ACCEPTED' and me() in (requester_id, addressee_id)) x where not is_minor(x.f))
  select l.id, l.kind, l.title, l.category, l.area,
         ((select count(*) from recommendations r where r.listing_id = l.id and r.recommender_id in (select f from mine))
          + (select count(*) from reviews v where v.listing_id = l.id and v.vote = 1 and v.author_id in (select f from mine)))::int as n,
         st_distance(l.location, geo(lat, lng))
  from listings l
  where l.status = 'LIVE' and l.location is not null and st_dwithin(l.location, geo(lat, lng), 15000)
    and not exists (select 1 from content_screened s where s.kind = 'LISTING' and s.ref = l.id)
  order by case when personalised_for(me()) then
             ((select count(*) from recommendations r where r.listing_id = l.id and r.recommender_id in (select f from mine))
              + (select count(*) from reviews v where v.listing_id = l.id and v.vote = 1 and v.author_id in (select f from mine))) end desc nulls last,
           (l.trust_up - l.trust_down) desc, st_distance(l.location, geo(lat, lng))
  limit lim
$$;

-- content_screen.sql's for_you and for_you_named, plus: what a minor I sync with recommended is not counted or named.
create or replace function public.for_you(lim integer default 40)
returns table (kind text, id text, listing_id uuid, title text, subtitle text, photo_url text, recommenders integer, latest timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  with mine as (
    select x.pid from (select case when s.requester_id = me() then s.addressee_id else s.requester_id end pid
                       from syncs s where s.status = 'ACCEPTED' and me() in (s.requester_id, s.addressee_id)) x
    where not is_minor(x.pid)
  ),
  posts_up as (
    select 'POST'::text kind, p.id::text id, p.listing_id, coalesce(l.title, a.name) title, left(p.body, 140) subtitle,
           (select m->>'path' from jsonb_array_elements(p.media) m limit 1) photo_url, count(*)::int recommenders, max(p.created_at) latest
    from post_votes v join mine on mine.pid = v.profile_id join posts p on p.id = v.post_id
         join profiles a on a.id = p.author_id left join listings l on l.id = p.listing_id
    where v.vote = 1 and p.author_id <> me() and p.created_at > now() - interval '90 days' and can_see_post(p)
    group by p.id, l.title, a.name having count(*) >= 2),
  listings_up as (
    select 'LISTING'::text, l.id::text, l.id, l.title, concat_ws(' · ', nullif(l.category, ''), nullif(l.area, '')), l.photo_url,
           count(distinct r.pid)::int, max(r.at)
    from (select x.listing_id, x.recommender_id pid, x.created_at at from recommendations x
          union all select v.listing_id, v.author_id, v.created_at from reviews v where v.vote = 1) r
         join mine on mine.pid = r.pid join listings l on l.id = r.listing_id
    where l.status = 'LIVE' and l.owner_id <> me() and not blocked_between(me(), l.owner_id)
      and not exists (select 1 from content_screened s where s.kind = 'LISTING' and s.ref = l.id)
    group by l.id),
  products_up as (
    select 'PRODUCT'::text, pr.product_key, l.id, coalesce((select coalesce(i.details->>'product', i.name) from items i
             where i.listing_id = l.id and item_product_key(i.details, i.id) = pr.product_key limit 1), 'A product'),
           l.title, (select i.photo_url from items i where i.listing_id = l.id and item_product_key(i.details, i.id) = pr.product_key and i.photo_url is not null limit 1),
           count(*)::int, max(pr.updated_at)
    from product_ratings pr join mine on mine.pid = pr.profile_id join listings l on l.id = pr.listing_id
    where pr.vote = 1 and l.status = 'LIVE' and l.owner_id <> me() and not blocked_between(me(), l.owner_id)
      and not exists (select 1 from content_screened s where s.kind = 'LISTING' and s.ref = l.id)
      and not exists (select 1 from items i join content_screened s on s.kind = 'ITEM' and s.ref = i.id
                      where i.listing_id = l.id and item_product_key(i.details, i.id) = pr.product_key)
    group by l.id, pr.product_key)
  select * from (select * from posts_up union all select * from listings_up union all select * from products_up) x
  where me() is not null
  order by x.recommenders desc, x.latest desc
  limit greatest(1, least(coalesce(lim, 40), 60))
$$;

create or replace function public.for_you_named(lim integer default 40)
returns table (kind text, id text, listing_id uuid, title text, subtitle text, photo_url text, recommenders integer, latest timestamptz, recommender_name text)
language sql stable security definer set search_path = public, extensions as $$
  with mine as (
    select x.pid from (select case when s.requester_id = me() then s.addressee_id else s.requester_id end pid
                       from syncs s where s.status = 'ACCEPTED' and me() in (s.requester_id, s.addressee_id)) x
    where not is_minor(x.pid)
  ),
  listings_up as (
    select 'LISTING'::text kind, l.id::text id, l.id listing_id, l.title, concat_ws(' · ', nullif(l.category, ''), nullif(l.area, '')) subtitle, l.photo_url,
           count(distinct r.pid)::int recommenders, max(r.at) latest, min(nullif(pr.name, '')) recommender_name
    from (select x.listing_id, x.recommender_id pid, x.created_at at from recommendations x
          union all select v.listing_id, v.author_id, v.created_at from reviews v where v.vote = 1) r
         join mine on mine.pid = r.pid join profiles pr on pr.id = r.pid join listings l on l.id = r.listing_id
    where l.status = 'LIVE' and l.owner_id <> me() and not blocked_between(me(), l.owner_id)
      and not exists (select 1 from content_screened s where s.kind = 'LISTING' and s.ref = l.id)
    group by l.id),
  products_up as (
    select 'PRODUCT'::text, pr.product_key, l.id, coalesce((select coalesce(i.details->>'product', i.name) from items i
             where i.listing_id = l.id and item_product_key(i.details, i.id) = pr.product_key limit 1), 'A product'),
           l.title, (select i.photo_url from items i where i.listing_id = l.id and item_product_key(i.details, i.id) = pr.product_key and i.photo_url is not null limit 1),
           count(*)::int, max(pr.updated_at), min(nullif(who.name, ''))
    from product_ratings pr join mine on mine.pid = pr.profile_id join profiles who on who.id = pr.profile_id join listings l on l.id = pr.listing_id
    where pr.vote = 1 and l.status = 'LIVE' and l.owner_id <> me() and not blocked_between(me(), l.owner_id)
      and not exists (select 1 from content_screened s where s.kind = 'LISTING' and s.ref = l.id)
      and not exists (select 1 from items i join content_screened s on s.kind = 'ITEM' and s.ref = i.id
                      where i.listing_id = l.id and item_product_key(i.details, i.id) = pr.product_key)
    group by l.id, pr.product_key)
  select * from (select * from listings_up union all select * from products_up) x
  where me() is not null
  order by x.recommenders desc, x.latest desc
  limit greatest(1, least(coalesce(lim, 40), 60))
$$;

-- ---------- 8. one-time: counters without minors' votes ----------
update public.posts x set up = (select count(*) from public.post_votes v where v.post_id = x.id and v.vote = 1 and not public.is_minor(v.profile_id)),
                          down = (select count(*) from public.post_votes v where v.post_id = x.id and v.vote = -1 and not public.is_minor(v.profile_id))
 where exists (select 1 from public.post_votes v join public.profile_safety s on s.profile_id = v.profile_id where v.post_id = x.id and s.age_band <> 'ADULT');
update public.listings x set trust_up = (select count(*) from public.reviews r where r.listing_id = x.id and r.vote > 0 and not public.is_minor(r.author_id)),
                             trust_down = (select count(*) from public.reviews r where r.listing_id = x.id and r.vote < 0 and not public.is_minor(r.author_id))
 where exists (select 1 from public.reviews r join public.profile_safety s on s.profile_id = r.author_id where r.listing_id = x.id and s.age_band <> 'ADULT');
update public.profiles x set trust_up = (select count(*) from public.profile_votes v where v.subject_id = x.id and v.vote > 0 and not public.is_minor(v.voter_id)),
                             trust_down = (select count(*) from public.profile_votes v where v.subject_id = x.id and v.vote < 0 and not public.is_minor(v.voter_id))
 where exists (select 1 from public.profile_votes v join public.profile_safety s on s.profile_id = v.voter_id where v.subject_id = x.id and s.age_band <> 'ADULT');
-- Settings already stored for minors: switch both off (the guard does it for every later write).
update public.user_settings u set sync_auto_accept = false, personalise = false
 where (u.sync_auto_accept or u.personalise) and public.is_minor(u.profile_id);

-- ---------- 9. grants ----------
revoke all on function public.settings_of(uuid), public.personalised_for(uuid), public.listing_sync_gate(), public.post_counts(),
  public.recount_listing_trust(), public.recount_profile_trust(), public.recount_votes_of(uuid), public.recount_on_band(),
  public.guard_minor_settings() from public, anon, authenticated;
revoke all on function public.my_social_prefs(), public.set_social_prefs(boolean, boolean), public.request_sync(uuid),
  public.page_sync_state(uuid), public.sync_page(uuid), public.unsync_page(uuid), public.page_sync_requests(uuid, int),
  public.respond_page_sync(uuid, uuid, boolean), public.set_page_sync_approval(uuid, text), public.my_page_sync_requests(),
  public.rate_buyer(uuid, int, text, text), public.person_trust(uuid), public.post_media_is(jsonb, text),
  public.feed_v2(text, text, timestamptz, int, int, int), public.feed(double precision, double precision, int, timestamptz, int),
  public.explore_v2(text, text, text, double precision, double precision, int, text, int, int), public.explore(text, text, int),
  public.popular_pages_near(double precision, double precision, int, text[], int), public.suggest_listings(double precision, double precision, integer),
  public.for_you(integer), public.for_you_named(integer), public.product_ratings_summary(uuid) from public, anon;
grant execute on function public.my_social_prefs(), public.set_social_prefs(boolean, boolean), public.request_sync(uuid),
  public.page_sync_state(uuid), public.sync_page(uuid), public.unsync_page(uuid), public.page_sync_requests(uuid, int),
  public.respond_page_sync(uuid, uuid, boolean), public.set_page_sync_approval(uuid, text), public.my_page_sync_requests(),
  public.rate_buyer(uuid, int, text, text), public.person_trust(uuid), public.post_media_is(jsonb, text),
  public.feed_v2(text, text, timestamptz, int, int, int), public.feed(double precision, double precision, int, timestamptz, int),
  public.explore_v2(text, text, text, double precision, double precision, int, text, int, int), public.explore(text, text, int),
  public.popular_pages_near(double precision, double precision, int, text[], int), public.suggest_listings(double precision, double precision, integer),
  public.for_you(integer), public.for_you_named(integer), public.product_ratings_summary(uuid) to authenticated;
