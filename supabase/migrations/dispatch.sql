-- Dispatch: rides and deliveries on Supabase (see docs/FEATURE_CONTRACT.md, feature "dispatch").
-- Adds what the app needs on top of schema.sql: task rows with plain coordinates, online drivers for the map,
-- the counterpart's vehicle for a task, and "my open task" so a killed app returns to its trip. It also adds
-- dispatch rules: the customer's PIN is readable by the customer only, a hand-back rings again for the
-- full window, presence is stamped and typed by the server, one review per trip or order and never of your own
-- listing, and account deletion on the server.
-- Safe to re-run. Apply after schema.sql (and manage.sql); re-applying schema.sql re-grants the whole tasks table,
-- so this migration always runs after it.
set search_path = public, extensions;

-- ---------- tasks with lat/lng (PostgREST returns geography as EWKB hex, which the app cannot read) ----------
-- Delivery tasks also carry how many items the order has; the rider may not read orders, so a definer helper counts them.
create or replace function public.order_item_count(o uuid) returns int
language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select sum(greatest(1, coalesce((l->>'qty')::int, 1)))::int from public.orders x, jsonb_array_elements(x.lines) l where x.id = o), 0)
$$;

-- What the rider takes from the buyer at the door for a delivery. MARKETPLACE: the fee when the buyer pays it, plus any
-- voluntary buyer boost_fee (else just boost_fee; the shop pays the base fee at pick-up). STORE_RIDER: the whole COD bill
-- (goods, plus the fee when the buyer pays it, plus boost_fee), or just boost_fee for prepaid UPI.
-- The task's fare stays the rider's delivery fee (their earnings); this is only the amount to collect. Readable by the buyer,
-- the shop's managers and the rider holding the task; null for anyone else (a ringing rider sees it once they claim).
-- Uses to_jsonb(x)->>'boost_fee' because orders.boost_fee is added in a later migration (marketplace_resilience.sql),
-- keeping dispatch.sql safe on fresh installs and standalone re-runs without duplicating order_collect().
create or replace function public.order_collect(o uuid) returns int
language sql stable security definer set search_path = public, extensions as $$
  select case
    when x.delivery_mode = 'MARKETPLACE' then (case when x.fee_paid_by = 'BUYER' then x.delivery_fee else 0 end) + coalesce((to_jsonb(x)->>'boost_fee')::int, 0)
    when x.delivery_mode = 'STORE_RIDER' and x.payment = 'COD' then x.subtotal + (case when x.fee_paid_by = 'BUYER' then x.delivery_fee else 0 end) + coalesce((to_jsonb(x)->>'boost_fee')::int, 0)
    when x.delivery_mode = 'STORE_RIDER' then coalesce((to_jsonb(x)->>'boost_fee')::int, 0)
    else 0 end
  from public.orders x where x.id = o
    and (x.buyer_id = public.me() or public.can_manage_listing(x.listing_id)
         or exists (select 1 from public.tasks t where t.order_id = x.id and t.driver_id = public.me()))
$$;

-- ---------- when a task's status last changed ----------
-- Ringing (open_tasks_near), "my open task" and the buyer's "no rider yet" are timed from here, not from created_at:
-- a task a driver handed back starts searching again now, and a finished trip is counted from when it finished.
alter table public.tasks add column if not exists status_at timestamptz;
update public.tasks set status_at = created_at where status_at is null;
alter table public.tasks alter column status_at set default now();
alter table public.tasks alter column status_at set not null;
create or replace function public.task_status_at() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if tg_op = 'INSERT' or new.status is distinct from old.status then new.status_at := now(); end if;
  return new;
end $$;
drop trigger if exists task_status_at on public.tasks;
create trigger task_status_at before insert or update of status on public.tasks for each row execute function public.task_status_at();

-- ---------- the customer's PIN is for the customer only ----------
-- The PIN proves the driver met the customer (IN_PROGRESS needs it; for a delivery it marks the order picked up), so the
-- driver must never read it. The API may read every column of tasks except pin (so select=* on the table is refused,
-- and realtime leaves pin out); the requester gets it through tasks_geo, which asks this helper.
create or replace function public.task_pin(p_task uuid) returns text
language sql stable security definer set search_path = public, extensions as $$
  select t.pin from public.tasks t where t.id = p_task and t.requester_id = public.me()
$$;

drop view if exists public.tasks_geo cascade;
create view public.tasks_geo with (security_invoker = true) as
  select t.id, t.type, t.requester_id, t.order_id, t.vehicle_kind, t.pickup, t.pickup_label, t.drop_at, t.drop_label, t.km, t.fare,
         case when t.requester_id = public.me() then coalesce(public.task_pin(t.id), '') else '' end as pin,
         t.only_riders, t.status, t.driver_id, t.vehicle_id, t.driver_location, t.paid_with, t.created_at, t.status_at,
         st_y(t.pickup::geometry)          as pickup_lat, st_x(t.pickup::geometry)          as pickup_lng,
         st_y(t.drop_at::geometry)         as drop_lat,   st_x(t.drop_at::geometry)         as drop_lng,
         st_y(t.driver_location::geometry) as driver_lat, st_x(t.driver_location::geometry) as driver_lng,
         case when t.order_id is null then null else public.order_item_count(t.order_id) end as order_items,
         case when t.order_id is null then null else public.order_collect(t.order_id) end as collect
  from public.tasks t;
grant select on public.tasks_geo to authenticated;

-- Column privileges: everything but pin. Built from the catalogue so a column added later is readable too.
do $$ declare cols text; begin
  select string_agg(quote_ident(attname), ', ' order by attnum) into cols
    from pg_attribute where attrelid = 'public.tasks'::regclass and attnum > 0 and not attisdropped and attname <> 'pin';
  revoke select on public.tasks from authenticated, anon;
  execute format('grant select (%s) on public.tasks to authenticated', cols);
end $$;

-- ---------- reviews: one per trip or order, never of your own listing ----------
-- The table's unique (listing, author, task, order) never fires: every review leaves task or order NULL, and NULLs are
-- distinct. Earlier duplicates are removed (keeping the first) and their votes taken back off the listing's trust.
with dup as (
  select id from (select id, row_number() over (partition by author_id, task_id order by created_at, id) as n from public.reviews where task_id is not null) x where n > 1
  union
  select id from (select id, row_number() over (partition by author_id, order_id order by created_at, id) as n from public.reviews where order_id is not null) x where n > 1
), gone as (delete from public.reviews r using dup where r.id = dup.id returning r.listing_id, r.vote)
update public.listings l set trust_up = greatest(0, l.trust_up - g.up), trust_down = greatest(0, l.trust_down - g.down)
from (select listing_id, count(*) filter (where vote > 0)::int as up, count(*) filter (where vote < 0)::int as down from gone group by listing_id) g
where l.id = g.listing_id;
create unique index if not exists reviews_one_per_task on public.reviews (author_id, task_id) where task_id is not null;
create unique index if not exists reviews_one_per_order on public.reviews (author_id, order_id) where order_id is not null;

-- ---------- presence: stamped and typed by the server ----------
-- updated_at is the server's clock on every write (going online, the app's 60-second heartbeat, update_location), so a driver waiting
-- at a stand stays on the map.
-- kind comes from the vehicle while it is ACTIVE; a vehicle sent back to PENDING (after an edit) keeps the kind it was verified as.
-- Going online with an unverified vehicle stays refused by the presence policies (manage.sql), so the app's error is unchanged.
create or replace function public.presence_touch() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare v vehicles;
begin
  select * into v from public.vehicles where id = new.vehicle_id;
  if found and v.status = 'ACTIVE' then new.kind := v.kind;
  else new.kind := coalesce(case when tg_op = 'UPDATE' then old.kind end, v.kind, new.kind);
  end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists presence_touch on public.driver_presence;
create trigger presence_touch before insert or update on public.driver_presence for each row execute function public.presence_touch();
-- Riders see drivers through online_drivers_near only; the raw rows (exact positions) are each driver's own.
drop policy if exists presence_read on public.driver_presence;
create policy presence_read on public.driver_presence for select to authenticated using (profile_id = public.me());

-- ---------- online drivers around a point, for the map and "n riders nearby" ----------
-- At most 30 drivers within 10 km, verified vehicles with a presence fresher than claim_fresh_seconds. Trust comes from the driver's DRIVER
-- listing when they have one; the plate is shown by its last 4 characters (the matched rider gets it whole from task_driver).
create or replace function public.online_drivers_near(p_lat double precision, p_lng double precision, radius_m integer default 5000)
returns table (profile_id uuid, kind text, lat double precision, lng double precision, name text, model text, plate text, up integer, down integer)
language plpgsql volatile security definer set search_path = public, extensions as $$
#variable_conflict use_column
declare blur double precision := coalesce(setting('drivers_map_blur_m'), 300) / 111320.0; my uuid := me();
begin
  perform rate_hit('drivers_map');
  return query
  select case when blur > 0 then md5(p.profile_id::text || coalesce(my::text, '') || to_char(date_trunc('hour', now()), 'YYYYMMDDHH24'))::uuid else p.profile_id end,
         p.kind,
         case when blur > 0 then st_y(st_snaptogrid(p.location::geometry, blur)) else st_y(p.location::geometry) end,
         case when blur > 0 then st_x(st_snaptogrid(p.location::geometry, blur)) else st_x(p.location::geometry) end,
         case when blur > 0 then '' else pr.name end,
         v.model,
         case when blur > 0 then '' else '••' || right(v.plate, 4) end,
         coalesce(l.trust_up, 0), coalesce(l.trust_down, 0)
  from driver_presence p
  join profiles pr on pr.id = p.profile_id and pr.status = 'ACTIVE'
  join vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
  left join listings l on l.owner_id = p.profile_id and l.kind = 'DRIVER'
  where p.online and p.location is not null
    and p.updated_at > now() - make_interval(secs => dispatch_cfg('claim_fresh_seconds', 180)::double precision)
    and p.profile_id is distinct from my
    and st_dwithin(p.location, geo(p_lat, p_lng), least(greatest(coalesce(radius_m, 5000), 0), 10000))
  order by st_distance(p.location, geo(p_lat, p_lng))
  limit 30;
end $$;

-- ---------- the driver of a task, for the requester's screen (name, vehicle, trust, listing to review) ----------
create or replace function public.task_driver(p_task uuid)
returns table (profile_id uuid, name text, kind text, model text, plate text, up int, down int, listing_id uuid)
language sql stable security definer set search_path = public, extensions as $$
  select pr.id, pr.name, coalesce(v.kind, t.vehicle_kind), coalesce(v.model, ''), coalesce(v.plate, ''),
         coalesce(l.trust_up, 0), coalesce(l.trust_down, 0), l.id
  from public.tasks t
  join public.profiles pr on pr.id = t.driver_id
  left join public.vehicles v on v.id = t.vehicle_id
  left join public.listings l on l.owner_id = t.driver_id and l.kind = 'DRIVER'
  where t.id = p_task and public.me() in (t.requester_id, t.driver_id)
$$;

-- ---------- my open task: resume a trip after the app was killed ----------
-- Driver: a trip still under way. Requester: a task still searching (it rings for 3 minutes), a trip under way, or a
-- finished ride not yet marked paid, for a day (the Pay screen). A finished delivery has nothing left to do.
create or replace function public.my_open_task() returns setof public.tasks_geo
language sql stable security definer set search_path = public, extensions as $$
  select * from public.tasks_geo
  where (driver_id = public.me() and status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS'))
     or (requester_id = public.me() and (status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS')
                                          or (status = 'SEARCHING' and status_at > now() - interval '3 minutes')
                                          or (status = 'COMPLETED' and type = 'RIDE' and status_at > now() - interval '24 hours')))
  order by coalesce(driver_id = public.me(), false) desc, created_at desc
  limit 1
$$;

-- ---------- deleting my account ----------
-- The app calls this before removing the Firebase user. Trips, orders and reviews stay for the other party's records,
-- so the profile is anonymised rather than deleted: presence goes, open requests are cancelled and trips I was driving
-- go back to other drivers, the phone and UPI link are deleted, my listings are taken down (as delete_listing does),
-- my posts, moments, comments and votes are deleted, my messages are blanked and I leave every chat,
-- and the profile keeps no name, photo or home and no sign-in (signing up again with the same number starts afresh).
alter table public.profiles drop constraint if exists profiles_status_check;
alter table public.profiles add constraint profiles_status_check check (status in ('ACTIVE', 'BANNED', 'DELETED'));

-- Deletes the caller's account. The profile row is anonymised, never deleted: it keeps no name, photo, home or sign-in (signing up again
-- with the same number starts afresh). Open trips are cancelled or handed back; posts, moments, comments, votes and messages go; the
-- names of their storage files are queued in storage_cleanup (hardening_platform.sql); and so does everything that pointed at the person and would only have gone
-- with a real delete of the profile row (which never happens, the row is anonymised): contact links in both directions, settings, blocks, close
-- friends, moment views, mutes and access, device tokens, job applications, invites, vehicles and seats, notifications, the places they stood
-- when recommending, staff standing, call encryption keys; and the personal free text of their listings (business names stay, buyers' order history names them).
-- Not touched: trips, orders and reviews (the other party's records).
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me(); uid text; mine text[];
begin
  if my is null then raise exception 'not signed in'; end if;
  perform legal_hold_snapshot(my, 'ACCOUNT_DELETED');
  select auth_uid into uid from profiles where id = my;
  select coalesce(array_agg(id::text), '{}') into mine from listings where owner_id = my;
  if to_regclass('storage.objects') is not null then
    insert into storage_cleanup (bucket, name)
      select o.bucket_id, o.name from storage.objects o
       where (o.bucket_id in ('avatars', 'posts', 'moments', 'docs') and (storage.foldername(o.name))[1] = my::text)
          or (o.bucket_id = 'listing-media' and (storage.foldername(o.name))[1] = any(mine))
          or (o.bucket_id in ('chat', 'chat-e2ee') and uid in (to_jsonb(o) ->> 'owner_id', to_jsonb(o) ->> 'owner'))
    on conflict do nothing;
  end if;
  delete from driver_presence where profile_id = my;
  update tasks set status = 'CANCELLED' where requester_id = my and status in ('SEARCHING', 'MATCHED', 'ARRIVED', 'NO_DRIVER');
  insert into task_events (task_id, driver_id, vehicle_id, event) select id, my, vehicle_id, 'CANCELLED' from tasks where driver_id = my and status in ('MATCHED', 'ARRIVED');
  update tasks set status = 'SEARCHING', driver_id = null, vehicle_id = null, driver_location = null where driver_id = my and status in ('MATCHED', 'ARRIVED');
  delete from profile_private where profile_id = my;
  delete from syncs where my in (requester_id, addressee_id);
  update listings set status = 'DELETED', online = false, photo_url = null, description = '', area = '', gallery = '[]',
                      details = case when kind = 'ASSET' then details else '{}'::jsonb end,
                      title = case when kind = 'BUSINESS' then title else 'Deleted listing' end
   where owner_id = my;
  delete from posts where author_id = my;
  delete from moments where author_id = my;
  delete from post_comments where author_id = my;
  delete from post_votes where profile_id = my;
  update messages set deleted_at = now() where sender_id = my and deleted_at is null;
  delete from conversation_members where profile_id = my;
  delete from close_friends where my in (profile_id, friend_id);
  delete from listing_syncs where profile_id = my;
  delete from contact_links where my in (owner_id, profile_id);
  delete from user_settings where profile_id = my;
  delete from blocks where my in (blocker_id, blocked_id);
  delete from moment_views where viewer_id = my;
  delete from moment_mutes where my in (profile_id, muted_id);
  delete from moment_access where viewer_id = my;
  delete from device_tokens where profile_id = my;
  delete from applications where applicant_id = my;
  delete from invites where my in (inviter_id, invitee_id);
  delete from vehicles where owner_id = my;
  delete from vehicle_members where profile_id = my;
  delete from notifications where profile_id = my;
  delete from recommendations where recommender_id = my;
  delete from staff where profile_id = my;
  if to_regclass('public.addresses') is not null then delete from addresses where profile_id = my; end if;
  if to_regclass('public.product_ratings') is not null then delete from product_ratings where profile_id = my; end if;
  if to_regclass('public.profile_votes') is not null then delete from profile_votes where my in (voter_id, subject_id); end if;
  if to_regclass('public.doc_access_requests') is not null then delete from doc_access_requests where requester_id = my; end if;
  if to_regclass('public.doc_views') is not null then delete from doc_views where viewer_id = my; end if;
  if to_regclass('public.doc_checks') is not null then delete from doc_checks where profile_id = my; end if;
  if to_regclass('public.post_saves') is not null then delete from post_saves where profile_id = my; end if;
  if to_regclass('public.chat_plans') is not null then
    delete from chat_plan_replies where profile_id = my; delete from chat_plans where created_by = my;
  end if;
  if to_regclass('public.call_media_keys') is not null then
    delete from call_media_keys k where k.offered_by = my or exists (select 1 from calls c where c.id = k.call_id and my in (c.caller_id, c.callee_id));
  end if;
  -- Encrypted chats (chat_e2ee.sql): this account's phones leave the key directory; its handshake rows stay for the others, unnamed.
  if to_regclass('public.e2ee_devices') is not null then delete from e2ee_devices where profile_id = my; end if;
  if to_regclass('public.e2ee_handshakes') is not null then update e2ee_handshakes set sender_id = null where sender_id = my; end if;
  delete from reports where reporter_id = my;
  -- nudity_flags.sql: the reports this person filed, the media metadata of what they sent, and their chat media bans. Reports others
  -- filed about them stay with those reporters (as reports.target_owner does).
  if to_regclass('public.nudity_reports') is not null then
    delete from nudity_reports where reporter_id = my; delete from chat_media_log where sender_id = my; delete from chat_media_bans where profile_id = my;
  end if;
  delete from guardian_consents where profile_id = my;
  delete from profile_safety where profile_id = my;
  if to_regclass('public.feedback_posts') is not null then delete from feedback_votes where profile_id = my; delete from feedback_posts where author_id = my; end if;
  update profiles set name = '', bio = '', area = '', photo_url = null, home = null, status = 'DELETED', auth_uid = 'deleted:' || id::text where id = my;
end $$;

-- order_item_count and task_pin run as the caller inside the security-invoker view, so authenticated needs execute on
-- them too (one returns a count, the other only the caller's own PIN).
revoke execute on function public.order_item_count(uuid), public.order_collect(uuid), public.task_pin(uuid), public.online_drivers_near(double precision, double precision, int),
  public.task_driver(uuid), public.my_open_task(), public.open_tasks_near(double precision, double precision), public.claim_task(uuid),
  public.advance_task(uuid, text, text, text), public.contact_for_task(uuid), public.review(uuid, uuid, uuid, int, text, text), public.delete_my_account() from public, anon;
grant execute on function public.order_item_count(uuid), public.order_collect(uuid), public.task_pin(uuid), public.online_drivers_near(double precision, double precision, int),
  public.task_driver(uuid), public.my_open_task(), public.open_tasks_near(double precision, double precision), public.claim_task(uuid),
  public.advance_task(uuid, text, text, text), public.contact_for_task(uuid), public.review(uuid, uuid, uuid, int, text, text), public.delete_my_account() to authenticated;
-- Trigger bodies run only as triggers.
revoke execute on function public.task_status_at(), public.presence_touch() from public, anon, authenticated;
