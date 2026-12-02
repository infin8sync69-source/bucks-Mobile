-- Phase 2 of the glass redesign: vehicles, owner-set pricing, offers, Send/freight and the fleet dashboard
-- (docs/design/GLASS_REDESIGN_HANDOFF.md §1.6, §6, §6d; docs/backend/PHASE_2.md).
--
--   1. Vehicle kinds beyond BIKE / AUTO / CAB: CARGO_BIKE, MINI_TRUCK, PICKUP, TRUCK, TRAILER, TRACTOR, TOW_TRUCK, CRANE (crane / JCB),
--      AMBULANCE, BUS, SUV_VAN, OTHER. Each vehicle says what it is used for (uses: PEOPLE, GOODS, RENT, EQUIPMENT), and may give seats,
--      capacity_kg and a body description. The checks are exactly today's: a new vehicle is PENDING until staff approve its documents
--      (ACTIVE); changing its kind, plate or documents sends it back to PENDING (guard_vehicle); only an ACTIVE vehicle gets offers or
--      jobs. Only adults may add a vehicle (guardian_gate.sql).
--   2. Service areas (vehicle_areas): a centre and radius, scope CITY (pick-up and drop inside), INTERCITY (pick-up inside, drop in the same
--      country) or CROSS_BORDER (pick-up inside, drop in one of the listed countries), and the area's time zone (for night rates).
--   3. Owner-set pricing (vehicle_rates): per vehicle, per use, and per area or as the vehicle's default: base + per km (people, goods), or
--      base + per hour / per day (rent out, equipment hire); optional minimum fare, waiting per minute, night %, empty-return % and
--      "tolls paid by the customer". Every rate carries a currency (INR by default).
--   4. Bookings and offers: a customer describes the job (create_booking); booking_offers prices it with every eligible owner's rate card
--      and marks the best match (lowest price, then the owner's trust, then nearness); the customer picks one or the best match
--      (choose_offer); the owner or an admin accepts with a driver or declines (respond_booking); the driver starts and completes it, adding
--      waiting minutes and tolls (complete_booking). Customers pay the owner directly: **no escrow, no Bucks Protect**, Bucks holds nothing.
--   5. Send / freight: the same booking with use GOODS: size, weight, description, up to 6 photos (bucket booking-photos), schedule,
--      loading help and helpers.
--   6. Fleet dashboard reads: fleet_vehicles, fleet_drivers, fleet_jobs, fleet_payouts (what each vehicle and driver earned, from rides,
--      deliveries and bookings; collected by the drivers themselves).
--   Today's instant rides and deliveries (request_ride, tasks, the driver ring) are unchanged and keep the platform fare.
-- Safe to run more than once. Apply after discovery_phase1b.sql (supabase/apply_all.sh does).
set search_path = public, extensions;

insert into public.settings (key, value) values
  ('booking_respond_minutes', 15),   -- an owner has this long to accept an offer the customer picked; then the booking reopens
  ('booking_open_max', 3),           -- open bookings one customer may have at once
  ('booking_ahead_days', 30),        -- how far ahead a booking may be scheduled
  ('booking_night_from', 22), ('booking_night_to', 6)   -- night rate hours, in the area's time zone
on conflict (key) do nothing;

-- ---------- 1. vehicle kinds and what a vehicle is for ----------
create or replace function public.vehicle_kinds() returns text[] language sql immutable set search_path = public, extensions as $$
  select array['BIKE', 'AUTO', 'CAB', 'CARGO_BIKE', 'MINI_TRUCK', 'PICKUP', 'TRUCK', 'TRAILER', 'TRACTOR', 'TOW_TRUCK', 'CRANE',
               'AMBULANCE', 'BUS', 'SUV_VAN', 'OTHER']
$$;
alter table public.vehicles drop constraint if exists vehicles_kind_check;
alter table public.vehicles add constraint vehicles_kind_check check (kind = any (public.vehicle_kinds()));
alter table public.service_rules drop constraint if exists service_rules_vehicle_kind_check;
alter table public.service_rules add constraint service_rules_vehicle_kind_check check (vehicle_kind is null or vehicle_kind = any (public.vehicle_kinds()));

alter table public.vehicles add column if not exists uses text[] not null default '{}';
alter table public.vehicles add column if not exists seats int;
alter table public.vehicles add column if not exists capacity_kg int;
alter table public.vehicles add column if not exists body text not null default '';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'vehicles_profile_ok') then
    alter table public.vehicles add constraint vehicles_profile_ok check (
      uses <@ array['PEOPLE', 'GOODS', 'RENT', 'EQUIPMENT'] and cardinality(uses) <= 4
      and (seats is null or seats between 1 and 100) and (capacity_kg is null or capacity_kg between 1 and 100000) and length(body) <= 120);
  end if;
end $$;

-- What a kind is used for when the owner hasn't said: bikes carry goods (as today), autos and cabs carry people, the rest by their nature.
create or replace function public.vehicle_default_uses(k text) returns text[] language sql immutable set search_path = public, extensions as $$
  select case k when 'BIKE' then array['GOODS'] when 'AUTO' then array['PEOPLE'] when 'CAB' then array['PEOPLE'] when 'SUV_VAN' then array['PEOPLE']
                when 'BUS' then array['PEOPLE'] when 'AMBULANCE' then array['PEOPLE'] when 'CARGO_BIKE' then array['GOODS']
                when 'MINI_TRUCK' then array['GOODS'] when 'PICKUP' then array['GOODS'] when 'TRUCK' then array['GOODS'] when 'TRAILER' then array['GOODS']
                when 'TOW_TRUCK' then array['GOODS'] when 'TRACTOR' then array['EQUIPMENT'] when 'CRANE' then array['EQUIPMENT']
                else array['GOODS'] end
$$;
create or replace function public.vehicle_fill_uses() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if new.uses is null or cardinality(new.uses) = 0 then new.uses := vehicle_default_uses(new.kind); end if;
  new.body := btrim(coalesce(new.body, ''));
  return new;
end $$;
drop trigger if exists vehicle_b_uses on public.vehicles;
create trigger vehicle_b_uses before insert or update on public.vehicles for each row execute function public.vehicle_fill_uses();
update public.vehicles set uses = public.vehicle_default_uses(kind) where cardinality(uses) = 0;

-- The owner sets what the vehicle is for. None of this sends it back for review (kind, plate and documents do, as today).
create or replace function public.set_vehicle_profile(p_vehicle uuid, p_uses text[] default null, p_seats int default null, p_capacity_kg int default null,
                                                      p_body text default null) returns public.vehicles
language plpgsql security definer set search_path = public, extensions as $$
declare v vehicles;
begin
  if vehicle_role(p_vehicle) is distinct from 'OWNER' then raise exception 'only the vehicle''s owner can change this'; end if;
  if p_uses is not null and not (p_uses <@ array['PEOPLE', 'GOODS', 'RENT', 'EQUIPMENT']) then raise exception 'uses are PEOPLE, GOODS, RENT or EQUIPMENT'; end if;
  update vehicles set uses = coalesce((select array_agg(distinct u order by u) from unnest(p_uses) u), uses),
                      seats = coalesce(p_seats, seats), capacity_kg = coalesce(p_capacity_kg, capacity_kg), body = coalesce(left(p_body, 120), body)
   where id = p_vehicle returning * into v;
  return v;
end $$;

-- ---------- 2. service areas ----------
create table if not exists public.vehicle_areas (
  id          uuid primary key default public.uuid_v7(),
  vehicle_id  uuid not null references public.vehicles on delete cascade,
  label       text not null default '' check (length(label) <= 80),
  scope       text not null default 'CITY' check (scope in ('CITY', 'INTERCITY', 'CROSS_BORDER')),
  center      geography(point, 4326) not null,
  radius_m    int not null check (radius_m between 500 and 2000000),
  countries   text[] not null default '{IN}' check (cardinality(countries) between 1 and 30),
  tz          text not null default 'Asia/Kolkata',
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);
create index if not exists vehicle_areas_vehicle on public.vehicle_areas (vehicle_id);
create index if not exists vehicle_areas_center on public.vehicle_areas using gist (center);
alter table public.vehicle_areas enable row level security;
drop policy if exists vehicle_areas_read on public.vehicle_areas;
create policy vehicle_areas_read on public.vehicle_areas for select to authenticated using (public.vehicle_role(vehicle_id) is not null);
revoke all on public.vehicle_areas from public, anon, authenticated;
grant select on public.vehicle_areas to authenticated;

-- Insert (no p_id) or change an area. Owner or admin of the vehicle.
create or replace function public.set_vehicle_area(p_vehicle uuid, p_lat double precision, p_lng double precision, p_radius_m int, p_scope text default 'CITY',
                                                   p_label text default '', p_countries text[] default '{IN}', p_tz text default 'Asia/Kolkata',
                                                   p_active boolean default true, p_id uuid default null) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare rid uuid; sc text := upper(coalesce(p_scope, 'CITY')); cs text[];
begin
  if vehicle_role(p_vehicle) is null then raise exception 'only the vehicle''s owner or an admin can change its areas'; end if;
  if sc not in ('CITY', 'INTERCITY', 'CROSS_BORDER') then raise exception 'scope is CITY, INTERCITY or CROSS_BORDER'; end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then raise exception 'that location is not valid'; end if;
  if p_radius_m is null or p_radius_m not between 500 and 2000000 then raise exception 'the radius must be between 0.5 km and 2,000 km'; end if;
  cs := array(select distinct upper(btrim(c)) from unnest(coalesce(p_countries, '{IN}')) c where upper(btrim(c)) ~ '^[A-Z]{2}$');
  if cardinality(cs) = 0 then raise exception 'name at least one country (two-letter code)'; end if;
  if not exists (select 1 from pg_timezone_names where name = p_tz) then raise exception 'unknown time zone %', p_tz; end if;
  if (select count(*) from vehicle_areas where vehicle_id = p_vehicle and id is distinct from p_id) >= 20 then raise exception 'a vehicle can have at most 20 areas'; end if;
  if p_id is null then
    insert into vehicle_areas (vehicle_id, label, scope, center, radius_m, countries, tz, active)
    values (p_vehicle, left(btrim(coalesce(p_label, '')), 80), sc, geo(p_lat, p_lng), p_radius_m, cs, p_tz, coalesce(p_active, true)) returning id into rid;
  else
    update vehicle_areas set label = left(btrim(coalesce(p_label, '')), 80), scope = sc, center = geo(p_lat, p_lng), radius_m = p_radius_m, countries = cs,
                             tz = p_tz, active = coalesce(p_active, true)
     where id = p_id and vehicle_id = p_vehicle returning id into rid;
    if rid is null then raise exception 'no such area'; end if;
  end if;
  return rid;
end $$;

create or replace function public.delete_vehicle_area(p_area uuid) returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from vehicle_areas a where a.id = p_area and vehicle_role(a.vehicle_id) is not null;
  if not found then raise exception 'no such area'; end if;
end $$;

-- ---------- 3. owner-set pricing ----------
create table if not exists public.vehicle_rates (
  id                uuid primary key default public.uuid_v7(),
  vehicle_id        uuid not null references public.vehicles on delete cascade,
  area_id           uuid references public.vehicle_areas on delete cascade,     -- null: the vehicle's default, for any of its areas
  use               text not null check (use in ('PEOPLE', 'GOODS', 'RENT', 'EQUIPMENT')),
  currency          text not null default 'INR' check (currency ~ '^[A-Z]{3}$'),
  base              numeric(12, 2) not null default 0 check (base >= 0),
  per_km            numeric(12, 2) not null default 0 check (per_km >= 0),
  per_hour          numeric(12, 2) check (per_hour >= 0),
  per_day           numeric(12, 2) check (per_day >= 0),
  min_fare          numeric(12, 2) check (min_fare >= 0),
  wait_per_min      numeric(12, 2) check (wait_per_min >= 0),
  night_pct         int not null default 0 check (night_pct between 0 and 200),
  empty_return_pct  int not null default 0 check (empty_return_pct between 0 and 100),
  tolls_to_customer boolean not null default false,
  active            boolean not null default true,
  updated_at        timestamptz not null default now(),
  check (use in ('PEOPLE', 'GOODS') or per_hour is not null or per_day is not null)
);
create unique index if not exists vehicle_rates_one on public.vehicle_rates (vehicle_id, coalesce(area_id, '00000000-0000-0000-0000-000000000000'::uuid), use);
alter table public.vehicle_rates enable row level security;
drop policy if exists vehicle_rates_read on public.vehicle_rates;
create policy vehicle_rates_read on public.vehicle_rates for select to authenticated using (public.vehicle_role(vehicle_id) is not null);
revoke all on public.vehicle_rates from public, anon, authenticated;
grant select on public.vehicle_rates to authenticated;

-- One rate card row, from a JSON object: {use, area_id?, currency?, base, per_km, per_hour, per_day, min_fare, wait_per_min, night_pct,
-- empty_return_pct, tolls_to_customer, active}. Same vehicle + area + use replaces the earlier row.
create or replace function public.set_vehicle_rate(p_vehicle uuid, p_rate jsonb) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare rid uuid; u text := upper(coalesce(p_rate->>'use', '')); a uuid := nullif(p_rate->>'area_id', '')::uuid;
begin
  if vehicle_role(p_vehicle) is null then raise exception 'only the vehicle''s owner or an admin can set its prices'; end if;
  if u not in ('PEOPLE', 'GOODS', 'RENT', 'EQUIPMENT') then raise exception 'use is PEOPLE, GOODS, RENT or EQUIPMENT'; end if;
  if a is not null and not exists (select 1 from vehicle_areas where id = a and vehicle_id = p_vehicle) then raise exception 'no such area'; end if;
  delete from vehicle_rates where vehicle_id = p_vehicle and area_id is not distinct from a and use = u;
  insert into vehicle_rates (vehicle_id, area_id, use, currency, base, per_km, per_hour, per_day, min_fare, wait_per_min, night_pct, empty_return_pct,
                             tolls_to_customer, active)
  values (p_vehicle, a, u, upper(coalesce(nullif(p_rate->>'currency', ''), 'INR')), coalesce((p_rate->>'base')::numeric, 0), coalesce((p_rate->>'per_km')::numeric, 0),
          (p_rate->>'per_hour')::numeric, (p_rate->>'per_day')::numeric, (p_rate->>'min_fare')::numeric, (p_rate->>'wait_per_min')::numeric,
          coalesce((p_rate->>'night_pct')::int, 0), coalesce((p_rate->>'empty_return_pct')::int, 0),
          coalesce((p_rate->>'tolls_to_customer')::boolean, false), coalesce((p_rate->>'active')::boolean, true))
  returning id into rid;
  return rid;
end $$;

create or replace function public.delete_vehicle_rate(p_rate uuid) returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from vehicle_rates r where r.id = p_rate and vehicle_role(r.vehicle_id) is not null;
  if not found then raise exception 'no such price'; end if;
end $$;

-- The price of one job on one rate card, with its parts. km for PEOPLE and GOODS, hours for RENT and EQUIPMENT; p_at decides night.
--   distance jobs: base + per_km × km, + empty return (per_km × km × empty_return_pct %), × (1 + night_pct %) at night, at least min_fare
--   time jobs:     base + per_day × whole days (24 h or more, when the card has a day rate) or per_hour × hours, at least min_fare
-- Waiting and tolls are added when the job is completed (complete_booking).
create or replace function public.rate_price(r public.vehicle_rates, p_km numeric, p_hours numeric, p_at timestamptz, p_tz text)
returns table (price numeric, parts jsonb) language plpgsql stable set search_path = public, extensions as $$
declare h int; night boolean; dist numeric := 0; ret numeric := 0; t numeric := 0; sub numeric; nf numeric := 0; total numeric;
        nfrom int := coalesce(setting('booking_night_from'), 22)::int; nto int := coalesce(setting('booking_night_to'), 6)::int;
begin
  if r.use in ('PEOPLE', 'GOODS') then
    dist := r.per_km * greatest(coalesce(p_km, 0), 0);
    ret := round(dist * r.empty_return_pct / 100.0, 2);
    sub := r.base + dist + ret;
    h := extract(hour from coalesce(p_at, now()) at time zone coalesce(p_tz, 'Asia/Kolkata'))::int;
    night := case when nfrom > nto then h >= nfrom or h < nto else h >= nfrom and h < nto end;
    if night and r.night_pct > 0 then nf := round(sub * r.night_pct / 100.0, 2); end if;
    total := sub + nf;
  else
    if r.per_day is not null and coalesce(p_hours, 0) >= 24 then t := r.per_day * ceil(p_hours / 24.0);
    elsif r.per_hour is not null then t := r.per_hour * greatest(coalesce(p_hours, 1), 1);
    else t := r.per_day * greatest(ceil(coalesce(p_hours, 24) / 24.0), 1); end if;
    total := r.base + t;
  end if;
  price := round(greatest(total, coalesce(r.min_fare, 0)), 2);
  parts := jsonb_strip_nulls(jsonb_build_object(
    'base', r.base, 'distance', nullif(dist, 0), 'empty_return', nullif(ret, 0), 'night', nullif(nf, 0), 'time', nullif(t, 0),
    'min_fare_applied', (coalesce(r.min_fare, 0) > total), 'wait_per_min', r.wait_per_min, 'tolls', case when r.tolls_to_customer then 'CUSTOMER' else 'INCLUDED' end));
  return next;
end $$;

-- The owner's preview of one of their prices.
create or replace function public.preview_rate(p_rate uuid, p_km numeric default 10, p_hours numeric default 1, p_at timestamptz default now())
returns table (currency text, price numeric, parts jsonb) language sql stable security definer set search_path = public, extensions as $$
  select r.currency, q.price, q.parts
  from vehicle_rates r left join vehicle_areas a on a.id = r.area_id
  cross join lateral rate_price(r, p_km, p_hours, p_at, coalesce(a.tz, 'Asia/Kolkata')) q
  where r.id = p_rate and vehicle_role(r.vehicle_id) is not null
$$;

-- ---------- 4. bookings ----------
create table if not exists public.bookings (
  id             uuid primary key default public.uuid_v7(),
  customer_id    uuid not null references public.profiles on delete cascade,
  use            text not null check (use in ('PEOPLE', 'GOODS', 'RENT', 'EQUIPMENT')),
  kinds          text[],                                          -- vehicle kinds the customer accepts; null = any that fits
  pickup         geography(point, 4326) not null,
  pickup_label   text not null default '' check (length(pickup_label) <= 120),
  pickup_country text not null default 'IN' check (pickup_country ~ '^[A-Z]{2}$'),
  drop_at        geography(point, 4326),
  drop_label     text not null default '' check (length(drop_label) <= 120),
  drop_country   text check (drop_country ~ '^[A-Z]{2}$'),
  km             numeric not null default 0,
  hours          numeric,
  scheduled_at   timestamptz,                                     -- null: as soon as possible
  passengers     int check (passengers between 1 and 100),
  goods          jsonb not null default '{}',                     -- {size: S|M|L|XL, weight_kg, description}
  photos         text[] not null default '{}' check (cardinality(photos) <= 6),
  loading_help   boolean not null default false,
  helpers        int not null default 0 check (helpers between 0 and 10),
  notes          text not null default '' check (length(notes) <= 500),
  currency       text not null default 'INR' check (currency ~ '^[A-Z]{3}$'),
  status         text not null default 'OPEN' check (status in ('OPEN', 'OFFERED', 'BOOKED', 'IN_PROGRESS', 'COMPLETED', 'CANCELLED', 'EXPIRED')),
  vehicle_id     uuid references public.vehicles on delete set null,
  owner_id       uuid references public.profiles,
  driver_id      uuid references public.profiles,
  rate_id        uuid references public.vehicle_rates on delete set null,
  price          numeric(12, 2),
  price_parts    jsonb,
  respond_by     timestamptz,
  declined       uuid[] not null default '{}',                   -- vehicles that said no; never offered again for this booking
  wait_min       int not null default 0,
  tolls          numeric(12, 2) not null default 0,
  final_price    numeric(12, 2),
  cancelled_by   text check (cancelled_by in ('CUSTOMER', 'OWNER')),
  expires_at     timestamptz not null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create index if not exists bookings_customer on public.bookings (customer_id, created_at desc);
create index if not exists bookings_vehicle on public.bookings (vehicle_id, created_at desc) where vehicle_id is not null;
create index if not exists bookings_open on public.bookings (status, expires_at) where status in ('OPEN', 'OFFERED');
alter table public.bookings enable row level security;
drop policy if exists bookings_read on public.bookings;
create policy bookings_read on public.bookings for select to authenticated
  using (customer_id = public.me() or driver_id = public.me() or (vehicle_id is not null and public.vehicle_role(vehicle_id) is not null));
revoke all on public.bookings from public, anon, authenticated;
grant select on public.bookings to authenticated;
do $$ begin
  if to_regprocedure('public.guardian_guard()') is not null then
    drop trigger if exists a1_guardian on public.bookings;
    create trigger a1_guardian before insert on public.bookings for each row execute function public.guardian_guard('consent');
  end if;
end $$;

-- p: {use, kinds[], pickup: {lat, lng, label, country}, drop: {lat, lng, label, country}, km, hours, scheduled_at, passengers,
--     goods: {size, weight_kg, description}, photos[], loading_help, helpers, notes, currency}
-- The road distance the app sends is trusted between 1x and 4x the straight line; otherwise 1.3x the straight line (as request_ride).
create or replace function public.create_booking(p jsonb) returns public.bookings
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me(); b bookings; u text := upper(coalesce(p->>'use', '')); pk geography; dr geography; straight numeric := 0; km numeric := 0;
        at timestamptz := nullif(p->>'scheduled_at', '')::timestamptz; hrs numeric := nullif(p->>'hours', '')::numeric; ks text[]; ph text[];
        g jsonb := coalesce(p->'goods', '{}'::jsonb);
begin
  if my is null then raise exception 'sign in first'; end if;
  if u not in ('PEOPLE', 'GOODS', 'RENT', 'EQUIPMENT') then raise exception 'choose what the booking is for: PEOPLE, GOODS, RENT or EQUIPMENT'; end if;
  if (select count(*) from bookings where customer_id = my and status in ('OPEN', 'OFFERED')) >= coalesce(setting('booking_open_max'), 3) then
    raise exception 'you have too many open bookings; book or cancel one first';
  end if;
  if (p#>>'{pickup,lat}') is null or (p#>>'{pickup,lng}') is null then raise exception 'choose a pick-up point'; end if;
  pk := geo((p#>>'{pickup,lat}')::float8, (p#>>'{pickup,lng}')::float8);
  if u in ('PEOPLE', 'GOODS') then
    if (p#>>'{drop,lat}') is null or (p#>>'{drop,lng}') is null then raise exception 'choose where it goes'; end if;
    dr := geo((p#>>'{drop,lat}')::float8, (p#>>'{drop,lng}')::float8);
    straight := (st_distance(pk, dr) / 1000.0)::numeric;
    km := nullif(p->>'km', '')::numeric;
    km := case when km is not null and km >= straight and km <= 4 * straight then round(km, 1) else round(1.3 * straight, 1) end;
    if km < 0.2 then raise exception 'that trip is too short'; end if;
    if km > 5000 then raise exception 'that trip is too far'; end if;
  else
    if hrs is null or hrs <= 0 or hrs > 24 * 90 then raise exception 'say for how many hours (up to 90 days)'; end if;
  end if;
  if at is not null and (at < now() - interval '5 minutes' or at > now() + make_interval(days => coalesce(setting('booking_ahead_days'), 30)::int)) then
    raise exception 'choose a time between now and % days ahead', coalesce(setting('booking_ahead_days'), 30);
  end if;
  ks := case when jsonb_typeof(p->'kinds') = 'array' then array(select distinct upper(x) from jsonb_array_elements_text(p->'kinds') x) end;
  if ks is not null and cardinality(ks) = 0 then ks := null; end if;
  if ks is not null and not (ks <@ vehicle_kinds()) then raise exception 'unknown vehicle kind'; end if;
  ph := case when jsonb_typeof(p->'photos') = 'array' then array(select x from jsonb_array_elements_text(p->'photos') x) else '{}' end;
  if cardinality(ph) > 6 then raise exception 'at most 6 photos'; end if;
  if exists (select 1 from unnest(ph) x where x not like my::text || '/%' or length(x) > 300) then raise exception 'photos must be your own uploads'; end if;
  if u = 'GOODS' and (coalesce(g->>'size', '') not in ('', 'S', 'M', 'L', 'XL')
                      or coalesce((g->>'weight_kg')::numeric, 0) not between 0 and 100000 or length(coalesce(g->>'description', '')) > 300) then
    raise exception 'size is S, M, L or XL; weight up to 100,000 kg; description up to 300 characters';
  end if;
  insert into bookings (customer_id, use, kinds, pickup, pickup_label, pickup_country, drop_at, drop_label, drop_country, km, hours, scheduled_at,
                        passengers, goods, photos, loading_help, helpers, notes, currency, expires_at)
  values (my, u, ks, pk, left(coalesce(p#>>'{pickup,label}', ''), 120), upper(coalesce(nullif(p#>>'{pickup,country}', ''), 'IN')),
          dr, left(coalesce(p#>>'{drop,label}', ''), 120), upper(nullif(p#>>'{drop,country}', '')), km, hrs, at,
          nullif(p->>'passengers', '')::int,
          case when u = 'GOODS' then jsonb_strip_nulls(jsonb_build_object('size', nullif(g->>'size', ''), 'weight_kg', (g->>'weight_kg')::numeric,
                                                                          'description', nullif(btrim(g->>'description'), ''))) else '{}'::jsonb end,
          ph, coalesce((p->>'loading_help')::boolean, false), least(greatest(coalesce((p->>'helpers')::int, 0), 0), 10),
          left(btrim(coalesce(p->>'notes', '')), 500), upper(coalesce(nullif(p->>'currency', ''), 'INR')),
          greatest(coalesce(at, now()) + interval '1 hour', now() + interval '2 hours'))
  returning * into b;
  return b;
end $$;

-- Bookings whose owner did not answer in time reopen; bookings whose time has passed expire. Called by every booking function and by cron.
create or replace function public.expire_bookings() returns int language plpgsql security definer set search_path = public, extensions as $$
declare n int; m int;
begin
  update bookings set status = 'OPEN', declined = declined || vehicle_id, vehicle_id = null, owner_id = null, rate_id = null, price = null,
                      price_parts = null, respond_by = null, updated_at = now()
   where status = 'OFFERED' and respond_by < now();
  get diagnostics n = row_count;
  update bookings set status = 'EXPIRED', updated_at = now() where status in ('OPEN', 'OFFERED') and expires_at < now();
  get diagnostics m = row_count;
  return n + m;
end $$;

-- Every eligible owner's price for a booking (only the booking's customer may ask). Eligible: an ACTIVE vehicle (staff-checked documents,
-- as today) of a fitting kind and use, with seats or capacity enough when given, an active area that covers the job and an active price
-- for that use (the area's own, else the vehicle's default); never the customer's own vehicle, a blocked owner, or a vehicle that
-- declined. best = the first row: the lowest price in the booking's currency, then the owner's trust, then the nearest area centre.
create or replace function public.booking_offers(p_booking uuid, lim int default 30)
returns table (vehicle_id uuid, kind text, model text, seats int, capacity_kg int, owner_id uuid, owner_name text, owner_trust_up int, owner_trust_down int,
               area_label text, scope text, currency text, price numeric, parts jsonb, distance_m double precision, best boolean, rate_id uuid)
language plpgsql security definer set search_path = public, extensions as $$
#variable_conflict use_column
begin
  perform expire_bookings();   -- its own statement, so the query below sees what it changed
  return query
  with b as (select * from bookings where id = p_booking and customer_id = me() and status = 'OPEN'),
  fit as (
    select distinct on (v.id) v.id vid, v.kind, v.model, v.seats, v.capacity_kg, v.owner_id, a.label, a.scope, a.tz, a.id aid,
           st_distance(a.center, b.pickup) dist
    from b join vehicles v on v.status = 'ACTIVE' and b.use = any(v.uses) and (b.kinds is null or v.kind = any(b.kinds))
         join vehicle_areas a on a.vehicle_id = v.id and a.active and st_dwithin(a.center, b.pickup, a.radius_m)
    where v.owner_id <> b.customer_id and not (v.id = any(b.declined)) and not blocked_between(b.customer_id, v.owner_id)
      and (b.passengers is null or v.seats is null or v.seats >= b.passengers)
      and (b.use <> 'GOODS' or v.capacity_kg is null or coalesce((b.goods->>'weight_kg')::numeric, 0) <= v.capacity_kg)
      and case a.scope
            when 'CITY' then b.drop_at is null or st_dwithin(a.center, b.drop_at, a.radius_m)
            when 'INTERCITY' then coalesce(b.drop_country, b.pickup_country) = b.pickup_country and b.pickup_country = any(a.countries)
            else coalesce(b.drop_country, b.pickup_country) = any(a.countries) end
    order by v.id, a.radius_m),
  priced as (
    select f.*, (rr.rate).id rid, (rr.rate).currency cur, q.price, q.parts
    from fit f cross join b
    cross join lateral (select r as rate from vehicle_rates r where r.vehicle_id = f.vid and r.use = b.use and r.active and (r.area_id = f.aid or r.area_id is null)
                        order by (r.area_id is null) limit 1) rr
    cross join lateral rate_price(rr.rate, b.km, b.hours, coalesce(b.scheduled_at, now()), f.tz) q)
  select p.vid, p.kind, p.model, p.seats, p.capacity_kg, p.owner_id, coalesce(nullif(o.name, ''), 'Bucks member'), o.trust_up, o.trust_down,
         p.label, p.scope, p.cur, p.price, p.parts, p.dist,
         row_number() over (order by (p.cur = b.currency) desc, p.price, search_trust(o.trust_up, o.trust_down) desc, p.dist, p.vid) = 1 and p.cur = b.currency,
         p.rid
  from priced p join profiles o on o.id = p.owner_id cross join b
  order by (p.cur = b.currency) desc, p.price, search_trust(o.trust_up, o.trust_down) desc, p.dist, p.vid
  limit greatest(1, least(coalesce(lim, 30), 100));
end $$;

-- The customer picks a vehicle's offer, or the best match (p_vehicle null). The price is fixed now; the owner has
-- booking_respond_minutes to accept.
create or replace function public.choose_offer(p_booking uuid, p_vehicle uuid default null) returns public.bookings
language plpgsql security definer set search_path = public, extensions as $$
declare b bookings; o record; rid uuid;
begin
  perform expire_bookings();
  select * into b from bookings where id = p_booking and customer_id = me() for update;
  if not found then raise exception 'no such booking'; end if;
  if b.status <> 'OPEN' then raise exception 'this booking is not open for offers'; end if;
  select * into o from booking_offers(p_booking, 100) x where (p_vehicle is null and x.best) or x.vehicle_id = p_vehicle limit 1;
  if not found then raise exception 'that offer is no longer available'; end if;
  rid := o.rate_id;
  update bookings set status = 'OFFERED', vehicle_id = o.vehicle_id, owner_id = o.owner_id, rate_id = rid, price = o.price, price_parts = o.parts,
                      currency = o.currency,
                      respond_by = now() + make_interval(mins => coalesce(setting('booking_respond_minutes'), 15)::int), updated_at = now()
   where id = p_booking returning * into b;
  perform push_note(m.profile_id, 'BOOKING_OFFER', pname(b.customer_id) || ' picked your offer', o.currency || ' ' || o.price::text || ' · answer within '
                    || coalesce(setting('booking_respond_minutes'), 15)::int || ' minutes', 'booking/' || b.id)
    from vehicle_members m where m.vehicle_id = o.vehicle_id;
  return b;
end $$;

-- The vehicle's owner or an admin answers. Accept with a driver: one of the vehicle's members (the caller when p_driver is null), an
-- adult, and the vehicle still ACTIVE. Decline: the booking reopens and this vehicle is never offered for it again.
create or replace function public.respond_booking(p_booking uuid, p_accept boolean, p_driver uuid default null) returns public.bookings
language plpgsql security definer set search_path = public, extensions as $$
declare b bookings; d uuid := coalesce(p_driver, me());
begin
  perform expire_bookings();
  select * into b from bookings where id = p_booking for update;
  if not found or b.vehicle_id is null or vehicle_role(b.vehicle_id) is null then raise exception 'no such booking'; end if;
  if b.status <> 'OFFERED' then raise exception 'this booking is not waiting for you'; end if;
  if not coalesce(p_accept, false) then
    update bookings set status = 'OPEN', declined = declined || vehicle_id, vehicle_id = null, owner_id = null, rate_id = null, price = null,
                        price_parts = null, respond_by = null, updated_at = now()
     where id = p_booking returning * into b;
    perform push_note(b.customer_id, 'BOOKING_DECLINED', 'Your pick could not take the booking', 'Choose another offer.', 'booking/' || b.id);
    return b;
  end if;
  if not exists (select 1 from vehicles where id = b.vehicle_id and status = 'ACTIVE') then raise exception 'vehicle not verified'; end if;
  if not exists (select 1 from vehicle_members where vehicle_id = b.vehicle_id and profile_id = d) then raise exception 'the driver must be one of this vehicle''s drivers'; end if;
  if is_minor(d) then raise exception 'drivers must be 18 or over'; end if;
  update bookings set status = 'BOOKED', driver_id = d, respond_by = null, updated_at = now() where id = p_booking returning * into b;
  perform push_note(b.customer_id, 'BOOKING_CONFIRMED', 'Booking confirmed', pname(d) || ' will drive. Pay the owner directly.', 'booking/' || b.id);
  return b;
end $$;

create or replace function public.start_booking(p_booking uuid) returns public.bookings
language plpgsql security definer set search_path = public, extensions as $$
declare b bookings;
begin
  update bookings set status = 'IN_PROGRESS', updated_at = now() where id = p_booking and driver_id = me() and status = 'BOOKED' returning * into b;
  if not found then raise exception 'only the booked driver can start it'; end if;
  return b;
end $$;

-- The driver completes it with the minutes waited and the tolls paid. final_price = price + wait_per_min × minutes + tolls (when the rate
-- says tolls are the customer's). The customer pays the owner directly.
create or replace function public.complete_booking(p_booking uuid, p_wait_min int default 0, p_tolls numeric default 0) returns public.bookings
language plpgsql security definer set search_path = public, extensions as $$
declare b bookings; r vehicle_rates; w int := least(greatest(coalesce(p_wait_min, 0), 0), 600); t numeric := least(greatest(coalesce(p_tolls, 0), 0), 100000);
begin
  select * into b from bookings where id = p_booking and driver_id = me() and status = 'IN_PROGRESS' for update;
  if not found then raise exception 'only the driver can complete a booking in progress'; end if;
  select * into r from vehicle_rates where id = b.rate_id;
  if not coalesce(r.tolls_to_customer, false) then t := 0; end if;
  update bookings set status = 'COMPLETED', wait_min = w, tolls = t,
                      final_price = round(b.price + coalesce(r.wait_per_min, 0) * w + t, 2), updated_at = now()
   where id = p_booking returning * into b;
  perform push_note(b.customer_id, 'BOOKING_COMPLETED', 'Booking completed', b.currency || ' ' || b.final_price::text || ' to pay the owner directly.', 'booking/' || b.id);
  return b;
end $$;

-- The customer cancels (OPEN, OFFERED or BOOKED). The owner's side cancels a BOOKED job: it reopens for other offers.
create or replace function public.cancel_booking(p_booking uuid) returns public.bookings
language plpgsql security definer set search_path = public, extensions as $$
declare b bookings;
begin
  select * into b from bookings where id = p_booking for update;
  if not found then raise exception 'no such booking'; end if;
  if b.customer_id = me() then
    if b.status not in ('OPEN', 'OFFERED', 'BOOKED') then raise exception 'this booking can''t be cancelled now'; end if;
    update bookings set status = 'CANCELLED', cancelled_by = 'CUSTOMER', updated_at = now() where id = p_booking returning * into b;
    if b.vehicle_id is not null then
      perform push_note(m.profile_id, 'BOOKING_CANCELLED', 'A booking was cancelled', 'The customer cancelled.', 'booking/' || b.id)
        from vehicle_members m where m.vehicle_id = b.vehicle_id;
    end if;
  elsif b.vehicle_id is not null and vehicle_role(b.vehicle_id) is not null and b.status = 'BOOKED' then
    update bookings set status = 'OPEN', declined = declined || vehicle_id, vehicle_id = null, owner_id = null, driver_id = null, rate_id = null,
                        price = null, price_parts = null, updated_at = now()
     where id = p_booking returning * into b;
    perform push_note(b.customer_id, 'BOOKING_DECLINED', 'Your driver had to cancel', 'Choose another offer.', 'booking/' || b.id);
  else
    raise exception 'you can''t cancel this booking';
  end if;
  return b;
end $$;

-- My bookings as a customer, newest first.
create or replace function public.my_bookings(lim int default 30) returns setof public.bookings
language plpgsql security definer set search_path = public, extensions as $$
begin
  perform expire_bookings();
  return query select * from bookings where customer_id = me() order by created_at desc limit greatest(1, least(coalesce(lim, 30), 100));
end $$;

-- Bookings for my vehicles (as owner, admin or driver): waiting for an answer first, then the rest, newest first.
create or replace function public.vehicle_bookings(lim int default 50)
returns table (id uuid, vehicle_id uuid, plate text, status text, use text, customer_name text, pickup_label text, drop_label text, km numeric, hours numeric,
               scheduled_at timestamptz, passengers int, goods jsonb, photos text[], loading_help boolean, helpers int, notes text, currency text,
               price numeric, final_price numeric, respond_by timestamptz, driver_id uuid, created_at timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
#variable_conflict use_column
begin
  perform expire_bookings();
  return query
  select b.id, b.vehicle_id, v.plate, b.status, b.use, coalesce(nullif(c.name, ''), 'Customer'), b.pickup_label, b.drop_label, b.km, b.hours, b.scheduled_at,
         b.passengers, b.goods, b.photos, b.loading_help, b.helpers, b.notes, b.currency, b.price, b.final_price, b.respond_by, b.driver_id, b.created_at
  from bookings b join vehicles v on v.id = b.vehicle_id join profiles c on c.id = b.customer_id
  where (vehicle_role(b.vehicle_id) is not null or b.driver_id = me())
  order by (b.status = 'OFFERED') desc, b.created_at desc
  limit greatest(1, least(coalesce(lim, 50), 200));
end $$;

-- The other side's phone while a booking is BOOKED or IN_PROGRESS (customer ↔ driver and owner).
create or replace function public.contact_for_booking(p_booking uuid) returns text
language sql stable security definer set search_path = public, extensions as $$
  select pp.phone from bookings b
  join profile_private pp on pp.profile_id = case when b.customer_id = me() then coalesce(b.driver_id, b.owner_id) else b.customer_id end
  where b.id = p_booking and b.status in ('BOOKED', 'IN_PROGRESS')
    and (b.customer_id = me() or b.driver_id = me() or vehicle_role(b.vehicle_id) is not null)
$$;

-- After a completed booking each side may rate the other person once (person trust, social_phase1b.sql).
alter table public.profile_votes add column if not exists booking_id uuid references public.bookings(id) on delete set null;
create unique index if not exists profile_votes_one_per_booking on public.profile_votes (voter_id, booking_id) where booking_id is not null;
create or replace function public.rate_booking(p_booking uuid, p_vote int, p_comment text default '', p_reason text default null) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare b bookings; subj uuid;
begin
  if p_vote not in (1, -1) then raise exception 'choose recommend or not recommend'; end if;
  select * into b from bookings where id = p_booking and status = 'COMPLETED';
  if not found then raise exception 'you can rate after the booking is completed'; end if;
  if b.customer_id = me() then subj := b.driver_id;
  elsif b.driver_id = me() or vehicle_role(b.vehicle_id) is not null then subj := b.customer_id;
  else raise exception 'you can rate after the booking is completed'; end if;
  if p_vote < 0 and coalesce(p_reason, '') not in ('LATE', 'QUALITY', 'PRICE', 'BEHAVIOUR', 'SAFETY', 'OTHER') then raise exception 'pick what went wrong'; end if;
  if exists (select 1 from profile_votes where voter_id = me() and booking_id = p_booking) then raise exception 'you already rated this booking'; end if;
  insert into profile_votes (subject_id, voter_id, booking_id, vote, reason, comment)
  values (subj, me(), p_booking, p_vote, case when p_vote < 0 then p_reason end, left(btrim(coalesce(p_comment, '')), 500));
end $$;

-- Photos of goods: bucket booking-photos, each person's own folder; readable by the booking's customer and by the team of the vehicle
-- the customer picked.
do $$ begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('booking-photos', 'booking-photos', false, 10485760, array['image/jpeg', 'image/png', 'image/webp'])
    on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
  end if;
  if to_regclass('storage.objects') is not null then
    drop policy if exists bucks_booking_photos_insert on storage.objects;
    create policy bucks_booking_photos_insert on storage.objects for insert to authenticated
      with check (bucket_id = 'booking-photos' and (storage.foldername(name))[1] = public.me()::text);
    drop policy if exists bucks_booking_photos_delete on storage.objects;
    create policy bucks_booking_photos_delete on storage.objects for delete to authenticated
      using (bucket_id = 'booking-photos' and (storage.foldername(name))[1] = public.me()::text);
    drop policy if exists bucks_booking_photos_read on storage.objects;
    create policy bucks_booking_photos_read on storage.objects for select to authenticated
      using (bucket_id = 'booking-photos' and ((storage.foldername(name))[1] = public.me()::text
             or exists (select 1 from public.bookings b where name = any(b.photos) and b.vehicle_id is not null and public.vehicle_role(b.vehicle_id) is not null)));
  end if;
end $$;

-- ---------- 5. fleet dashboard (vehicles I own) ----------
-- Earnings are what the drivers collected (rides and deliveries: tasks.fare in rupees; bookings: final_price in the booking's currency).
-- Bucks holds no money, so there is nothing to pay out: these are the owner's records.
create or replace function public.fleet_jobs_all(p_from timestamptz, p_to timestamptz)
returns table (source text, id uuid, vehicle_id uuid, driver_id uuid, status text, km numeric, amount numeric, currency text, at timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  select 'TASK', t.id, t.vehicle_id, t.driver_id, t.status, t.km, t.fare::numeric, 'INR', t.created_at
  from tasks t join vehicles v on v.id = t.vehicle_id
  where v.owner_id = me() and t.created_at >= p_from and t.created_at < p_to
  union all
  select 'BOOKING', b.id, b.vehicle_id, b.driver_id, b.status, b.km, coalesce(b.final_price, b.price), b.currency, b.created_at
  from bookings b join vehicles v on v.id = b.vehicle_id
  where v.owner_id = me() and b.created_at >= p_from and b.created_at < p_to
$$;

create or replace function public.fleet_vehicles()
returns table (id uuid, kind text, model text, plate text, status text, uses text[], seats int, capacity_kg int, areas int, rates int, online boolean,
               drivers int, jobs_30d int, earned_30d jsonb)
language sql stable security definer set search_path = public, extensions as $$
  select v.id, v.kind, v.model, v.plate, v.status, v.uses, v.seats, v.capacity_kg,
         (select count(*)::int from vehicle_areas a where a.vehicle_id = v.id and a.active),
         (select count(*)::int from vehicle_rates r where r.vehicle_id = v.id and r.active),
         exists (select 1 from driver_presence p where p.vehicle_id = v.id and p.online),
         (select count(*)::int from vehicle_members m where m.vehicle_id = v.id),
         (select count(*)::int from fleet_jobs_all(now() - interval '30 days', now()) j where j.vehicle_id = v.id and j.status in ('COMPLETED', 'PAID')),
         coalesce((select jsonb_object_agg(c, s) from (select j.currency c, sum(j.amount) s from fleet_jobs_all(now() - interval '30 days', now()) j
                   where j.vehicle_id = v.id and j.status in ('COMPLETED', 'PAID') group by j.currency) e), '{}'::jsonb)
  from vehicles v where v.owner_id = me()
  order by v.created_at
$$;

create or replace function public.fleet_drivers()
returns table (profile_id uuid, name text, vehicle_id uuid, plate text, role text, online boolean, jobs_30d int, earned_30d jsonb)
language sql stable security definer set search_path = public, extensions as $$
  select m.profile_id, coalesce(nullif(p.name, ''), 'Driver'), v.id, v.plate, m.role,
         exists (select 1 from driver_presence d where d.profile_id = m.profile_id and d.vehicle_id = v.id and d.online),
         (select count(*)::int from fleet_jobs_all(now() - interval '30 days', now()) j where j.vehicle_id = v.id and j.driver_id = m.profile_id and j.status in ('COMPLETED', 'PAID')),
         coalesce((select jsonb_object_agg(c, s) from (select j.currency c, sum(j.amount) s from fleet_jobs_all(now() - interval '30 days', now()) j
                   where j.vehicle_id = v.id and j.driver_id = m.profile_id and j.status in ('COMPLETED', 'PAID') group by j.currency) e), '{}'::jsonb)
  from vehicles v join vehicle_members m on m.vehicle_id = v.id join profiles p on p.id = m.profile_id
  where v.owner_id = me()
  order by v.created_at, m.role, p.name
$$;

create or replace function public.fleet_jobs(p_from timestamptz default now() - interval '30 days', p_to timestamptz default now(), lim int default 100)
returns table (source text, id uuid, vehicle_id uuid, plate text, driver_id uuid, driver_name text, status text, km numeric, amount numeric, currency text, at timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  select j.source, j.id, j.vehicle_id, v.plate, j.driver_id, p.name, j.status, j.km, j.amount, j.currency, j.at
  from fleet_jobs_all(p_from, least(p_to, now() + interval '1 day')) j join vehicles v on v.id = j.vehicle_id left join profiles p on p.id = j.driver_id
  order by j.at desc
  limit greatest(1, least(coalesce(lim, 100), 500))
$$;

-- Per vehicle and driver: completed jobs and what was collected, per currency. Bucks holds nothing; this is the owner's statement.
create or replace function public.fleet_payouts(p_from timestamptz default date_trunc('month', now()), p_to timestamptz default now())
returns table (vehicle_id uuid, plate text, driver_id uuid, driver_name text, currency text, jobs int, gross numeric)
language sql stable security definer set search_path = public, extensions as $$
  select j.vehicle_id, v.plate, j.driver_id, p.name, j.currency, count(*)::int, sum(j.amount)
  from fleet_jobs_all(p_from, p_to) j join vehicles v on v.id = j.vehicle_id left join profiles p on p.id = j.driver_id
  where j.status in ('COMPLETED', 'PAID')
  group by j.vehicle_id, v.plate, j.driver_id, p.name, j.currency
  order by v.plate, p.name
$$;

do $$ begin
  if to_regclass('cron.job') is not null then
    perform cron.unschedule(jobid) from cron.job where jobname = 'bucks-expire-bookings';
    perform cron.schedule('bucks-expire-bookings', '* * * * *', 'select public.expire_bookings()');
  end if;
end $$;

-- ---------- grants ----------
revoke all on function public.vehicle_fill_uses(), public.expire_bookings(), public.fleet_jobs_all(timestamptz, timestamptz),
  public.rate_price(public.vehicle_rates, numeric, numeric, timestamptz, text) from public, anon, authenticated;
revoke all on function public.vehicle_kinds(), public.vehicle_default_uses(text), public.set_vehicle_profile(uuid, text[], int, int, text),
  public.set_vehicle_area(uuid, double precision, double precision, int, text, text, text[], text, boolean, uuid), public.delete_vehicle_area(uuid),
  public.set_vehicle_rate(uuid, jsonb), public.delete_vehicle_rate(uuid), public.preview_rate(uuid, numeric, numeric, timestamptz),
  public.create_booking(jsonb), public.booking_offers(uuid, int), public.choose_offer(uuid, uuid), public.respond_booking(uuid, boolean, uuid),
  public.start_booking(uuid), public.complete_booking(uuid, int, numeric), public.cancel_booking(uuid), public.my_bookings(int),
  public.vehicle_bookings(int), public.contact_for_booking(uuid), public.rate_booking(uuid, int, text, text), public.fleet_vehicles(),
  public.fleet_drivers(), public.fleet_jobs(timestamptz, timestamptz, int), public.fleet_payouts(timestamptz, timestamptz) from public, anon;
grant execute on function public.vehicle_kinds(), public.vehicle_default_uses(text), public.set_vehicle_profile(uuid, text[], int, int, text),
  public.set_vehicle_area(uuid, double precision, double precision, int, text, text, text[], text, boolean, uuid), public.delete_vehicle_area(uuid),
  public.set_vehicle_rate(uuid, jsonb), public.delete_vehicle_rate(uuid), public.preview_rate(uuid, numeric, numeric, timestamptz),
  public.create_booking(jsonb), public.booking_offers(uuid, int), public.choose_offer(uuid, uuid), public.respond_booking(uuid, boolean, uuid),
  public.start_booking(uuid), public.complete_booking(uuid, int, numeric), public.cancel_booking(uuid), public.my_bookings(int),
  public.vehicle_bookings(int), public.contact_for_booking(uuid), public.rate_booking(uuid, int, text, text), public.fleet_vehicles(),
  public.fleet_drivers(), public.fleet_jobs(timestamptz, timestamptz, int), public.fleet_payouts(timestamptz, timestamptz) to authenticated;
