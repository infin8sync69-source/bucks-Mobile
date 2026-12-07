-- Bucks hardening: platform, privacy, storage and data hygiene (audit items P1-P11 and P14).
-- Apply LAST, after schema.sql and every other migration (supabase/apply_all.sh does). Idempotent: functions are "or replace", triggers
-- and policies are dropped and re-created, constraints are dropped and re-added NOT VALID (new and edited rows are checked at once, old
-- rows are only reported: the WARNING lines this file prints are the clean-up list), and one-time clean-ups only touch rows that still need them.
-- Tests: supabase/tests/hardening_platform_scenarios.sql (each item starts as an exploit) and supabase/tests/catalog_assertions.sql.
-- Every function is defined in exactly one file (supabase/README.md). The functions these items changed carry the fixes where they are
-- defined: blocked_between and can_see_post in schema.sql; delete_my_account in dispatch.sql; jobs_near, job_page, check_application and
-- start_applicant_chat in jobs.sql; note_comment, note_vote and note_reaction in interactions.sql; search_listings in services.sql.
--
--   P1   suggest_people is no longer a location oracle (both homes are snapped to a ~2 km grid before measuring)
--   P2   server-managed fields on insert (profiles, messages, posts, moments), verified phone, UPI link shape
--   P3   posts and moments keep a ~500 m grid position, never the exact GPS fix
--   P4   view_moment precedence bug, reaction size, blocks in interaction notifications, one pending invite per person
--   P5   blocked_between only answers for the caller
--   P6   storage: chat type allow-list and per-uploader change/delete, evidence documents are immutable, path-stealing closed
--   P7   JSON shape checks so one hostile row cannot crash every viewer
--   P8   hidden (not LIVE) listings publish, take applications and post nothing
--   P9   re-review when a LIVE listing moves or changes category; plates normalised and unique
--   P10  device token cap and text length limits
--   P11  delete_my_account removes what it should and queues storage files for removal
--   P14  search radius and limit caps
--
-- Behaviour the current app survives but a newer app should reflect (see the deploy notes in the hand-off):
--   * editing the category or location of a LIVE listing puts it back in review (it disappears from search until re-approved);
--   * a PENDING listing can no longer post as itself; a not-LIVE listing's job cannot take applications;
--   * suggest_people distances come in 2 km steps between the ~2 km grid cells of the caller's stored home and the other person's;
--   * a reaction to a moment is at most 16 characters.
set search_path = public, extensions;
set client_min_messages = warning;   -- hide the "does not exist, skipping" noise of the drop-if-exists lines; the clean-up warnings below still show

-- ---------- helpers ----------

-- The ~500 m grid used for every position that other people can read (0.005 degrees is 555 m north-south, less east-west).
-- Snapping keeps a valid geography point, so every radius filter keeps working; it only makes the stored point coarse.
create or replace function public.snap_grid(g geography) returns geography language sql immutable set search_path = public, extensions as $$
  select case when g is null then null else st_snaptogrid(g::geometry, 0.005)::geography end
$$;

-- A uuid from text, or null when the text is not one (a policy must not fail on a stray folder name).
create or replace function public.try_uuid(t text) returns uuid language sql immutable set search_path = public, extensions as $$
  select case when t ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then t::uuid end
$$;

-- ---------- P1: suggest_people ----------
-- Before: st_distance(p.home, geo(lat, lng)) for a point the caller chose, no cap on lim. Three calls from three known points with a large
-- lim gave every discoverable person's hidden home to a few metres. Then the reference became the caller's own stored home, rounded to 2 km
-- steps, but the caller owns that home (profiles_update lets anyone set it, and there is no rate limit): moving it along a line and watching
-- where the step flips finds the points exactly 3, 5, 7 ... km from the victim, and three such flips trilaterate the victim to about 13 m.
-- Now both homes are snapped to a 0.02 degree grid (about 2.2 km) before anything is measured, so the answer depends only on which grid
-- cell the other person's home is in, however the caller moves theirs: it shows which ~2 km cell someone lives in and nothing finer.
-- lat and lng stay in the signature so the app keeps working, and are ignored; distance_m is null when either side has no home; lim is
-- 1..50; equal candidates are ordered by mutual count, then distance step, then a hash of (me, candidate), never by exact distance.
create or replace function public.suggest_people(lat double precision, lng double precision, lim int default 20)
returns table (id uuid, name text, short_code text, area text, mutual int, distance_m double precision)
language sql stable security definer set search_path = public, extensions as $$
  with mine as (select case when requester_id = me() then addressee_id else requester_id end f from syncs where status = 'ACCEPTED' and me() in (requester_id, addressee_id)),
       here as (select st_snaptogrid(home::geometry, 0.02)::geography as g from profiles where id = me()),
       cand as (
         select p.id, p.name, p.short_code, p.area,
                (select count(*)::int from syncs s where s.status = 'ACCEPTED' and ((s.requester_id = p.id and s.addressee_id in (select f from mine)) or (s.addressee_id = p.id and s.requester_id in (select f from mine)))) as mutual,
                case when (select g from here) is null or p.home is null then null
                     else round(st_distance(st_snaptogrid(p.home::geometry, 0.02)::geography, (select g from here)) / 2000.0::double precision) * 2000.0::double precision end as step
         from profiles p
         where p.id <> me() and p.status = 'ACTIVE' and (select discoverable from settings_of(p.id))
           and p.id not in (select f from mine) and not blocked_between(me(), p.id)
           and not exists (select 1 from syncs s where s.requester_id = me() and s.addressee_id = p.id))
  select c.id, c.name, c.short_code, c.area, c.mutual, c.step
  from cand c
  order by c.mutual desc, c.step nulls last, md5(me()::text || c.id::text)
  limit greatest(1, least(coalesce(lim, 20), 50))
$$;

-- ---------- P2: server-managed fields on insert ----------
-- profiles: profile_guard only covers UPDATE, so a self-inserted row could carry a backdated created_at (defeating the 14-day rule for
-- recommenders), forged trust, a chosen Bucks ID or an old ID-card date. ensure_profile (security definer, not "authenticated") is unaffected.
create or replace function public.guard_profile_insert() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user = 'authenticated' then
    new.created_at := now(); new.trust_up := 0; new.trust_down := 0; new.status := 'ACTIVE';
    new.short_code := public.new_short_code(); new.id_issued_at := now();
  end if;
  return new;
end $$;
drop trigger if exists profile_insert_guard on public.profiles;
create trigger profile_insert_guard before insert on public.profiles for each row execute function public.guard_profile_insert();

-- messages, posts, moments: the clock and the edited/deleted markers belong to the server on insert (a future created_at pinned a post to the
-- top of the feed and a chat to the top of the inbox). Edits and deletes still go through the update guards.
create or replace function public.guard_insert_stamps() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user = 'authenticated' then
    new.created_at := now();
    if tg_table_name = 'messages' then new.edited_at := null; new.deleted_at := null;
    elsif tg_table_name = 'posts' then new.deleted_at := null; end if;
  end if;
  return new;
end $$;
drop trigger if exists message_stamp on public.messages;
create trigger message_stamp before insert on public.messages for each row execute function public.guard_insert_stamps();
drop trigger if exists post_stamp on public.posts;
create trigger post_stamp before insert on public.posts for each row execute function public.guard_insert_stamps();
drop trigger if exists moment_stamp on public.moments;
create trigger moment_stamp before insert on public.moments for each row execute function public.guard_insert_stamps();

-- ensure_profile from schema.sql: the phone comes from the verified sign-in token (Firebase puts phone_number in it) and the typed one is ignored
-- then; only when the token has no phone claim does the app's value stand. Name and phone are bounded.
create or replace function public.ensure_profile(p_name text, p_phone text default null) returns public.profiles
language plpgsql security definer set search_path = public, extensions as $$
declare p public.profiles; uid text := auth.jwt()->>'sub';
        ph text := coalesce(nullif(auth.jwt()->>'phone_number', ''), nullif(left(btrim(p_phone), 20), ''));
begin
  if uid is null then raise exception 'not signed in'; end if;
  select * into p from profiles where auth_uid = uid;
  if not found then
    loop
      begin insert into profiles (auth_uid, name) values (uid, left(coalesce(p_name, ''), 80)) returning * into p; exit;
      exception when unique_violation then if exists (select 1 from profiles where auth_uid = uid) then select * into p from profiles where auth_uid = uid; exit; end if; end;  -- short_code clash: retry
    end loop;
  end if;
  insert into profile_private (profile_id, phone) values (p.id, ph) on conflict (profile_id) do update set phone = coalesce(excluded.phone, profile_private.phone);
  return p;
end $$;

-- profile_private: the owner may not rewrite the verified phone, and the payment link has to look like a UPI payment link. Legacy junk in
-- upi_uri that the owner did not touch is cleared the next time the row is written (so the check below can never block a sign-in).
create or replace function public.guard_profile_private() returns trigger language plpgsql set search_path = public, extensions as $$
declare v text := nullif(auth.jwt()->>'phone_number', '');
begin
  if current_user = 'authenticated' then
    if v is not null then new.phone := v;
    elsif tg_op = 'UPDATE' then new.phone := old.phone;
    else new.phone := null; end if;
  end if;
  new.upi_uri := nullif(btrim(new.upi_uri), '');
  if new.upi_uri ~* '^upi://pay\?' then new.upi_uri := 'upi://pay?' || substr(new.upi_uri, 11); end if;
  if tg_op = 'UPDATE' and new.upi_uri is not null and new.upi_uri is not distinct from old.upi_uri and (new.upi_uri !~ '^upi://pay\?' or length(new.upi_uri) > 500) then new.upi_uri := null; end if;
  return new;
end $$;
drop trigger if exists profile_private_guard on public.profile_private;
create trigger profile_private_guard before insert or update on public.profile_private for each row execute function public.guard_profile_private();

-- ---------- P3: posts and moments never keep the exact GPS fix ----------
-- LOCAL posts and moments are readable by every signed-in person (only feed() applies the radius), so the stored point is the ~500 m grid
-- point, whatever the app sends. Existing rows are snapped once here (a moment lives 24 hours, posts are the ones that matter).
create or replace function public.snap_location() returns trigger language plpgsql set search_path = public, extensions as $$
begin new.location := public.snap_grid(new.location); return new; end $$;
drop trigger if exists snap_location on public.posts;
create trigger snap_location before insert or update of location on public.posts for each row execute function public.snap_location();
drop trigger if exists snap_location on public.moments;
create trigger snap_location before insert or update of location on public.moments for each row execute function public.snap_location();
update public.posts set location = public.snap_grid(location) where location is not null and not st_equals(location::geometry, public.snap_grid(location)::geometry);
update public.moments set location = public.snap_grid(location) where location is not null and not st_equals(location::geometry, public.snap_grid(location)::geometry);

-- ---------- P4: moments, interaction notifications, invites ----------
-- The notification triggers (note_comment, note_vote, note_reaction) carry their fix in interactions.sql.
-- view_moment: "not found or not can_see_moment(..) and audience <> 'LOCAL'" let every LOCAL moment through (expired, blocked, never shown).
-- A viewer now always has to be able to see the moment (open_moments records nearby LOCAL moments, so the normal flow is unchanged).
create or replace function public.view_moment(p_moment uuid, p_reaction text default null) returns void language plpgsql security definer set search_path = public, extensions as $$
declare m moments; r text := nullif(btrim(p_reaction), '');
begin
  if length(r) > 16 then raise exception 'a reaction is one emoji, at most 16 characters'; end if;
  select * into m from moments where id = p_moment;
  if not found or not can_see_moment(m, null, null) then raise exception 'not available'; end if;
  if m.author_id = me() then return; end if;
  insert into moment_views (moment_id, viewer_id, reaction) values (p_moment, me(), r)
    on conflict (moment_id, viewer_id) do update set reaction = coalesce(excluded.reaction, moment_views.reaction);
end $$;

-- invite: the owner or an admin invites someone to a listing or vehicle; not across a block, and one pending invite per person per listing or vehicle (each one is a notification).
-- Pending duplicates that exist today keep the newest and revoke the rest, so the unique index can be built.
update public.invites i set status = 'REVOKED'
  from (select id, row_number() over (partition by coalesce(listing_id, vehicle_id), invitee_id order by created_at desc, id desc) as n
        from public.invites where status = 'PENDING') d
  where i.id = d.id and d.n > 1;
create unique index if not exists invites_one_pending on public.invites (coalesce(listing_id, vehicle_id), invitee_id) where status = 'PENDING';

create or replace function public.invite(p_listing uuid, p_vehicle uuid, p_short_code text, p_role text) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare invitee uuid; inv uuid;
begin
  if p_listing is not null and coalesce(listing_role(p_listing), '') <> 'OWNER' then raise exception 'only the owner can invite'; end if;
  if p_vehicle is not null and coalesce(vehicle_role(p_vehicle), '') <> 'OWNER' then raise exception 'only the owner can invite'; end if;
  if p_vehicle is not null and p_role <> 'ADMIN' then raise exception 'vehicles only have admins'; end if;
  select id into invitee from profiles where short_code = upper(trim(p_short_code)) and status = 'ACTIVE';
  if invitee is null then raise exception 'no one has that Bucks ID'; end if;
  if invitee = me() then raise exception 'you already own this'; end if;
  if blocked_between(me(), invitee) then raise exception 'you cannot invite this person'; end if;
  if exists (select 1 from invites where invitee_id = invitee and status = 'PENDING' and listing_id is not distinct from p_listing and vehicle_id is not distinct from p_vehicle) then
    raise exception 'this person already has a pending invite';
  end if;
  begin
    insert into invites (listing_id, vehicle_id, inviter_id, invitee_id, role) values (p_listing, p_vehicle, me(), invitee, p_role) returning id into inv;
  exception when unique_violation then raise exception 'this person already has a pending invite';
  end;
  return inv;
end $$;

-- ---------- P6: storage ----------
do $$ begin
  if to_regclass('storage.objects') is not null and to_regclass('storage.buckets') is not null then
    -- (a) chat: the bucket insert in schema.sql uses "on conflict do nothing", so an existing bucket never got a type list. Set it now.
    -- Allowed: photos, mp4 video, pdf, plain text, docx/xlsx/pptx. Not allowed: apk, html, js, svg, zip, unknown binaries.
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
      ('chat', 'chat', false, 26214400, array['image/jpeg', 'image/png', 'image/webp', 'image/gif', 'video/mp4', 'application/pdf', 'text/plain',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation'])
    on conflict (id) do update set allowed_mime_types = excluded.allowed_mime_types, file_size_limit = excluded.file_size_limit, public = false;
  end if;
end $$;

-- True while a file is approved evidence: a VERIFIED listing document, or a document of a vehicle Bucks has approved (ACTIVE). The vehicle
-- side reads the paths the way guard_vehicle does (docs is a list of {kind, path} objects, or of bare path strings). Replacing a vehicle
-- document sends the vehicle back to PENDING first (guard_vehicle), so the app's replace flow (new file, update docs, delete the old file)
-- still works: by the time the old file goes, the vehicle is no longer ACTIVE and no longer lists it.
create or replace function public.doc_path_locked(p text) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select exists (select 1 from public.listing_documents d where d.path = p and d.status = 'VERIFIED')
      or exists (select 1 from public.vehicles v, jsonb_array_elements(case when jsonb_typeof(v.docs) = 'array' then v.docs else '[]'::jsonb end) e
                 where v.status = 'ACTIVE' and coalesce(e ->> 'path', e #>> '{}') = p)
$$;

do $$ begin
  if to_regclass('storage.objects') is not null then
    drop policy if exists bucks_own_folder on storage.objects;
    drop policy if exists bucks_own_read on storage.objects;
    drop policy if exists bucks_own_insert on storage.objects;
    drop policy if exists bucks_own_update on storage.objects;
    drop policy if exists bucks_own_delete on storage.objects;
    drop policy if exists bucks_chat on storage.objects;
    drop policy if exists bucks_chat_read on storage.objects;
    drop policy if exists bucks_chat_insert on storage.objects;
    drop policy if exists bucks_chat_update on storage.objects;
    drop policy if exists bucks_chat_delete on storage.objects;
    drop policy if exists bucks_moments_read on storage.objects;
    drop policy if exists bucks_posts_read on storage.objects;

    -- Your own folder in avatars, posts, moments and docs. (b) docs: once a listing document is VERIFIED, or a vehicle is ACTIVE, its file cannot
    -- be overwritten or removed (the row would stay approved while the paper changed); replacing the document sends the row back to PENDING and
    -- frees the old file.
    create policy bucks_own_read on storage.objects for select to authenticated
      using (bucket_id in ('avatars', 'posts', 'moments', 'docs') and (storage.foldername(name))[1] = public.me()::text);
    create policy bucks_own_insert on storage.objects for insert to authenticated
      with check (bucket_id in ('avatars', 'posts', 'moments', 'docs') and (storage.foldername(name))[1] = public.me()::text);
    create policy bucks_own_update on storage.objects for update to authenticated
      using (bucket_id in ('avatars', 'posts', 'moments', 'docs') and (storage.foldername(name))[1] = public.me()::text and (bucket_id <> 'docs' or not public.doc_path_locked(name)))
      with check (bucket_id in ('avatars', 'posts', 'moments', 'docs') and (storage.foldername(name))[1] = public.me()::text and (bucket_id <> 'docs' or not public.doc_path_locked(name)));
    create policy bucks_own_delete on storage.objects for delete to authenticated
      using (bucket_id in ('avatars', 'posts', 'moments', 'docs') and (storage.foldername(name))[1] = public.me()::text and (bucket_id <> 'docs' or not public.doc_path_locked(name)));

    -- (a) chat files: members upload and read; only the uploader changes or removes a file. Storage stamps the uploader's token subject on the
    -- object (owner_id, or owner where the subject is a uuid); to_jsonb keeps this working whichever of the two columns exists.
    create policy bucks_chat_read on storage.objects for select to authenticated
      using (bucket_id = 'chat' and public.is_member(public.try_uuid((storage.foldername(name))[1])));
    create policy bucks_chat_insert on storage.objects for insert to authenticated
      with check (bucket_id = 'chat' and public.is_member(public.try_uuid((storage.foldername(name))[1])));
    create policy bucks_chat_update on storage.objects for update to authenticated
      using (bucket_id = 'chat' and public.is_member(public.try_uuid((storage.foldername(name))[1]))
             and (select auth.jwt() ->> 'sub') in (to_jsonb(objects) ->> 'owner_id', to_jsonb(objects) ->> 'owner'))
      with check (bucket_id = 'chat' and public.is_member(public.try_uuid((storage.foldername(name))[1]))
             and (select auth.jwt() ->> 'sub') in (to_jsonb(objects) ->> 'owner_id', to_jsonb(objects) ->> 'owner'));
    create policy bucks_chat_delete on storage.objects for delete to authenticated
      using (bucket_id = 'chat' and public.is_member(public.try_uuid((storage.foldername(name))[1]))
             and (select auth.jwt() ->> 'sub') in (to_jsonb(objects) ->> 'owner_id', to_jsonb(objects) ->> 'owner'));

    -- (c) Moment and post media are readable by whoever can see a live moment / visible post that uses the file, and only if the row's author owns
    -- the folder the file is in. A row that merely names someone else's path (any signed-in user can write one) opens nothing.
    create policy bucks_moments_read on storage.objects for select to authenticated
      using (bucket_id = 'moments' and exists (select 1 from public.moments m
               where m.media_path = name and (storage.foldername(name))[1] = m.author_id::text and public.can_see_moment(m, null, null)));
    create policy bucks_posts_read on storage.objects for select to authenticated
      using (bucket_id = 'posts' and exists (select 1 from public.posts p
               where public.can_see_post(p) and (storage.foldername(name))[1] = p.author_id::text
                 and p.media @> jsonb_build_array(jsonb_build_object('path', name))));
  end if;
end $$;

-- ---------- P7: JSON that the app reads with jsonPrimitive must have the right shape ----------
-- A message attachment is an object with string path, name, mime and a numeric size (width and height numeric when present); post media is an
-- array of objects with a string path and mime. Anything else crashes the feed or chat of everyone who loads the row.
create or replace function public.attachment_ok(j jsonb) returns boolean language sql immutable set search_path = public, extensions as $$
  select j is null or coalesce(
    jsonb_typeof(j) = 'object'
    and jsonb_typeof(j -> 'path') = 'string' and length(j ->> 'path') between 1 and 300
    and jsonb_typeof(j -> 'name') = 'string' and length(j ->> 'name') <= 300
    and jsonb_typeof(j -> 'mime') = 'string' and length(j ->> 'mime') <= 100
    and jsonb_typeof(j -> 'size') = 'number'
    and (jsonb_typeof(j -> 'width') is null or jsonb_typeof(j -> 'width') = 'number')
    and (jsonb_typeof(j -> 'height') is null or jsonb_typeof(j -> 'height') = 'number'), false)
$$;
create or replace function public.post_media_ok(j jsonb) returns boolean language sql immutable set search_path = public, extensions as $$
  select case when jsonb_typeof(j) <> 'array' then false
    else jsonb_array_length(j) <= 10 and not exists (
      select 1 from jsonb_array_elements(j) e
      where jsonb_typeof(e) <> 'object' or jsonb_typeof(e -> 'path') is distinct from 'string' or jsonb_typeof(e -> 'mime') is distinct from 'string'
         or length(e ->> 'path') not between 1 and 300 or length(e ->> 'mime') > 100) end
$$;

-- ---------- P8: a listing that is not LIVE publishes, hires and posts nothing ----------
-- jobs_read / apps_apply / job_page / start_applicant_chat / the feed all let a PENDING, SUSPENDED or deleted-owner listing act in public.
-- The policies are here; the functions carry the rule where they are defined (job_page, check_application and start_applicant_chat in
-- jobs.sql, can_see_post in schema.sql).
drop policy if exists jobs_read on public.jobs;
create policy jobs_read on public.jobs for select to authenticated
  using ((open and exists (select 1 from public.listings l where l.id = listing_id and l.status = 'LIVE')) or public.listing_role(listing_id) is not null);
drop policy if exists apps_apply on public.applications;
create policy apps_apply on public.applications for insert to authenticated
  with check (applicant_id = public.me() and status = 'APPLIED'
              and exists (select 1 from public.jobs j join public.listings l on l.id = j.listing_id where j.id = job_id and j.open and l.status = 'LIVE'));

-- A listing that is not LIVE cannot post as itself.
drop policy if exists posts_write on public.posts;
create policy posts_write on public.posts for insert to authenticated
  with check (author_id = public.me() and up = 0 and down = 0 and comments = 0
              and (listing_id is null or (public.can_manage_listing(listing_id) and exists (select 1 from public.listings l where l.id = listing_id and l.status = 'LIVE'))));

-- ---------- P9: a LIVE listing that moves or changes category is re-reviewed; plates are normalised ----------
-- guard_listing locks status, trust, owner and kind; location and category were free, which let a LIVE listing carry its local recommendations
-- to another place, or change what it sells, without anyone looking. From the app (role "authenticated") such an edit now sends it back to
-- PENDING and offline; a service change is still refused by listing_service_rules. Title and description stay free. Runs after listing_guard and
-- before listing_service (triggers fire by name).
create or replace function public.guard_listing_reverify() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user = 'authenticated' and old.status = 'LIVE'
     and (new.category is distinct from old.category or st_astext(new.location) is distinct from st_astext(old.location)) then
    new.status := 'PENDING'; new.online := false;
  end if;
  return new;
end $$;
drop trigger if exists listing_reverify on public.listings;
create trigger listing_reverify before update on public.listings for each row execute function public.guard_listing_reverify();

-- Recommendations only count where the listing is: when it moves, the ones whose recommender's home or standing point no longer lies within
-- the recommend radius of the new place are dropped (recommend() enforced both at the time). Otherwise the cap could be carried anywhere.
create or replace function public.prune_recommendations() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.location is null then
    delete from recommendations where listing_id = new.id;
  else
    delete from recommendations r using profiles p
     where r.listing_id = new.id and p.id = r.recommender_id
       and not (st_dwithin(new.location, r.at_location, setting('recommend_radius_m')) and p.home is not null and st_dwithin(new.location, p.home, setting('recommend_radius_m')));
  end if;
  return null;
end $$;
drop trigger if exists listing_prune_recs on public.listings;
create trigger listing_prune_recs after update of location on public.listings for each row
  when (st_astext(old.location) is distinct from st_astext(new.location)) execute function public.prune_recommendations();

-- Plates: upper case letters and digits only (spaces, dashes and dots dropped), so "ka 01-ab 1234" and "KA01AB1234" are one vehicle. guard_vehicle
-- (manage.sql) already sends a checked vehicle back to PENDING when its plate, type or documents change; this trigger is named to fire before it,
-- so retyping the same plate in another case is not a change. Existing plates are normalised and a unique index on the normalised value is built,
-- but only when no two existing vehicles collapse to the same plate (otherwise a warning says so and nothing is touched).
create or replace function public.norm_plate(p text) returns text language sql immutable set search_path = public, extensions as $$
  select regexp_replace(upper(coalesce(p, '')), '[^A-Z0-9]', '', 'g')
$$;
create or replace function public.vehicle_normalise() returns trigger language plpgsql set search_path = public, extensions as $$
begin new.plate := public.norm_plate(new.plate); return new; end $$;
drop trigger if exists vehicle_a_normalise on public.vehicles;
create trigger vehicle_a_normalise before insert or update on public.vehicles for each row execute function public.vehicle_normalise();
do $$ begin
  if exists (select 1 from public.vehicles group by public.norm_plate(plate) having count(*) > 1) then
    raise warning 'vehicles: plates that differ only in case, spaces or dashes exist; plates were not normalised and the unique index was not built. Merge or delete the duplicates, then re-run this file.';
  else
    update public.vehicles set plate = public.norm_plate(plate) where plate <> public.norm_plate(plate);
    create unique index if not exists vehicles_plate_norm_key on public.vehicles (public.norm_plate(plate));
  end if;
end $$;

-- ---------- P10: device tokens ----------
-- A profile keeps at most 10 phones (the newest); notify sends one FCM call per token per event. The trigger is security definer because the
-- token that pushes the count over may have just been taken over from another person by register_device_token.
create or replace function public.device_token_cap() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from device_tokens where profile_id = new.profile_id and token in (
    select t.token from device_tokens t where t.profile_id = new.profile_id order by (t.token = new.token) desc, t.updated_at desc, t.token offset 10);
  return null;
end $$;
drop trigger if exists device_token_cap on public.device_tokens;
create trigger device_token_cap after insert or update of profile_id on public.device_tokens for each row execute function public.device_token_cap();

-- ---------- P11: delete_my_account (defined in dispatch.sql) ----------
-- Files cannot be removed from SQL, so the names of everything a person owns in storage are queued here and something with the service role
-- (an Edge Function on a schedule, or the app before it calls delete_my_account) has to delete them and then the queue rows. See supabase/README.md.
create table if not exists public.storage_cleanup (
  bucket    text not null,
  name      text not null,
  queued_at timestamptz not null default now(),
  primary key (bucket, name)
);
alter table public.storage_cleanup enable row level security;
revoke all on public.storage_cleanup from public, anon, authenticated;

-- ---------- P14: search radius and limit ----------
-- feed() with the radius capped at 50 km and the limit at 100, since an unbounded radius returns every LOCAL post that exists.
-- search_listings (services.sql) and jobs_near (jobs.sql) carry the same caps.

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
         or p.visibility = 'PUBLIC'
         or (p.visibility = 'LOCAL' and p.location is not null and st_dwithin(p.location, geo(lat, lng), least(greatest(coalesce(radius_m, 5000), 0), 50000))))
  order by p.created_at desc
  limit greatest(1, least(coalesce(lim, 30), 100))
$$;

-- ---------- constraints (NOT VALID: every new and edited row is checked, existing rows are only reported) ----------
-- Dropped and re-added on each run, so this file is the single source of the limits. After cleaning any rows the warnings name, make one
-- permanent with:  alter table public.<table> validate constraint <name>;
do $$
declare c record; n bigint;
begin
  for c in select * from (values
    ('profiles',        'profiles_name_len',          'length(name) <= 80'),
    ('profiles',        'profiles_bio_len',           'length(bio) <= 300'),
    ('profiles',        'profiles_area_len',          'length(area) <= 80'),
    ('profile_private', 'profile_private_upi_ok',     $e$upi_uri is null or (upi_uri ~ '^upi://pay\?' and length(upi_uri) <= 500)$e$),
    ('listings',        'listings_title_len',         'length(title) <= 100'),
    ('listings',        'listings_description_len',   'length(description) <= 2000'),
    ('messages',        'messages_body_len',          'length(body) <= 4000'),
    ('messages',        'messages_attachment_ok',     'public.attachment_ok(attachment)'),
    ('posts',           'posts_body_len',             'length(body) <= 5000'),
    ('posts',           'posts_media_ok',             'public.post_media_ok(media)'),
    ('post_comments',   'post_comments_body_len',     'length(body) <= 1000'),
    ('reviews',         'reviews_comment_len',        'length(comment) <= 1000'),
    ('applications',    'applications_note_len',      'length(note) <= 1000'),
    ('jobs',            'jobs_title_len',             'length(title) <= 100'),
    ('jobs',            'jobs_description_len',       'length(description) <= 2000'),
    ('moments',         'moments_caption_len',        'length(caption) <= 200'),
    ('moments',         'moments_media_path_len',     'length(media_path) between 1 and 300'),
    ('moment_views',    'moment_views_reaction_len',  'reaction is null or length(reaction) <= 16'),
    ('conversations',   'conversations_title_len',    'title is null or length(title) <= 80'),
    ('device_tokens',   'device_tokens_token_len',    'length(token) between 16 and 4096'),
    ('device_tokens',   'device_tokens_platform_len', 'length(platform) <= 20')
  ) v(t, n, e) loop
    execute format('alter table public.%I drop constraint if exists %I', c.t, c.n);
    execute format('alter table public.%I add constraint %I check (%s) not valid', c.t, c.n, c.e);
    execute format('select count(*) from public.%I where not coalesce(%s, true)', c.t, c.e) into n;
    if n > 0 then raise warning '% existing row(s) of % break % (left as they are: fix them, then validate the constraint)', n, c.t, c.n; end if;
  end loop;
end $$;

-- ---------- grants ----------
-- Everything below that the app calls, or that a policy, constraint or trigger runs as the signed-in person, is executable by "authenticated"
-- only. Trigger bodies and internal helpers are executable by nobody through the API.
revoke execute on function public.snap_grid(geography), public.try_uuid(text), public.attachment_ok(jsonb), public.post_media_ok(jsonb), public.norm_plate(text),
  public.doc_path_locked(text), public.blocked_between(uuid, uuid), public.suggest_people(double precision, double precision, int), public.ensure_profile(text, text),
  public.view_moment(uuid, text), public.invite(uuid, uuid, text, text), public.job_page(uuid), public.start_applicant_chat(uuid), public.can_see_post(public.posts),
  public.delete_my_account(), public.search_listings(text, double precision, double precision, int, text[], int, text[]),
  public.jobs_near(double precision, double precision, int), public.feed(double precision, double precision, int, timestamptz, int) from public, anon;
grant execute on function public.snap_grid(geography), public.try_uuid(text), public.attachment_ok(jsonb), public.post_media_ok(jsonb), public.norm_plate(text),
  public.doc_path_locked(text), public.blocked_between(uuid, uuid), public.suggest_people(double precision, double precision, int), public.ensure_profile(text, text),
  public.view_moment(uuid, text), public.invite(uuid, uuid, text, text), public.job_page(uuid), public.start_applicant_chat(uuid), public.can_see_post(public.posts),
  public.delete_my_account(), public.search_listings(text, double precision, double precision, int, text[], int, text[]),
  public.jobs_near(double precision, double precision, int), public.feed(double precision, double precision, int, timestamptz, int) to authenticated;
revoke execute on function public.guard_profile_insert(), public.guard_insert_stamps(), public.guard_profile_private(), public.snap_location(),
  public.note_comment(), public.note_vote(), public.note_reaction(), public.check_application(), public.guard_listing_reverify(), public.prune_recommendations(),
  public.vehicle_normalise(), public.device_token_cap() from public, anon, authenticated;

-- Signed-out callers get nothing from any table, view or sequence either. Supabase grants anon every new one by default; row-level
-- security already returns no rows (no policy is for anon), and this removes the grants themselves. Runs last, so it covers every file.
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;

reset client_min_messages;
