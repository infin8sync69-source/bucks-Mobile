-- Bucks: Supabase (Postgres) schema, the base every migration builds on.
-- NOT safe to re-run on its own: it drops every policy in public and re-creates the first versions, re-grants full table and function
-- privileges, and re-creates older versions of functions that later migrations replaced. Apply it only through supabase/apply_all.sh, which
-- runs this file and then every migration in order (see supabase/README.md). The guard below refuses a re-run on a database that already
-- has Bucks tables; apply_all.sh lifts it for its own session with: set bucks.allow_schema_rerun = 'on'.
--
-- Identity: users sign in with Firebase (phone OTP). Supabase trusts the Firebase token
-- (Authentication > Third-party auth > Firebase), so auth.jwt()->>'sub' is the Firebase uid.
-- Every person, listing, vehicle, order and task gets a UUIDv7 id; people also get an
-- 8-character Bucks ID (short_code) that is easy to read out, type or scan as a QR.
--
-- Everything writes through row-level security. Actions with rules (placing an order,
-- accepting it, claiming a task, recommending someone, accepting an invite) go through
-- security-definer functions so the rules can't be bypassed from the app.

do $$ begin
  if to_regclass('public.profiles') is not null and current_setting('bucks.allow_schema_rerun', true) is distinct from 'on' then
    raise exception 'schema.sql would undo later migrations: run supabase/apply_all.sh';
  end if;
end $$;

create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
create extension if not exists pg_trgm with schema extensions;
create extension if not exists pgcrypto with schema extensions;
set search_path = public, extensions;

-- ---------- helpers ----------

-- RFC 9562 UUIDv7: 48-bit millisecond timestamp + random. Sorts by creation time, indexes well.
create or replace function public.uuid_v7() returns uuid language plpgsql volatile set search_path = public, extensions as $$
declare b bytea;
begin
  b := substring(int8send((extract(epoch from clock_timestamp()) * 1000)::bigint) from 3) || extensions.gen_random_bytes(10);
  b := set_byte(b, 6, (get_byte(b, 6) & 15) | 112);   -- version 7
  b := set_byte(b, 8, (get_byte(b, 8) & 63) | 128);   -- RFC 4122 variant
  return encode(b, 'hex')::uuid;
end $$;

-- 8-character Crockford base32 code (no I, L, O, U): readable aloud, ~1 trillion combinations.
create or replace function public.new_short_code() returns text language plpgsql volatile set search_path = public, extensions as $$
declare alphabet text := '0123456789ABCDEFGHJKMNPQRSTVWXYZ'; r bytea := extensions.gen_random_bytes(8); c text := '';
begin
  for i in 0..7 loop c := c || substr(alphabet, (get_byte(r, i) % 32) + 1, 1); end loop;
  return c;
end $$;

create or replace function public.geo(lat double precision, lng double precision) returns geography
language sql immutable set search_path = public, extensions as $$ select st_setsrid(st_makepoint(lng, lat), 4326)::geography $$;

-- Tunables in one place (community cap, radii, timeouts).
create table if not exists public.settings (key text primary key, value numeric not null);
insert into public.settings values
  ('min_recommendations', 7),          -- recommendations needed before a listing goes live
  ('recommend_radius_m', 3000),        -- recommenders must be local to the listing
  ('recommender_min_account_days', 14),
  ('delivery_radius_m', 3000),         -- bikes rung for a delivery
  ('ride_radius_m', 5000),
  ('order_accept_minutes', 5),
  ('delivery_base_fee', 20), ('delivery_fee_per_km', 8)
on conflict (key) do nothing;
create or replace function public.setting(k text) returns numeric language sql stable set search_path = public, extensions as $$ select value from public.settings where key = k $$;

-- ---------- people ----------

create table if not exists public.profiles (
  id          uuid primary key default public.uuid_v7(),
  auth_uid    text unique not null,                       -- Firebase uid today; any auth later
  short_code  text unique not null default public.new_short_code(),
  name        text not null default '',
  bio         text not null default '',
  area        text not null default '',
  photo_url   text,
  home        geography(point, 4326),                     -- where they live/work; used for "local" recommendations
  trust_up    int not null default 0,
  trust_down  int not null default 0,
  status      text not null default 'ACTIVE' check (status in ('ACTIVE', 'BANNED')),
  created_at  timestamptz not null default now()
);
-- Phone and payment QR are private: only the person, and counterparties of an active trip/order, can read them.
create table if not exists public.profile_private (
  profile_id  uuid primary key references public.profiles on delete cascade,
  phone       text,
  upi_uri     text                                        -- decoded from the payment QR the person uploads
);

-- Current person's profile id, from the signed-in token.
create or replace function public.me() returns uuid language sql stable security definer set search_path = public, extensions as $$
  select id from public.profiles where auth_uid = auth.jwt()->>'sub' and status = 'ACTIVE'
$$;

-- "Sync": a two-way connection between people (replaces follow).
create table if not exists public.syncs (
  requester_id uuid not null references public.profiles on delete cascade,
  addressee_id uuid not null references public.profiles on delete cascade,
  status       text not null default 'PENDING' check (status in ('PENDING', 'ACCEPTED')),
  created_at   timestamptz not null default now(),
  primary key (requester_id, addressee_id),
  check (requester_id <> addressee_id)
);

-- ---------- listings: every public profile (business, skill, driver) ----------

create table if not exists public.listings (
  id          uuid primary key default public.uuid_v7(),
  kind        text not null check (kind in ('BUSINESS', 'SKILL', 'DRIVER')),
  owner_id    uuid not null references public.profiles on delete cascade,
  title       text not null,
  category    text not null default '',
  description text not null default '',
  photo_url   text,
  area        text not null default '',
  location    geography(point, 4326),
  details     jsonb not null default '{}',                -- kind-specific: hours, free_delivery, level, rate, languages...
  status      text not null default 'PENDING' check (status in ('PENDING', 'LIVE', 'SUSPENDED')),
  online      boolean not null default false,
  trust_up    int not null default 0,
  trust_down  int not null default 0,
  search      tsvector generated always as (to_tsvector('simple', coalesce(title, '') || ' ' || coalesce(category, '') || ' ' || coalesce(description, ''))) stored,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists listings_search_idx on public.listings using gin (search);
create index if not exists listings_title_trgm on public.listings using gin (title extensions.gin_trgm_ops);
create index if not exists listings_location_idx on public.listings using gist (location);
create unique index if not exists one_driver_profile on public.listings (owner_id) where kind = 'DRIVER';

-- Who runs a listing. OWNER: everything. ADMIN: operate on the owner's behalf. STORE_RIDER: the store's own delivery riders.
create table if not exists public.listing_members (
  listing_id  uuid not null references public.listings on delete cascade,
  profile_id  uuid not null references public.profiles on delete cascade,
  role        text not null check (role in ('OWNER', 'ADMIN', 'STORE_RIDER')),
  created_at  timestamptz not null default now(),
  primary key (listing_id, profile_id)
);
create or replace function public.listing_role(l uuid) returns text language sql stable security definer set search_path = public, extensions as $$
  select role from public.listing_members where listing_id = l and profile_id = public.me()
$$;
create or replace function public.can_manage_listing(l uuid) returns boolean language sql stable set search_path = public, extensions as $$
  select coalesce(public.listing_role(l) in ('OWNER', 'ADMIN'), false)
$$;
-- The creator becomes OWNER automatically.
create or replace function public.listing_add_owner() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin insert into public.listing_members values (new.id, new.owner_id, 'OWNER') on conflict do nothing; return new; end $$;
drop trigger if exists listing_owner on public.listings;
create trigger listing_owner after insert on public.listings for each row execute function public.listing_add_owner();

-- Products (businesses) and services (skills), one table.
create table if not exists public.items (
  id          uuid primary key default public.uuid_v7(),
  listing_id  uuid not null references public.listings on delete cascade,
  kind        text not null default 'PRODUCT' check (kind in ('PRODUCT', 'SERVICE')),
  name        text not null,
  price       int not null check (price >= 0),           -- rupees
  mrp         int,
  unit        text not null default '',                   -- "1 kg", "per hour", "per visit"
  group_name  text not null default '',                   -- menu section / aisle
  photo_url   text,
  in_stock    boolean not null default true,
  sort        int not null default 0,
  created_at  timestamptz not null default now()
);
create index if not exists items_listing_idx on public.items (listing_id);
create index if not exists items_name_trgm on public.items using gin (name extensions.gin_trgm_ops);

-- People sync with listings they like (shows their posts in the feed).
create table if not exists public.listing_syncs (
  profile_id  uuid not null references public.profiles on delete cascade,
  listing_id  uuid not null references public.listings on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (profile_id, listing_id)
);

-- ---------- vehicles: internal records, managed by owner and admins (drivers) ----------

create table if not exists public.vehicles (
  id          uuid primary key default public.uuid_v7(),
  owner_id    uuid not null references public.profiles on delete cascade,
  kind        text not null check (kind in ('BIKE', 'AUTO', 'CAB')),
  model       text not null default '',
  plate       text not null unique,
  docs        jsonb not null default '[]',               -- storage paths of RC, insurance, permit
  status      text not null default 'PENDING' check (status in ('PENDING', 'ACTIVE', 'SUSPENDED')),
  created_at  timestamptz not null default now()
);
create table if not exists public.vehicle_members (
  vehicle_id  uuid not null references public.vehicles on delete cascade,
  profile_id  uuid not null references public.profiles on delete cascade,
  role        text not null check (role in ('OWNER', 'ADMIN')),
  primary key (vehicle_id, profile_id)
);
create or replace function public.vehicle_role(v uuid) returns text language sql stable security definer set search_path = public, extensions as $$
  select role from public.vehicle_members where vehicle_id = v and profile_id = public.me()
$$;
create or replace function public.vehicle_add_owner() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin insert into public.vehicle_members values (new.id, new.owner_id, 'OWNER') on conflict do nothing; return new; end $$;
drop trigger if exists vehicle_owner on public.vehicles;
create trigger vehicle_owner after insert on public.vehicles for each row execute function public.vehicle_add_owner();

-- Admin invites for listings and vehicles, sent to a Bucks ID.
create table if not exists public.invites (
  id          uuid primary key default public.uuid_v7(),
  listing_id  uuid references public.listings on delete cascade,
  vehicle_id  uuid references public.vehicles on delete cascade,
  inviter_id  uuid not null references public.profiles,
  invitee_id  uuid not null references public.profiles on delete cascade,
  role        text not null check (role in ('ADMIN', 'STORE_RIDER')),
  status      text not null default 'PENDING' check (status in ('PENDING', 'ACCEPTED', 'DECLINED', 'REVOKED')),
  created_at  timestamptz not null default now(),
  check ((listing_id is null) <> (vehicle_id is null))
);

-- ---------- community cap: local recommendations ----------

create table if not exists public.recommendations (
  listing_id     uuid not null references public.listings on delete cascade,
  recommender_id uuid not null references public.profiles on delete cascade,
  at_location    geography(point, 4326) not null,
  created_at     timestamptz not null default now(),
  primary key (listing_id, recommender_id)
);
-- Short-lived tokens the listing owner shows as a QR; scanning one in person is the only way to recommend.
create table if not exists public.recommend_tokens (
  token       text primary key,
  listing_id  uuid not null references public.listings on delete cascade,
  expires_at  timestamptz not null
);

-- ---------- presence, tasks (rides and deliveries), orders ----------

-- Where online drivers are. Riders and the dispatcher read it; each driver writes their own row.
create table if not exists public.driver_presence (
  profile_id  uuid primary key references public.profiles on delete cascade,
  vehicle_id  uuid not null references public.vehicles on delete cascade,
  kind        text not null,
  online      boolean not null default false,
  location    geography(point, 4326),
  updated_at  timestamptz not null default now()
);
create index if not exists presence_location_idx on public.driver_presence using gist (location);

create table if not exists public.orders (
  id            uuid primary key default public.uuid_v7(),
  listing_id    uuid not null references public.listings,
  buyer_id      uuid not null references public.profiles,
  lines         jsonb not null,                           -- [{item_id, name, price, qty}] priced by the server
  subtotal      int not null,
  delivery_fee  int not null default 0,
  fee_paid_by   text not null default 'BUYER' check (fee_paid_by in ('BUYER', 'VENDOR')),
  delivery_mode text not null default 'MARKETPLACE' check (delivery_mode in ('MARKETPLACE', 'STORE_RIDER', 'PICKUP')),
  payment       text not null default 'UPI' check (payment in ('UPI', 'COD')),
  drop_location geography(point, 4326),
  drop_label    text not null default '',
  status        text not null default 'PLACED' check (status in ('PLACED', 'ACCEPTED', 'REJECTED', 'READY', 'PICKED_UP', 'DELIVERED', 'CANCELLED')),
  accept_by     timestamptz not null,
  created_at    timestamptz not null default now()
);

create table if not exists public.tasks (
  id            uuid primary key default public.uuid_v7(),
  type          text not null check (type in ('RIDE', 'DELIVERY')),
  requester_id  uuid not null references public.profiles,
  order_id      uuid references public.orders on delete cascade,
  vehicle_kind  text not null,
  pickup        geography(point, 4326) not null,
  pickup_label  text not null default '',
  drop_at       geography(point, 4326) not null,
  drop_label    text not null default '',
  km            numeric not null default 0,
  fare          int not null default 0,
  pin           text not null default lpad((floor(random() * 10000))::int::text, 4, '0'),
  only_riders   uuid[],                                   -- store riders only (cash on delivery); null = marketplace
  status        text not null default 'SEARCHING' check (status in ('SEARCHING', 'MATCHED', 'ARRIVED', 'IN_PROGRESS', 'COMPLETED', 'PAID', 'NO_DRIVER', 'CANCELLED')),
  driver_id     uuid references public.profiles,
  vehicle_id    uuid references public.vehicles,
  driver_location geography(point, 4326),
  paid_with     text,
  created_at    timestamptz not null default now()
);
create index if not exists tasks_open_idx on public.tasks (status, vehicle_kind) where status = 'SEARCHING';
create index if not exists tasks_pickup_idx on public.tasks using gist (pickup);

-- Every accept, reject and completion, per driver and vehicle: feeds the owner's dashboard.
create table if not exists public.task_events (
  id          bigint generated always as identity primary key,
  task_id     uuid not null references public.tasks on delete cascade,
  driver_id   uuid not null references public.profiles,
  vehicle_id  uuid not null references public.vehicles,
  event       text not null check (event in ('ACCEPTED', 'REJECTED', 'MISSED', 'COMPLETED', 'CANCELLED')),
  km          numeric not null default 0,
  fare        int not null default 0,
  at          timestamptz not null default now()
);

-- Reviews are only accepted against a completed task or delivered order (enforced in review()).
create table if not exists public.reviews (
  id          uuid primary key default public.uuid_v7(),
  listing_id  uuid not null references public.listings on delete cascade,
  author_id   uuid not null references public.profiles,
  task_id     uuid references public.tasks,
  order_id    uuid references public.orders,
  vote        smallint not null check (vote in (-1, 1)),
  comment     text not null check (length(comment) > 0),
  created_at  timestamptz not null default now(),
  unique (listing_id, author_id, task_id, order_id)
);

-- ---------- jobs ----------

create table if not exists public.jobs (
  id          uuid primary key default public.uuid_v7(),
  listing_id  uuid not null references public.listings on delete cascade,
  title       text not null,
  description text not null default '',
  pay         text not null default '',
  job_type    text not null default 'FULL_TIME' check (job_type in ('FULL_TIME', 'PART_TIME', 'GIG')),
  open        boolean not null default true,
  created_by  uuid not null references public.profiles,
  created_at  timestamptz not null default now()
);
create table if not exists public.applications (
  id          uuid primary key default public.uuid_v7(),
  job_id      uuid not null references public.jobs on delete cascade,
  applicant_id uuid not null references public.profiles on delete cascade,
  skill_listing_ids uuid[] not null default '{}',        -- the applicant's skill profiles they apply with
  note        text not null default '',
  status      text not null default 'APPLIED' check (status in ('APPLIED', 'SHORTLISTED', 'REJECTED', 'HIRED', 'WITHDRAWN')),
  created_at  timestamptz not null default now(),
  unique (job_id, applicant_id)
);

-- ---------- row-level security ----------

alter table public.settings enable row level security;
alter table public.profiles enable row level security;
alter table public.profile_private enable row level security;
alter table public.syncs enable row level security;
alter table public.listings enable row level security;
alter table public.listing_members enable row level security;
alter table public.items enable row level security;
alter table public.listing_syncs enable row level security;
alter table public.vehicles enable row level security;
alter table public.vehicle_members enable row level security;
alter table public.invites enable row level security;
alter table public.recommendations enable row level security;
alter table public.recommend_tokens enable row level security;
alter table public.driver_presence enable row level security;
alter table public.orders enable row level security;
alter table public.tasks enable row level security;
alter table public.task_events enable row level security;
alter table public.reviews enable row level security;
alter table public.jobs enable row level security;
alter table public.applications enable row level security;

do $$ declare r record; begin
  for r in select policyname, tablename from pg_policies where schemaname = 'public' loop
    execute format('drop policy if exists %I on public.%I', r.policyname, r.tablename);
  end loop;
end $$;

create policy settings_read on public.settings for select to authenticated using (true);

create policy profiles_read on public.profiles for select to authenticated using (true);
create policy profiles_insert on public.profiles for insert to authenticated with check (auth_uid = ((select auth.jwt()) ->> 'sub'));
create policy profiles_update on public.profiles for update to authenticated using (id = public.me()) with check (id = public.me());
-- Trust, status and identity fields (and the Bucks ID card date) only change through Bucks' own functions.
create or replace function public.guard_profile() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user = 'authenticated' and (new.trust_up <> old.trust_up or new.trust_down <> old.trust_down or new.status <> old.status
     or new.auth_uid <> old.auth_uid or new.short_code <> old.short_code or new.created_at <> old.created_at
     or new.id_issued_at <> old.id_issued_at) then
    raise exception 'trust, status and ids are managed by Bucks';
  end if;
  return new;
end $$;
drop trigger if exists profile_guard on public.profiles;
create trigger profile_guard before update on public.profiles for each row execute function public.guard_profile();
create policy private_self on public.profile_private for all to authenticated using (profile_id = public.me()) with check (profile_id = public.me());

create policy syncs_read on public.syncs for select to authenticated using (public.me() in (requester_id, addressee_id));
create policy syncs_request on public.syncs for insert to authenticated with check (requester_id = public.me() and status = 'PENDING');
create policy syncs_accept on public.syncs for update to authenticated using (addressee_id = public.me()) with check (addressee_id = public.me());
create policy syncs_delete on public.syncs for delete to authenticated using (public.me() in (requester_id, addressee_id));

-- Live listings are public; pending ones are visible to their members (and via the recommend QR flow).
create policy listings_read on public.listings for select to authenticated using (status = 'LIVE' or public.listing_role(id) is not null);
create policy listings_insert on public.listings for insert to authenticated with check (owner_id = public.me() and status = 'PENDING' and trust_up = 0 and trust_down = 0);
create policy listings_update on public.listings for update to authenticated using (public.can_manage_listing(id))
  with check (public.can_manage_listing(id));
create policy listings_delete on public.listings for delete to authenticated using (public.listing_role(id) = 'OWNER');
-- Status and trust only change through the server functions below.
create or replace function public.guard_listing() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user = 'authenticated' and (new.status <> old.status or new.trust_up <> old.trust_up or new.trust_down <> old.trust_down or new.owner_id <> old.owner_id or new.kind <> old.kind) then
    raise exception 'status, trust, owner and kind are managed by Bucks';
  end if;
  new.updated_at := now(); return new;
end $$;
drop trigger if exists listing_guard on public.listings;
create trigger listing_guard before update on public.listings for each row execute function public.guard_listing();

create policy members_read on public.listing_members for select to authenticated
  using (profile_id = public.me() or public.listing_role(listing_id) is not null or exists (select 1 from public.listings l where l.id = listing_id and l.status = 'LIVE'));
create policy members_remove on public.listing_members for delete to authenticated
  using ((public.listing_role(listing_id) = 'OWNER' and role <> 'OWNER') or (profile_id = public.me() and role <> 'OWNER'));

create policy items_read on public.items for select to authenticated using (exists (select 1 from public.listings l where l.id = listing_id));
create policy items_insert on public.items for insert to authenticated with check (public.can_manage_listing(listing_id));
create policy items_update on public.items for update to authenticated using (public.can_manage_listing(listing_id)) with check (public.can_manage_listing(listing_id));
create policy items_delete on public.items for delete to authenticated using (public.can_manage_listing(listing_id));

create policy lsync_read on public.listing_syncs for select to authenticated using (true);
create policy lsync_self on public.listing_syncs for insert to authenticated with check (profile_id = public.me());
create policy lsync_delete on public.listing_syncs for delete to authenticated using (profile_id = public.me());

create policy vehicles_read on public.vehicles for select to authenticated using (public.vehicle_role(id) is not null);
create policy vehicles_insert on public.vehicles for insert to authenticated with check (owner_id = public.me() and status = 'PENDING');
create policy vehicles_update on public.vehicles for update to authenticated using (public.vehicle_role(id) = 'OWNER') with check (public.vehicle_role(id) = 'OWNER');
create policy vehicles_delete on public.vehicles for delete to authenticated using (public.vehicle_role(id) = 'OWNER');
-- Status and verification only change through Bucks. Bucks checks a specific vehicle's papers. The owner may still edit anything, but changing the type, the plate or the
-- documents of a checked vehicle puts it back to PENDING. Documents are compared by their storage paths, so the app
-- re-sending the same list in a different JSON shape or key order does not restart the check.
create or replace function public.guard_vehicle() returns trigger language plpgsql set search_path = public, extensions as $$
declare old_paths text[]; new_paths text[];
begin
  if current_user = 'authenticated' then
    if new.status <> old.status or new.owner_id <> old.owner_id then raise exception 'vehicle status is managed by Bucks'; end if;
    select coalesce(array_agg(x.p order by x.p), '{}') into old_paths
      from jsonb_array_elements(case when jsonb_typeof(old.docs) = 'array' then old.docs else '[]'::jsonb end) e, lateral (select coalesce(e->>'path', e#>>'{}') as p) x;
    select coalesce(array_agg(x.p order by x.p), '{}') into new_paths
      from jsonb_array_elements(case when jsonb_typeof(new.docs) = 'array' then new.docs else '[]'::jsonb end) e, lateral (select coalesce(e->>'path', e#>>'{}') as p) x;
    if new.kind <> old.kind or new.plate <> old.plate or new_paths <> old_paths then new.status := 'PENDING'; end if;
  end if;
  return new;
end $$;
drop trigger if exists vehicle_guard on public.vehicles;
create trigger vehicle_guard before update on public.vehicles for each row execute function public.guard_vehicle();
create policy vmembers_read on public.vehicle_members for select to authenticated using (public.vehicle_role(vehicle_id) is not null);
create policy vmembers_remove on public.vehicle_members for delete to authenticated
  using ((public.vehicle_role(vehicle_id) = 'OWNER' and role <> 'OWNER') or (profile_id = public.me() and role <> 'OWNER'));

create policy invites_read on public.invites for select to authenticated using (public.me() in (inviter_id, invitee_id));
create policy invites_revoke on public.invites for update to authenticated using (inviter_id = public.me()) with check (inviter_id = public.me() and status = 'REVOKED');

create policy recs_read on public.recommendations for select to authenticated using (true);

create policy presence_read on public.driver_presence for select to authenticated using (online or profile_id = public.me());
create policy presence_insert on public.driver_presence for insert to authenticated with check (profile_id = public.me() and public.vehicle_role(vehicle_id) is not null);
create policy presence_update on public.driver_presence for update to authenticated using (profile_id = public.me()) with check (profile_id = public.me() and public.vehicle_role(vehicle_id) is not null);
create policy presence_delete on public.driver_presence for delete to authenticated using (profile_id = public.me());

create policy orders_read on public.orders for select to authenticated using (buyer_id = public.me() or public.listing_role(listing_id) is not null);

-- Open tasks are visible to online drivers of the right vehicle (or to the store's riders); after that only to the two parties.
create policy tasks_read on public.tasks for select to authenticated using (
  requester_id = public.me() or driver_id = public.me()
  or (status = 'SEARCHING' and (only_riders is null or public.me() = any(only_riders))
      and exists (select 1 from public.driver_presence p where p.profile_id = public.me() and p.online and p.kind = vehicle_kind)));

create policy events_read on public.task_events for select to authenticated using (driver_id = public.me() or public.vehicle_role(vehicle_id) = 'OWNER');
create policy reviews_read on public.reviews for select to authenticated using (true);

create policy jobs_read on public.jobs for select to authenticated using (open or public.listing_role(listing_id) is not null);
create policy jobs_insert on public.jobs for insert to authenticated with check (public.can_manage_listing(listing_id) and created_by = public.me());
create policy jobs_update on public.jobs for update to authenticated using (public.can_manage_listing(listing_id)) with check (public.can_manage_listing(listing_id));
create policy jobs_delete on public.jobs for delete to authenticated using (public.can_manage_listing(listing_id));
create policy apps_read on public.applications for select to authenticated
  using (applicant_id = public.me() or exists (select 1 from public.jobs j where j.id = job_id and public.can_manage_listing(j.listing_id)));
create policy apps_apply on public.applications for insert to authenticated
  with check (applicant_id = public.me() and status = 'APPLIED' and exists (select 1 from public.jobs j where j.id = job_id and j.open));
create policy apps_update on public.applications for update to authenticated
  using (applicant_id = public.me() or exists (select 1 from public.jobs j where j.id = job_id and public.can_manage_listing(j.listing_id)))
  with check ((applicant_id = public.me() and status = 'WITHDRAWN') or exists (select 1 from public.jobs j where j.id = job_id and public.can_manage_listing(j.listing_id)));

-- ---------- functions the app calls ----------

create or replace function public.respond_invite(p_invite uuid, p_accept boolean) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare i invites;
begin
  select * into i from invites where id = p_invite and invitee_id = me() and status = 'PENDING' for update;
  if not found then raise exception 'invite not found'; end if;
  update invites set status = case when p_accept then 'ACCEPTED' else 'DECLINED' end where id = p_invite;
  if p_accept and i.listing_id is not null then insert into listing_members values (i.listing_id, i.invitee_id, i.role) on conflict (listing_id, profile_id) do update set role = excluded.role; end if;
  if p_accept and i.vehicle_id is not null then insert into vehicle_members values (i.vehicle_id, i.invitee_id, 'ADMIN') on conflict do nothing; end if;
end $$;

-- Owner shows this as a QR; valid for 2 minutes.
create or replace function public.recommend_token(p_listing uuid) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare t text := encode(extensions.gen_random_bytes(12), 'hex');
begin
  if not can_manage_listing(p_listing) then raise exception 'not your listing'; end if;
  delete from recommend_tokens where expires_at < now();
  insert into recommend_tokens values (t, p_listing, now() + interval '2 minutes');
  return t;
end $$;

-- ---------- place_order: local delivery (only inside the shop's radius) and pick-up; SHIP goes to place_order_ship ----------
-- Prices come from the items table, never from the app. The shop must be LIVE and open; a store's own rider needs a STORE_RIDER member and
-- cash on delivery needs details.cod. Limits: 3 orders waiting for a shop at a time, 10 an hour, 30 lines of 1 to 99 each.
create or replace function public.place_order(p_listing uuid, p_lines jsonb, p_lat double precision, p_lng double precision, p_drop_label text, p_payment text, p_mode text)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare l listings; lines jsonb := '[]'; sub int := 0; line jsonb; it items; q int; km numeric; fee int := 0; oid uuid; my uuid := public.me(); drop_at geography; radius_m numeric;
begin
  if my is null then raise exception 'not signed in'; end if;
  if p_mode = 'SHIP' then raise exception 'use place_order_ship for shipped orders'; end if;
  select * into l from listings where id = p_listing and kind = 'BUSINESS' and status = 'LIVE';
  if not found then raise exception 'this shop is not taking orders'; end if;
  if not l.online then raise exception 'this shop is closed right now'; end if;   -- switched off by the owner (MyListings "closed")
  if l.owner_id = my or listing_role(p_listing) is not null then raise exception 'you cannot order from your own shop'; end if;
  if p_mode is null or p_mode not in ('MARKETPLACE', 'STORE_RIDER', 'PICKUP') then raise exception 'choose delivery or pick-up'; end if;
  if p_payment is null or p_payment not in ('UPI', 'COD') then raise exception 'choose how you will pay'; end if;
  if p_payment = 'COD' and p_mode <> 'STORE_RIDER' then raise exception 'cash on delivery is only with the store''s own riders'; end if;
  if p_mode = 'STORE_RIDER' and not exists (select 1 from listing_members m where m.listing_id = p_listing and m.role = 'STORE_RIDER') then
    raise exception 'this shop has no riders of its own; choose a Bucks rider or pick it up';
  end if;
  if p_payment = 'COD' and lower(coalesce(l.details->>'cod', '')) <> 'true' then raise exception 'this shop does not take cash on delivery'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'your cart is empty'; end if;
  if jsonb_array_length(p_lines) > 30 then raise exception 'too many items in one order (30 lines at most)'; end if;
  drop_at := case when p_lat between -90 and 90 and p_lng between -180 and 180 then geo(p_lat, p_lng) end;
  if drop_at is null and p_mode <> 'PICKUP' then raise exception 'that delivery location is not valid'; end if;
  perform pg_advisory_xact_lock(hashtextextended('order:' || my::text, 0));
  -- Only orders the shop can still answer count: an order past accept_by is dead even while expire_orders has not run (it is a cron job,
  -- and a project without pg_cron would otherwise lock the buyer out until he cancelled each one by hand).
  if (select count(*) from orders where buyer_id = my and status = 'PLACED' and accept_by > now()) >= 3 then
    raise exception 'you already have 3 orders waiting for a shop to answer; wait for them first';
  end if;
  if (select count(*) from orders where buyer_id = my and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'you have placed 10 orders in the last hour; try again later';
  end if;
  for line in select * from jsonb_array_elements(p_lines) loop
    if jsonb_typeof(line) <> 'object' or coalesce(line->>'item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'an item is no longer available'; end if;
    if (line->>'qty') is null then q := 1;
    elsif (line->>'qty') ~ '^[0-9]{1,4}$' then q := (line->>'qty')::int;
    else raise exception 'quantity must be between 1 and 99'; end if;
    if q < 1 or q > 99 then raise exception 'quantity must be between 1 and 99'; end if;
    select * into it from items where id = (line->>'item_id')::uuid and listing_id = p_listing and in_stock for update;
    if not found then raise exception 'an item is no longer available'; end if;
    if it.stock is not null and q > it.stock then raise exception 'only % left of %', it.stock, it.name; end if;
    if it.stock is not null then update items set stock = stock - q where id = it.id; end if;
    lines := lines || jsonb_build_object('item_id', it.id, 'name', it.name, 'price', it.price, 'qty', q);
    sub := sub + it.price * q;
  end loop;
  if p_mode <> 'PICKUP' then
    radius_m := greatest(coalesce(nullif(l.details->>'delivery_radius_km', '')::numeric, 5), 1) * 1000;
    if l.location is null or st_distance(l.location, drop_at) > radius_m then
      raise exception '%', 'this shop is too far for local delivery; ship it to an address instead'
        || case when lower(coalesce(l.details->>'ships_india', '')) = 'true' then '' else ' or pick it up' end;
    end if;
    km := round((st_distance(l.location, drop_at) / 1000.0 * 1.3)::numeric, 1);   -- road ~1.3x straight line
    fee := (setting('delivery_base_fee') + setting('delivery_fee_per_km') * km)::int;
  end if;
  insert into orders (listing_id, buyer_id, lines, subtotal, delivery_fee, fee_paid_by, delivery_mode, payment, drop_location, drop_label, accept_by)
  values (p_listing, my, lines, sub, fee, case when coalesce((l.details->>'free_delivery')::boolean, false) then 'VENDOR' else 'BUYER' end,
          p_mode, p_payment, drop_at, left(coalesce(p_drop_label, ''), 260), now() + make_interval(mins => setting('order_accept_minutes')::int))
  returning id into oid;
  return oid;
end $$;

-- ---------- vendor: accept or reject ----------
-- Orders nobody accepted in time are rejected (schedule with pg_cron, see SUPABASE_SETUP.md).
create or replace function public.expire_orders() returns int language sql security definer set search_path = public, extensions as $$
  with x as (update orders set status = 'REJECTED' where status = 'PLACED' and accept_by < now() returning 1) select count(*)::int from x
$$;

-- ---------- ringing: the request list of an online driver, nearest first ----------
-- Never your own request, and the PIN is never in it.
-- lat and lng are still accepted (old apps send them) but no longer decide anything: the server uses the presence position.
create or replace function public.open_tasks_near(lat double precision, lng double precision) returns setof public.tasks
language sql stable security definer set search_path = public, extensions as $$
  select m.*
  from public.tasks t
  join public.driver_presence p on p.profile_id = public.me()
  cross join lateral jsonb_populate_record(t, jsonb_build_object('pin', '')) m
  where t.status = 'SEARCHING' and public.can_claim(t.type, t.vehicle_kind, t.pickup, t.requester_id, t.only_riders, t.status_at, coalesce(t.allow_auto, false), coalesce(t.wave_sent, 1))
  order by st_distance(t.pickup, p.location)
$$;

-- ---------- claiming: the first driver wins, one trip at a time ----------
-- false = not claimable (taken, too far, stale, not eligible). Raises only when the driver themself is not ready.
-- The presence row is locked for the whole call, so two claims by one driver cannot both pass "one trip at a time" or the hand-back cap.
-- The cap is checked here as well as at hand-back, and it counts CANCELLED events however they came about (the driver's own hand-back,
-- or expire_tasks handing back a trip whose driver went silent): claiming is what reveals the requester's phone, so this is the limit
-- on how many phones one driver account can read an hour (3), whatever they do with the trip afterwards.
create or replace function public.claim_task(p_task uuid) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := public.me(); p driver_presence; v vehicles; t tasks; k int;
begin
  select * into p from driver_presence where profile_id = my for update;
  if not found or not p.online then raise exception 'go online first'; end if;
  select * into v from vehicles where id = p.vehicle_id;
  if not found or v.status <> 'ACTIVE' then raise exception 'vehicle not verified'; end if;
  if exists (select 1 from tasks x where x.driver_id = my and x.id <> p_task and x.status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS')) then
    raise exception 'finish your current trip before taking another';
  end if;
  select count(*) into k from task_events where driver_id = my and event = 'CANCELLED' and at > now() - interval '1 hour';
  if k >= 3 then raise exception 'you have handed back % trips in the last hour; try again later', k; end if;
  update tasks set status = 'MATCHED', driver_id = my, vehicle_id = v.id, driver_location = p.location
   where id = p_task and status = 'SEARCHING' and public.can_claim(type, vehicle_kind, pickup, requester_id, only_riders, status_at, coalesce(allow_auto, false), coalesce(wave_sent, 1))
  returning * into t;
  if not found then return false; end if;
  insert into task_events (task_id, driver_id, vehicle_id, event, km, fare) values (t.id, my, v.id, 'ACCEPTED', t.km, t.fare);
  return true;
end $$;

-- Driver declined or let it ring out: counts in the owner's stats.
create or replace function public.pass_task(p_task uuid, p_missed boolean default false) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare p driver_presence;
begin
  select * into p from driver_presence where profile_id = me();
  if found then insert into task_events (task_id, driver_id, vehicle_id, event) values (p_task, me(), p.vehicle_id, case when p_missed then 'MISSED' else 'REJECTED' end); end if;
end $$;

-- ---------- moving a task along ----------
-- Driver: ARRIVED (near the pick-up) -> IN_PROGRESS (the requester's PIN, 5 tries) -> COMPLETED (a minimum time, near the drop);
-- or hand it back from MATCHED / ARRIVED (3 an hour). The drop check is waived once the trip has run for max(30 min, 6 min per km).
-- A wrong PIN returns the task unchanged and counts the try: an exception would roll the counter back. A hand-back resets the counter
-- and rotates the PIN.
-- Requester: CANCELLED (before pick-up, or during the trip once the driver has been silent for over 10 minutes), NO_DRIVER, PAID.
-- Completing a delivery marks its order delivered. A hand-back rings again for the full window, and the row returned to a driver never carries the PIN.
create or replace function public.advance_task(p_task uuid, p_status text, p_pin text default null, p_paid_with text default null) returns public.tasks
language plpgsql security definer set search_path = public, extensions as $$
declare t tasks; my uuid := public.me();
begin
  select * into t from tasks where id = p_task for update;
  if not found then raise exception 'task not found'; end if;
  if t.driver_id = my then
    if p_status = 'ARRIVED' and t.status = 'MATCHED' then
      perform public.driver_near_check(t.pickup, 'arrive_radius_m', 800, 'the pick-up');
    elsif p_status = 'IN_PROGRESS' and t.status = 'ARRIVED' then
      if t.pin_attempts >= 5 then raise exception 'too many wrong PIN attempts; hand the trip back' using detail = 'BK_PIN_LOCKED'; end if;
      if p_pin is distinct from t.pin then
        update tasks set pin_attempts = pin_attempts + 1 where id = t.id returning * into t;
        t.pin := '';
        return t;
      end if;
    elsif p_status = 'COMPLETED' and t.status = 'IN_PROGRESS' then
      if t.status_at > now() - make_interval(secs => public.dispatch_cfg('min_trip_seconds', 60)::double precision) then
        raise exception 'the trip has only just started; you can complete it after % seconds', public.dispatch_cfg('min_trip_seconds', 60)::int;
      end if;
      if t.status_at > now() - make_interval(mins => greatest(30, ceil(t.km * 6)::int)) then
        perform public.driver_near_check(t.drop_at, 'complete_radius_m', 2000, 'the drop');
      end if;
      insert into task_events (task_id, driver_id, vehicle_id, event, km, fare) values (t.id, my, t.vehicle_id, 'COMPLETED', t.km, t.fare);
      if t.order_id is not null then update orders set status = 'DELIVERED' where id = t.order_id; end if;
    elsif p_status = 'SEARCHING' then raise exception 'hand it back from the trip screen so a reason is recorded';
    else raise exception 'cannot go from % to %', t.status, p_status using detail = 'BK_BAD_TRANSITION'; end if;
    if p_status = 'IN_PROGRESS' and t.order_id is not null then update orders set status = 'PICKED_UP' where id = t.order_id; end if;
  elsif t.requester_id = my then
    if p_status = 'CANCELLED' and t.status = 'IN_PROGRESS'
          and not exists (select 1 from driver_presence p where p.profile_id = t.driver_id and p.updated_at > now() - interval '10 minutes') then
      insert into task_events (task_id, driver_id, vehicle_id, event) values (t.id, t.driver_id, t.vehicle_id, 'MISSED');
      if t.order_id is not null then update orders set status = 'CANCELLED', cancelled_by = 'BUYER' where id = t.order_id and status = 'PICKED_UP'; end if;
    elsif p_status = 'CANCELLED' and t.status in ('SEARCHING', 'MATCHED', 'ARRIVED', 'NO_DRIVER') then
      raise exception 'cancel it from the ride or order screen so a reason is recorded';
    elsif p_status = 'NO_DRIVER' and t.status = 'SEARCHING' then null;
    elsif p_status = 'PAID' and t.status = 'COMPLETED' then null;
    else raise exception 'cannot go from % to %', t.status, p_status using detail = 'BK_BAD_TRANSITION'; end if;
  else raise exception 'not your task'; end if;
  update tasks set status = p_status, paid_with = case when p_status = 'PAID' then coalesce(p_paid_with, paid_with) else paid_with end where id = p_task returning * into t;
  if t.requester_id is distinct from my then t.pin := ''; end if;
  return t;
end $$;

-- ---------- contact ----------
-- Once a trip is matched and for a day after it completes. The rider gets the driver's phone and UPI link (to pay); the driver
-- gets the rider's phone only.
create or replace function public.contact_for_task(p_task uuid) returns table (phone text, upi_uri text)
language sql stable security definer set search_path = public, extensions as $$
  select pp.phone, case when t.requester_id = public.me() then pp.upi_uri end from public.tasks t
  join public.profile_private pp on pp.profile_id = case when t.requester_id = public.me() then t.driver_id else t.requester_id end
  where t.id = p_task and t.driver_id is not null and public.me() in (t.requester_id, t.driver_id)
    and (t.status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS') or (t.status = 'COMPLETED' and t.status_at > now() - interval '24 hours'))
$$;

-- ---------- reviews ----------
-- Only from someone who completed a task with, or received an order from, that listing, and never of your own listing.
-- A ride is reviewed once it is PAID (a delivery task never is: its order is DELIVERED) and ran at least min_trip_seconds
-- (IN_PROGRESS to COMPLETED); an order once it is DELIVERED and ran at least that long (ACCEPTED to DELIVERED). Rows from before
-- hardening_dispatch.sql carry no timestamps and are not held to the minimum. At most 3 reviews per reviewer per 24 hours.
create or replace function public.review(p_listing uuid, p_task uuid, p_order uuid, p_vote int, p_comment text, p_reason text default null) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare l listings; ok boolean := false; t tasks; o orders; min_s double precision := public.dispatch_cfg('min_trip_seconds', 60)::double precision;
begin
  if p_vote not in (1, -1) then raise exception 'choose recommend or not recommend'; end if;
  select * into l from listings where id = p_listing;
  if p_task is not null then
    select * into t from tasks x where x.id = p_task and x.requester_id = me() and x.status in ('COMPLETED', 'PAID') and l.kind = 'DRIVER' and l.owner_id = x.driver_id;
    ok := found;
  elsif p_order is not null then
    select * into o from orders x where x.id = p_order and x.buyer_id = me() and x.status = 'DELIVERED' and x.listing_id = p_listing;
    ok := found;
  end if;
  if not ok then raise exception 'you can review after a completed trip or order'; end if;
  if l.owner_id = me() or listing_role(p_listing) is not null then raise exception 'you cannot review your own listing'; end if;
  if p_vote < 0 and coalesce(p_reason, '') not in ('LATE', 'QUALITY', 'PRICE', 'BEHAVIOUR', 'SAFETY', 'OTHER') then raise exception 'pick what went wrong'; end if;
  if p_task is not null and exists (select 1 from reviews r where r.author_id = me() and r.task_id = p_task) then raise exception 'you already reviewed this trip'; end if;
  if p_task is null and exists (select 1 from reviews r where r.author_id = me() and r.order_id = p_order) then raise exception 'you already reviewed this order'; end if;
  if p_task is not null then
    if t.type = 'RIDE' and t.status <> 'PAID' then raise exception 'mark the trip as paid, then review it'; end if;
    if t.started_at is not null and t.completed_at is not null and extract(epoch from t.completed_at - t.started_at) < min_s then raise exception 'that trip was too short to review'; end if;
  else
    if o.accepted_at is not null and o.delivered_at is not null and extract(epoch from o.delivered_at - o.accepted_at) < min_s then raise exception 'that order was too quick to review'; end if;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('review:' || me()::text, 0));
  if (select count(*) from reviews r where r.author_id = me() and r.created_at > now() - interval '24 hours') >= 3 then raise exception 'you can post 3 reviews a day; try again tomorrow'; end if;
  -- trust_up / trust_down follow from recount_listing_trust (trust_phase0.sql); no hand-made increment here.
  insert into reviews (listing_id, author_id, task_id, order_id, vote, comment, reason)
  values (p_listing, me(), p_task, p_order, p_vote, left(btrim(coalesce(p_comment, '')), 500), case when p_vote < 0 then p_reason end);
end $$;

-- Vehicle owner's dashboard: per vehicle, last 30 days.
create or replace view public.vehicle_stats with (security_invoker = true) as
  select v.id as vehicle_id, v.plate, v.model, v.kind,
         count(*) filter (where e.event = 'ACCEPTED')  as accepted,
         count(*) filter (where e.event in ('REJECTED', 'MISSED')) as rejected,
         count(*) filter (where e.event = 'COMPLETED') as completed,
         coalesce(sum(e.km) filter (where e.event = 'COMPLETED'), 0)   as km,
         coalesce(sum(e.fare) filter (where e.event = 'COMPLETED'), 0) as earnings
  from public.vehicles v left join public.task_events e on e.vehicle_id = v.id and e.at > now() - interval '30 days'
  group by v.id;

-- =====================================================================
-- Social: settings, blocking, messaging, files, feed, moments, suggestions
-- =====================================================================

-- Per-person settings. Privacy fields are enforced by the database; the rest the app reads.
create table if not exists public.user_settings (
  profile_id        uuid primary key references public.profiles on delete cascade,
  who_can_message   text not null default 'SYNCED'   check (who_can_message in ('EVERYONE', 'SYNCED', 'NOBODY')),
  who_can_sync      text not null default 'EVERYONE' check (who_can_sync in ('EVERYONE', 'NOBODY')),
  moments_audience  text not null default 'SYNCED'   check (moments_audience in ('SYNCED', 'LOCAL', 'CLOSE')),
  read_receipts     boolean not null default true,    -- off: others don't see "seen", and you don't see theirs
  show_online       boolean not null default true,
  discoverable      boolean not null default true,    -- appear in people suggestions
  notify            jsonb not null default '{"messages": true, "sync_requests": true, "moments": true, "comments": true, "orders": true, "tasks": true, "offers": false}',
  quiet_hours       jsonb,                            -- {"from": "22:00", "to": "07:00"}
  app               jsonb not null default '{}',      -- theme, text size, language, data saver, media auto-download...
  updated_at        timestamptz not null default now()
);
create or replace function public.settings_of(p uuid) returns public.user_settings language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select s from user_settings s where s.profile_id = p),
                  jsonb_populate_record(null::user_settings, jsonb_build_object(
                    'profile_id', p, 'who_can_message', 'SYNCED', 'who_can_sync', 'EVERYONE', 'moments_audience', 'SYNCED',
                    'read_receipts', true, 'show_online', true, 'discoverable', true, 'notify', '{}'::jsonb, 'quiet_hours', null,
                    'app', '{}'::jsonb, 'updated_at', now(), 'sync_auto_accept', false, 'personalise', true)))
$$;

-- Close friends list for moments shared with "CLOSE".
create table if not exists public.close_friends (
  profile_id uuid not null references public.profiles on delete cascade,
  friend_id  uuid not null references public.profiles on delete cascade,
  primary key (profile_id, friend_id)
);

create table if not exists public.blocks (
  blocker_id uuid not null references public.profiles on delete cascade,
  blocked_id uuid not null references public.profiles on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id)
);
-- Whether two people blocked each other. Security definer (policies need to read blocks the caller cannot), but a caller can only ask
-- about themselves (audit P5), so it never tells anyone whether two other people blocked each other. Every caller in the schema passes me() as one side.
create or replace function public.blocked_between(a uuid, b uuid) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select coalesce(public.me() in (a, b), false)
     and exists (select 1 from blocks where (blocker_id = a and blocked_id = b) or (blocker_id = b and blocked_id = a))
$$;
create or replace function public.synced(a uuid, b uuid) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select exists (select 1 from syncs where status = 'ACCEPTED' and ((requester_id = a and addressee_id = b) or (requester_id = b and addressee_id = a)))
$$;

-- ---------- messaging ----------

create table if not exists public.conversations (
  id              uuid primary key default public.uuid_v7(),
  kind            text not null default 'DIRECT' check (kind in ('DIRECT', 'GROUP', 'LISTING')),
  title           text,                                 -- groups
  listing_id      uuid references public.listings on delete cascade,  -- customer <-> business/pro inbox
  direct_key      text unique,                          -- sorted pair of profile ids, so a DM is never duplicated
  created_by      uuid not null references public.profiles,
  last_message_at timestamptz not null default now(),
  created_at      timestamptz not null default now()
);
create table if not exists public.conversation_members (
  conversation_id uuid not null references public.conversations on delete cascade,
  profile_id      uuid not null references public.profiles on delete cascade,
  role            text not null default 'MEMBER' check (role in ('MEMBER', 'ADMIN')),
  last_read_at    timestamptz not null default 'epoch',
  muted_until     timestamptz,
  archived        boolean not null default false,
  last_delivered_at timestamptz not null default 'epoch',  -- how far this person's phone has fetched (the second tick)
  primary key (conversation_id, profile_id)
);
-- Databases from before delivery receipts: add the column, and count everything already read as delivered.
alter table public.conversation_members add column if not exists last_delivered_at timestamptz not null default 'epoch';
update public.conversation_members set last_delivered_at = last_read_at where last_delivered_at < last_read_at;
create index if not exists conv_members_profile_idx on public.conversation_members (profile_id);
create table if not exists public.messages (
  id              uuid primary key default public.uuid_v7(),
  conversation_id uuid not null references public.conversations on delete cascade,
  sender_id       uuid not null references public.profiles,
  body            text not null default '',
  attachment      jsonb,                                -- {"path","name","mime","size","width","height"} in the "chat" bucket
  reply_to        uuid references public.messages,
  moment_id       uuid,                                 -- a reply to someone's moment
  created_at      timestamptz not null default now(),
  edited_at       timestamptz,
  deleted_at      timestamptz,
  check (deleted_at is not null or length(body) > 0 or attachment is not null)
);
create index if not exists messages_conv_idx on public.messages (conversation_id, created_at desc);

create or replace function public.is_member(c uuid) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select exists (select 1 from conversation_members where conversation_id = c and profile_id = public.me())
$$;

create or replace function public.create_group(p_title text, p_members uuid[]) returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare c uuid; m uuid;
begin
  insert into conversations (kind, title, created_by) values ('GROUP', p_title, me()) returning id into c;
  insert into conversation_members (conversation_id, profile_id, role) values (c, me(), 'ADMIN');
  foreach m in array coalesce(p_members, '{}') loop
    if m <> me() and synced(me(), m) and not blocked_between(me(), m) then insert into conversation_members values (c, m) on conflict do nothing; end if;
  end loop;
  return c;
end $$;

create or replace function public.touch_conversation() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  update conversations set last_message_at = new.created_at where id = new.conversation_id;
  update conversation_members set last_read_at = new.created_at, last_delivered_at = greatest(last_delivered_at, new.created_at)
    where conversation_id = new.conversation_id and profile_id = new.sender_id;
  return new;
end $$;
drop trigger if exists message_touch on public.messages;
create trigger message_touch after insert on public.messages for each row execute function public.touch_conversation();

-- Senders can edit their text or delete ("This message was deleted"); nothing else about a message changes.
create or replace function public.guard_message() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  -- A sent card (social_wave.sql) is fixed like the sender and the time: it can't be swapped for another.
  if current_user = 'authenticated' and (new.sender_id <> old.sender_id or new.conversation_id <> old.conversation_id or new.created_at <> old.created_at
                                         or to_jsonb(new) -> 'card' is distinct from to_jsonb(old) -> 'card') then raise exception 'not allowed'; end if;
  if old.deleted_at is not null then new.deleted_at := old.deleted_at; new.body := ''; new.attachment := null; new.edited_at := old.edited_at; new := jsonb_populate_record(new, '{"card": null}'); return new; end if;
  if new.deleted_at is not null then new.body := ''; new.attachment := null; new.edited_at := old.edited_at; new := jsonb_populate_record(new, '{"card": null}'); return new; end if;
  -- Under a card the text is the fallback older builds and push previews show: it can't be rewritten after sending.
  if current_user = 'authenticated' and to_jsonb(old) ->> 'card' is not null and new.body is distinct from old.body then raise exception 'not allowed'; end if;
  if new.body is distinct from old.body then new.edited_at := now(); end if;
  return new;
end $$;
drop trigger if exists message_guard on public.messages;
create trigger message_guard before update on public.messages for each row execute function public.guard_message();

-- Receipts. A message is sent when it is stored, delivered when the other person's phone has fetched it (the app calls
-- mark_chats_delivered when it loads the inbox or a chat push arrives), and read when they open the chat (mark_read). Reading also
-- delivers. Delivered is always shown; read only when both people have read receipts on (Settings > Privacy), as before.
create or replace function public.mark_read(p_conv uuid) returns void language sql security definer set search_path = public, extensions as $$
  update conversation_members set last_read_at = now(), last_delivered_at = now() where conversation_id = p_conv and profile_id = me()
$$;
create or replace function public.mark_chats_delivered() returns void language sql security definer set search_path = public, extensions as $$
  update conversation_members m set last_delivered_at = now() from conversations c
  where m.profile_id = me() and c.id = m.conversation_id and m.last_delivered_at < c.last_message_at
$$;
create or replace function public.seen_up_to(p_conv uuid) returns timestamptz language sql stable security definer set search_path = public, extensions as $$
  select case when (select read_receipts from settings_of(me())) then
    (select min(o.last_read_at) from conversation_members o where o.conversation_id = p_conv and o.profile_id <> me() and (select read_receipts from settings_of(o.profile_id)))
  end where is_member(p_conv)
$$;
-- Both ticks for the chat screen: my messages up to delivered_up_to reached everyone else, up to seen_up_to were read (null when
-- receipts are off on my side, or nobody else shares them). Nothing for someone who isn't in the chat.
create or replace function public.chat_receipts(p_conv uuid) returns table (delivered_up_to timestamptz, seen_up_to timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  select (select min(o.last_delivered_at) from conversation_members o where o.conversation_id = p_conv and o.profile_id <> me()),
         public.seen_up_to(p_conv)
  where is_member(p_conv)
$$;
-- Message info: who in the chat has my message. Only the sender asks; read is null for a person when either side has receipts off.
create or replace function public.message_receipts(p_msg uuid) returns table (profile_id uuid, delivered boolean, read boolean)
language sql stable security definer set search_path = public, extensions as $$
  select o.profile_id, o.last_delivered_at >= m.created_at,
         case when (select read_receipts from settings_of(me())) and (select read_receipts from settings_of(o.profile_id)) then o.last_read_at >= m.created_at end
  from messages m join conversation_members o on o.conversation_id = m.conversation_id and o.profile_id <> m.sender_id
  where m.id = p_msg and m.sender_id = me() and m.deleted_at is null
  order by 3 desc nulls last, 2 desc, o.profile_id
$$;
revoke execute on function public.mark_chats_delivered(), public.chat_receipts(uuid), public.message_receipts(uuid) from public, anon;
grant execute on function public.mark_chats_delivered(), public.chat_receipts(uuid), public.message_receipts(uuid) to authenticated, service_role;

-- ---------- feed ----------

create table if not exists public.posts (
  id          uuid primary key default public.uuid_v7(),
  author_id   uuid not null references public.profiles on delete cascade,
  listing_id  uuid references public.listings on delete cascade,     -- posted as a business / pro profile
  body        text not null default '',
  media       jsonb not null default '[]',                          -- [{"path","mime","width","height"}] in the "posts" bucket
  visibility  text not null default 'LOCAL' check (visibility in ('PUBLIC', 'LOCAL', 'SYNCED')),
  location    geography(point, 4326),
  area        text not null default '',
  up          int not null default 0,
  down        int not null default 0,
  comments    int not null default 0,
  created_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  check (length(body) > 0 or media <> '[]'::jsonb)
);
create index if not exists posts_created_idx on public.posts (created_at desc);
create index if not exists posts_location_idx on public.posts using gist (location);
create table if not exists public.post_votes (
  post_id    uuid not null references public.posts on delete cascade,
  profile_id uuid not null references public.profiles on delete cascade,
  vote       smallint not null check (vote in (-1, 1)),
  primary key (post_id, profile_id)
);
create table if not exists public.post_comments (
  id         uuid primary key default public.uuid_v7(),
  post_id    uuid not null references public.posts on delete cascade,
  author_id  uuid not null references public.profiles on delete cascade,
  body       text not null check (length(body) > 0),
  created_at timestamptz not null default now()
);
-- Who may see a post: what feed() and the posts and storage policies all ask. A post made as a listing is only seen while that listing
-- is LIVE, or by its team.
create or replace function public.can_see_post(p public.posts) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select p.deleted_at is null and not blocked_between(me(), p.author_id)
         and (p.listing_id is null or exists (select 1 from listings l where l.id = p.listing_id and (l.status = 'LIVE' or listing_role(l.id) is not null)))
         and (p.author_id = me() or p.visibility in ('PUBLIC', 'LOCAL') or (p.visibility = 'SYNCED' and synced(me(), p.author_id))
              -- a store's posts reach the people who synced with the store (product_feedback.sql)
              or (p.listing_id is not null and exists (select 1 from listing_syncs s where s.profile_id = me() and s.listing_id = p.listing_id)))
         and (p.author_id = me() or (p.listing_id is not null and listing_role(p.listing_id) is not null)
              or not (is_screened('POST', p.id) or is_screened('LISTING', p.listing_id) or is_screened('LISTING', p.place_listing)))
$$;
-- Counters kept by the database, so they can't be forged.
create or replace function public.post_counts() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare pid uuid := coalesce(new.post_id, old.post_id);
begin
  update posts set up = (select count(*) from post_votes where post_id = pid and vote = 1 and not is_minor(profile_id)),
                   down = (select count(*) from post_votes where post_id = pid and vote = -1 and not is_minor(profile_id)),
                   comments = (select count(*) from post_comments where post_id = pid) where id = pid;
  return null;
end $$;
drop trigger if exists post_votes_count on public.post_votes;
create trigger post_votes_count after insert or update or delete on public.post_votes for each row execute function public.post_counts();
drop trigger if exists post_comments_count on public.post_comments;
create trigger post_comments_count after insert or delete on public.post_comments for each row execute function public.post_counts();

-- ---------- moments (24-hour stories) ----------

create table if not exists public.moments (
  id          uuid primary key default public.uuid_v7(),
  author_id   uuid not null references public.profiles on delete cascade,
  listing_id  uuid references public.listings on delete cascade,     -- a shop or pro can post moments too
  media_path  text not null,                                        -- in the "moments" bucket
  media_type  text not null default 'IMAGE' check (media_type in ('IMAGE', 'VIDEO')),
  caption     text not null default '',
  audience    text not null default 'SYNCED' check (audience in ('SYNCED', 'LOCAL', 'CLOSE')),
  location    geography(point, 4326),
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null default now() + interval '24 hours'
);
create index if not exists moments_live_idx on public.moments (expires_at);
create table if not exists public.moment_views (
  moment_id  uuid not null references public.moments on delete cascade,
  viewer_id  uuid not null references public.profiles on delete cascade,
  reaction   text,                                                  -- an emoji, optional
  viewed_at  timestamptz not null default now(),
  primary key (moment_id, viewer_id)
);
-- People whose moments I've chosen to hide from my tray.
create table if not exists public.moment_mutes (
  profile_id uuid not null references public.profiles on delete cascade,
  muted_id   uuid not null references public.profiles on delete cascade,
  primary key (profile_id, muted_id)
);
create or replace function public.can_see_moment(m public.moments, lat double precision default null, lng double precision default null) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select m.expires_at > now() and not blocked_between(me(), m.author_id) and (
    m.author_id = me()
    or (m.audience = 'SYNCED' and synced(me(), m.author_id))
    or (m.audience = 'CLOSE' and exists (select 1 from close_friends c where c.profile_id = m.author_id and c.friend_id = me()))
    or (m.audience = 'LOCAL' and (synced(me(), m.author_id)
        or (lat is not null and m.location is not null and st_dwithin(m.location, geo(lat, lng), 5000))
        or exists (select 1 from moment_access a where a.viewer_id = me() and a.moment_id = m.id))))
    and (m.author_id = me() or not (is_screened('MOMENT', m.id) or is_screened('LISTING', m.listing_id)))
    -- A Moment made from a post (social_wave.sql) goes when the post stops being public or visible to this viewer.
    and (to_jsonb(m) ->> 'post_id' is null or exists (select 1 from posts p where p.id = (to_jsonb(m) ->> 'post_id')::uuid and p.visibility = 'PUBLIC' and can_see_post(p)))
$$;

-- The row of circles at the top of the feed: me first, then people with unseen moments, newest first.
create or replace function public.moments_tray(lat double precision, lng double precision)
returns table (author_id uuid, author_name text, author_code text, listing_title text, moments int, unseen int, latest_at timestamptz, is_me boolean)
language sql stable security definer set search_path = public, extensions as $$
  select m.author_id, a.name, a.short_code, max(l.title), count(*)::int,
         count(*) filter (where not exists (select 1 from moment_views v where v.moment_id = m.id and v.viewer_id = me()) and m.author_id <> me())::int,
         max(m.created_at), m.author_id = me()
  from moments m join profiles a on a.id = m.author_id left join listings l on l.id = m.listing_id
  where can_see_moment(m, lat, lng) and not exists (select 1 from moment_mutes x where x.profile_id = me() and x.muted_id = m.author_id)
  group by m.author_id, a.name, a.short_code
  order by (m.author_id = me()) desc, (count(*) filter (where not exists (select 1 from moment_views v where v.moment_id = m.id and v.viewer_id = me())) > 0) desc, max(m.created_at) desc
$$;
create or replace function public.moments_of(p_author uuid, lat double precision, lng double precision) returns setof public.moments
language sql stable security definer set search_path = public, extensions as $$
  select m.* from moments m where m.author_id = p_author and can_see_moment(m, lat, lng) order by m.created_at
$$;
-- Author sees who viewed (and reacted).
create or replace function public.moment_viewers(p_moment uuid) returns table (viewer_id uuid, name text, reaction text, viewed_at timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  select v.viewer_id, p.name, v.reaction, v.viewed_at from moment_views v join profiles p on p.id = v.viewer_id join moments m on m.id = v.moment_id
  where v.moment_id = p_moment and m.author_id = me() order by v.viewed_at desc
$$;
-- Reply to a moment: lands in a direct chat with the author (adults on visible LOCAL/CLOSE/SYNCED moments even with SYNCED message setting; respects NOBODY and minors).
create or replace function public.reply_to_moment(p_moment uuid, p_body text) returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := me();
  m moments;
  c uuid;
  k text;
  wcm text;
  clean_body text := btrim(coalesce(p_body, ''));
begin
  if my is null then raise exception 'sign in first'; end if;
  if length(clean_body) = 0 then raise exception 'write a message first'; end if;
  if length(clean_body) > 1000 then raise exception 'message is too long (1000 characters at most)'; end if;

  select * into m from moments where id = p_moment;
  if not found or m.author_id = my or blocked_between(my, m.author_id) or not can_see_moment(m, null, null) then
    raise exception 'not available';
  end if;

  k := least(my::text, m.author_id::text) || ':' || greatest(my::text, m.author_id::text);
  select id into c from conversations where direct_key = k;
  if c is null then
    select who_can_message into wcm from public.settings_of(m.author_id);
    if wcm = 'NOBODY' then
      raise exception 'this person is not accepting messages';
    end if;
    if not synced(my, m.author_id) and (is_minor(my) or is_minor(m.author_id)) then
      raise exception 'this person only takes messages from people they have synced with';
    end if;
    insert into conversations (kind, direct_key, created_by)
    values ('DIRECT', k, my)
    on conflict (direct_key) do nothing
    returning id into c;
    if c is null then
      select id into c from conversations where direct_key = k;
    end if;
  end if;

  insert into conversation_members (conversation_id, profile_id)
  values (c, my), (c, m.author_id)
  on conflict do nothing;

  insert into messages (conversation_id, sender_id, body, moment_id)
  values (c, my, clean_body, p_moment);

  return c;
end $$;
-- Hourly cleanup of expired moments (schedule with pg_cron; media files are removed by the storage cleanup job).
create or replace function public.expire_moments() returns int language sql security definer set search_path = public, extensions as $$
  with x as (delete from moments where expires_at < now() - interval '1 hour' returning 1) select count(*)::int from x
$$;

-- ---------- suggestions ("For you") ----------

-- ---------- row-level security for the social tables ----------

alter table public.user_settings enable row level security;
alter table public.close_friends enable row level security;
alter table public.blocks enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_members enable row level security;
alter table public.messages enable row level security;
alter table public.posts enable row level security;
alter table public.post_votes enable row level security;
alter table public.post_comments enable row level security;
alter table public.moments enable row level security;
alter table public.moment_views enable row level security;
alter table public.moment_mutes enable row level security;

create policy settings_self on public.user_settings for all to authenticated using (profile_id = public.me()) with check (profile_id = public.me());
create policy close_self on public.close_friends for all to authenticated using (profile_id = public.me()) with check (profile_id = public.me());
create policy blocks_self on public.blocks for all to authenticated using (blocker_id = public.me()) with check (blocker_id = public.me());
-- Blocking also ends any sync.
create or replace function public.on_block() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin delete from syncs where (requester_id = new.blocker_id and addressee_id = new.blocked_id) or (requester_id = new.blocked_id and addressee_id = new.blocker_id); return new; end $$;
drop trigger if exists block_unsync on public.blocks;
create trigger block_unsync after insert on public.blocks for each row execute function public.on_block();

create policy conv_read on public.conversations for select to authenticated using (public.is_member(id));
create policy conv_rename on public.conversations for update to authenticated
  using (kind = 'GROUP' and exists (select 1 from public.conversation_members cm where cm.conversation_id = id and cm.profile_id = public.me() and cm.role = 'ADMIN'))
  with check (kind = 'GROUP');
create policy cm_read on public.conversation_members for select to authenticated using (public.is_member(conversation_id));
create policy cm_self on public.conversation_members for update to authenticated using (profile_id = public.me()) with check (profile_id = public.me());
create policy cm_leave on public.conversation_members for delete to authenticated using (profile_id = public.me());
create policy msg_read on public.messages for select to authenticated using (public.is_member(conversation_id));
create policy msg_send on public.messages for insert to authenticated with check (
  sender_id = public.me() and public.is_member(conversation_id)
  and not exists (select 1 from public.conversations c join public.conversation_members o on o.conversation_id = c.id
                  where c.id = messages.conversation_id and c.kind = 'DIRECT' and o.profile_id <> public.me() and public.blocked_between(public.me(), o.profile_id)));
create policy msg_edit on public.messages for update to authenticated using (sender_id = public.me()) with check (sender_id = public.me());

create policy posts_read on public.posts for select to authenticated using (public.can_see_post(posts));
create policy posts_write on public.posts for insert to authenticated
  with check (author_id = public.me() and up = 0 and down = 0 and comments = 0 and (listing_id is null or public.can_manage_listing(listing_id)));
create policy posts_edit on public.posts for update to authenticated using (author_id = public.me()) with check (author_id = public.me());
create policy posts_delete on public.posts for delete to authenticated using (author_id = public.me() or (listing_id is not null and public.can_manage_listing(listing_id)));
create policy votes_self on public.post_votes for all to authenticated using (profile_id = public.me()) with check (profile_id = public.me());
create policy comments_read on public.post_comments for select to authenticated using (exists (select 1 from public.posts p where p.id = post_id));
create policy comments_write on public.post_comments for insert to authenticated with check (author_id = public.me() and exists (select 1 from public.posts p where p.id = post_id));
create policy comments_delete on public.post_comments for delete to authenticated
  using (author_id = public.me() or exists (select 1 from public.posts p where p.id = post_id and p.author_id = public.me()));

create policy moments_read on public.moments for select to authenticated using (public.can_see_moment(moments, null, null));
create policy moments_write on public.moments for insert to authenticated with check (author_id = public.me() and (listing_id is null or public.can_manage_listing(listing_id)) and expires_at <= now() + interval '24 hours 1 minute');
create policy moments_delete on public.moments for delete to authenticated using (author_id = public.me());
create policy mviews_read on public.moment_views for select to authenticated using (viewer_id = public.me());
create policy mutes_self on public.moment_mutes for all to authenticated using (profile_id = public.me()) with check (profile_id = public.me());

-- ---------- file storage (Supabase Storage) ----------
-- Buckets: avatars and listing-media are public (profile and product photos); chat, moments, posts and docs are private.
-- Paths: chat/<conversation_id>/<file>, moments/<profile_id>/<file>, posts/<profile_id>/<file>, docs/<profile_id>/<file>,
--        listing-media/<listing_id>/<file>, avatars/<profile_id>/<file>.
do $$ begin
  if exists (select 1 from information_schema.schemata where schema_name = 'storage') then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
      ('avatars', 'avatars', true, 5242880, array['image/jpeg', 'image/png', 'image/webp']),
      ('listing-media', 'listing-media', true, 5242880, array['image/jpeg', 'image/png', 'image/webp']),
      ('posts', 'posts', false, 15728640, array['image/jpeg', 'image/png', 'image/webp', 'video/mp4']),
      ('moments', 'moments', false, 31457280, array['image/jpeg', 'image/png', 'image/webp', 'video/mp4']),
      ('chat', 'chat', false, 26214400, null),
      ('docs', 'docs', false, 10485760, array['image/jpeg', 'image/png', 'application/pdf'])
    on conflict (id) do nothing;

    drop policy if exists bucks_public_read on storage.objects;
    drop policy if exists bucks_own_folder on storage.objects;
    drop policy if exists bucks_listing_media on storage.objects;
    drop policy if exists bucks_chat on storage.objects;
    drop policy if exists bucks_moments_read on storage.objects;
    drop policy if exists bucks_posts_read on storage.objects;
    create policy bucks_public_read on storage.objects for select to authenticated using (bucket_id in ('avatars', 'listing-media'));
    -- Your own folder in avatars, posts, moments, docs.
    create policy bucks_own_folder on storage.objects for all to authenticated
      using (bucket_id in ('avatars', 'posts', 'moments', 'docs') and (storage.foldername(name))[1] = public.me()::text)
      with check (bucket_id in ('avatars', 'posts', 'moments', 'docs') and (storage.foldername(name))[1] = public.me()::text);
    create policy bucks_listing_media on storage.objects for all to authenticated
      using (bucket_id = 'listing-media' and public.can_manage_listing(((storage.foldername(name))[1])::uuid))
      with check (bucket_id = 'listing-media' and public.can_manage_listing(((storage.foldername(name))[1])::uuid));
    -- Chat files: any member of the conversation can upload and read.
    create policy bucks_chat on storage.objects for all to authenticated
      using (bucket_id = 'chat' and public.is_member(((storage.foldername(name))[1])::uuid))
      with check (bucket_id = 'chat' and public.is_member(((storage.foldername(name))[1])::uuid));
    -- Moment and post media: readable by whoever can see a live moment / visible post that uses the file.
    create policy bucks_moments_read on storage.objects for select to authenticated
      using (bucket_id = 'moments' and exists (select 1 from public.moments m where m.media_path = name and public.can_see_moment(m, null, null)));
    create policy bucks_posts_read on storage.objects for select to authenticated
      using (bucket_id = 'posts' and exists (select 1 from public.posts p where public.can_see_post(p) and p.media @> jsonb_build_array(jsonb_build_object('path', name))));
  end if;
end $$;

-- ---------- indexes for foreign keys the app filters or joins on ----------
create index if not exists listing_members_profile_idx on public.listing_members (profile_id);
create index if not exists listing_syncs_listing_idx on public.listing_syncs (listing_id);
create index if not exists vehicles_owner_idx on public.vehicles (owner_id);
create index if not exists vehicle_members_profile_idx on public.vehicle_members (profile_id);
create index if not exists invites_invitee_idx on public.invites (invitee_id) where status = 'PENDING';
create index if not exists invites_listing_idx on public.invites (listing_id);
create index if not exists invites_vehicle_idx on public.invites (vehicle_id);
create index if not exists invites_inviter_idx on public.invites (inviter_id);
create index if not exists recommendations_recommender_idx on public.recommendations (recommender_id);
create index if not exists recommend_tokens_listing_idx on public.recommend_tokens (listing_id);
create index if not exists driver_presence_vehicle_idx on public.driver_presence (vehicle_id);
create index if not exists orders_listing_idx on public.orders (listing_id, created_at desc);
create index if not exists orders_buyer_idx on public.orders (buyer_id, created_at desc);
create index if not exists tasks_requester_idx on public.tasks (requester_id);
create index if not exists tasks_driver_idx on public.tasks (driver_id);
create index if not exists tasks_order_idx on public.tasks (order_id);
create index if not exists tasks_vehicle_idx on public.tasks (vehicle_id);
create index if not exists task_events_task_idx on public.task_events (task_id);
create index if not exists task_events_driver_idx on public.task_events (driver_id);
create index if not exists task_events_vehicle_idx on public.task_events (vehicle_id, at desc);
create index if not exists reviews_author_idx on public.reviews (author_id);
create index if not exists reviews_task_idx on public.reviews (task_id);
create index if not exists reviews_order_idx on public.reviews (order_id);
create index if not exists jobs_listing_idx on public.jobs (listing_id);
create index if not exists jobs_created_by_idx on public.jobs (created_by);
create index if not exists applications_applicant_idx on public.applications (applicant_id);
create index if not exists syncs_addressee_idx on public.syncs (addressee_id);
create index if not exists blocks_blocked_idx on public.blocks (blocked_id);
create index if not exists close_friends_friend_idx on public.close_friends (friend_id);
create index if not exists conversations_listing_idx on public.conversations (listing_id);
create index if not exists conversations_created_by_idx on public.conversations (created_by);
create index if not exists messages_sender_idx on public.messages (sender_id);
create index if not exists messages_reply_idx on public.messages (reply_to);
create index if not exists posts_author_idx on public.posts (author_id, created_at desc);
create index if not exists posts_listing_idx on public.posts (listing_id);
create index if not exists post_votes_profile_idx on public.post_votes (profile_id);
create index if not exists post_comments_post_idx on public.post_comments (post_id, created_at);
create index if not exists post_comments_author_idx on public.post_comments (author_id);
create index if not exists moments_author_idx on public.moments (author_id, created_at);
create index if not exists moments_listing_idx on public.moments (listing_id);
create index if not exists moment_views_viewer_idx on public.moment_views (viewer_id);
create index if not exists moment_mutes_muted_idx on public.moment_mutes (muted_id);

-- Cleanup jobs (pg_cron is available on Supabase; skipped where it isn't installed).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('bucks-expire-orders', '* * * * *', 'select public.expire_orders()');
    perform cron.schedule('bucks-expire-moments', '17 * * * *', 'select public.expire_moments()');
  end if;
end $$;

-- Supabase Realtime: stream changes on these tables to the app (row-level security still applies).
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin alter publication supabase_realtime add table public.tasks, public.orders, public.driver_presence, public.invites, public.messages, public.conversation_members, public.moments, public.syncs; exception when duplicate_object then null; end;
  end if;
end $$;

grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant execute on all functions in schema public to authenticated;
revoke all on public.recommend_tokens from authenticated;
-- Signed-out callers get nothing: every Bucks function needs a signed-in person.
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
-- Internal helpers and cron jobs are only ever called from inside other functions, never by the app.
revoke execute on function public.synced(uuid, uuid), public.settings_of(uuid), public.expire_orders(), public.expire_moments() from authenticated, anon, public;
-- Trigger bodies and guards run only as triggers; nobody calls them through the API.
revoke execute on function public.listing_add_owner(), public.vehicle_add_owner(), public.touch_conversation(), public.post_counts(), public.on_block(),
  public.guard_profile(), public.guard_listing(), public.guard_vehicle(), public.guard_message() from authenticated, anon, public;
