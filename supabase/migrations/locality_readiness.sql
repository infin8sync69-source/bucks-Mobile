-- ============================================================================
-- Bucks Locality Readiness & Hard Supply Truth Gates (Phase P1)
-- Enforces "Zero False Promises":
--   1. locality_readiness(lat, lng)       coarse counts + AVAILABLE / OFFLINE_NOW / NO_LOCAL_SUPPLY
--   2. shop_delivery_readiness(listing)   checkout gate for MARKETPLACE / STORE_RIDER / SHIP / PICKUP
--   3. report_supply_gap(kind, lat, lng)  logs coarse ~1 km cell demand_pings when a user hits a gap
--   4. BEFORE INSERT guards on orders and tasks (controlled by settings.enforce_supply_gates = 1):
--      - Allows MARKETPLACE orders when bikes are online (AVAILABLE) or when only autos are online
--        (AUTO_ONLY, flagging auto_suggested = true / auto_suggest_reason = 'NO_BIKE' while keeping
--        allow_auto_delivery = false until explicit buyer consent at upfront price).
--      - Blocks MARKETPLACE orders when BOTH bikes and autos have 0 registered/online supply.
--      - Blocks STORE_RIDER orders when no assigned store rider is online with an ACTIVE vehicle.
--      - Blocks broadcast RIDE requests (no specific picked driver) when 0 vehicles of that kind are
--        registered or online in wave-2 radius (no 180s dead spinners).
--      - Never blocks PICKUP, SHIP, or targeted ride picks (which ride_picks_resolve already checks).
--      - Never auto-substitutes Auto delivery (Autos deliver only with explicit customer consent).
--
-- Uses BEFORE INSERT triggers instead of re-defining place_order() or request_ride(), so
-- supabase/tests/run_all.sh keeps "one definition per function: ok" and this file applies cleanly
-- on live Supabase standalone. Safe to re-run.
-- ============================================================================
set search_path = public, extensions;

insert into public.settings (key, value) values
  ('enforce_supply_gates', 1),
  ('auto_suggest_item_qty', 8),
  ('auto_suggest_subtotal', 1500)
on conflict (key) do nothing;

-- ---------- 1. locality readiness (rides + local delivery, counts only) ----------
create or replace function public.locality_readiness(
  p_lat double precision,
  p_lng double precision
) returns table (
  bikes_registered int,
  bikes_online int,
  autos_registered int,
  autos_online int,
  cabs_registered int,
  cabs_online int,
  delivery_state text,
  bike_ride_state text,
  auto_ride_state text,
  cab_ride_state text,
  delivery_radius_m int
)
language sql stable security definer
set search_path = public, extensions as $$
  with here as (
    select public.geo(p_lat, p_lng) as g,
           public.dispatch_cfg('delivery_radius_wave2_m', 6000)::double precision as del_r,
           public.dispatch_cfg('ride_radius_wave2_m', 6000)::double precision as ride_r
  ), counts as (
    select
      count(distinct p.vehicle_id) filter (where p.kind = 'BIKE' and st_dwithin(p.location, h.g, h.del_r))::int as b_reg,
      count(distinct p.profile_id) filter (where p.kind = 'BIKE' and p.online and p.updated_at > now() - interval '5 minutes' and st_dwithin(p.location, h.g, h.del_r))::int as b_on,
      count(distinct p.vehicle_id) filter (where p.kind = 'AUTO' and st_dwithin(p.location, h.g, h.ride_r))::int as a_reg,
      count(distinct p.profile_id) filter (where p.kind = 'AUTO' and p.online and p.updated_at > now() - interval '5 minutes' and st_dwithin(p.location, h.g, h.ride_r))::int as a_on,
      count(distinct p.vehicle_id) filter (where p.kind = 'CAB'  and st_dwithin(p.location, h.g, h.ride_r))::int as c_reg,
      count(distinct p.profile_id) filter (where p.kind = 'CAB'  and p.online and p.updated_at > now() - interval '5 minutes' and st_dwithin(p.location, h.g, h.ride_r))::int as c_on,
      h.del_r::int as d_rad
    from here h
    left join public.driver_presence p
      on p.location is not null
     and p.updated_at > now() - interval '14 days'
     and p.kind in ('BIKE', 'AUTO', 'CAB')
     and exists (
       select 1 from public.vehicles v
        where v.id = p.vehicle_id and v.status = 'ACTIVE'
     )
    group by h.del_r
  )
  select
    coalesce(c.b_reg, 0),
    coalesce(c.b_on, 0),
    coalesce(c.a_reg, 0),
    coalesce(c.a_on, 0),
    coalesce(c.c_reg, 0),
    coalesce(c.c_on, 0),
    case when coalesce(c.b_on, 0) > 0 then 'AVAILABLE'
         when coalesce(c.b_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    case when coalesce(c.b_on, 0) > 0 then 'AVAILABLE'
         when coalesce(c.b_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    case when coalesce(c.a_on, 0) > 0 then 'AVAILABLE'
         when coalesce(c.a_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    case when coalesce(c.c_on, 0) > 0 then 'AVAILABLE'
         when coalesce(c.c_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    coalesce(c.d_rad, 6000)
  from counts c
$$;

-- ---------- 2. shop delivery readiness (checkout truth gate) ----------
drop function if exists public.shop_delivery_readiness(uuid);
create or replace function public.shop_delivery_readiness(p_listing uuid)
returns table (
  bikes_registered int,
  bikes_online int,
  autos_online int,
  store_riders_total int,
  store_riders_online int,
  marketplace_state text,
  store_rider_state text,
  ships_india boolean,
  delivery_radius_m int,
  auto_suggested boolean,
  auto_suggest_reason text
)
language sql stable security definer
set search_path = public, extensions as $$
  with shop as (
    select l.id,
           l.location,
           lower(coalesce(l.details->>'ships_india', '')) = 'true' as ships,
           public.dispatch_cfg('delivery_radius_wave2_m', 6000)::double precision as del_r
      from public.listings l
     where l.id = p_listing
  ), fleet as (
    select
      count(distinct p.vehicle_id) filter (where p.kind = 'BIKE')::int as b_reg,
      count(distinct p.profile_id) filter (where p.kind = 'BIKE' and p.online and p.updated_at > now() - interval '5 minutes')::int as b_on,
      count(distinct p.vehicle_id) filter (where p.kind = 'AUTO')::int as a_reg,
      count(distinct p.profile_id) filter (where p.kind = 'AUTO' and p.online and p.updated_at > now() - interval '5 minutes')::int as a_on
    from shop s
    join public.driver_presence p
      on s.location is not null
     and p.location is not null
     and p.updated_at > now() - interval '14 days'
     and p.kind in ('BIKE', 'AUTO')
     and st_dwithin(p.location, s.location, s.del_r)
    join public.vehicles v
      on v.id = p.vehicle_id and v.status = 'ACTIVE'
  ), own as (
    select
      count(distinct m.profile_id)::int as sr_total,
      count(distinct m.profile_id) filter (
        where exists (
          select 1 from public.driver_presence p
            join public.vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
           where p.profile_id = m.profile_id
             and p.online
             and p.updated_at > now() - interval '5 minutes'
        )
      )::int as sr_on
    from shop s
    left join public.listing_members m
      on m.listing_id = s.id and m.role = 'STORE_RIDER'
  )
  select
    coalesce(f.b_reg, 0),
    coalesce(f.b_on, 0),
    coalesce(f.a_on, 0),
    coalesce(o.sr_total, 0),
    coalesce(o.sr_on, 0),
    case when coalesce(f.b_on, 0) > 0 then 'AVAILABLE'
         when coalesce(f.a_on, 0) > 0 then 'AUTO_ONLY'
         when coalesce(f.b_reg, 0) > 0 or coalesce(f.a_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    case when coalesce(o.sr_on, 0) > 0 then 'AVAILABLE'
         when coalesce(o.sr_total, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    s.ships,
    s.del_r::int,
    (coalesce(f.b_on, 0) = 0 and coalesce(f.a_on, 0) > 0),
    case when coalesce(f.b_on, 0) = 0 and coalesce(f.a_on, 0) > 0 then 'NO_BIKE' else null::text end
  from shop s
  cross join fleet f
  cross join own o
$$;

-- ---------- 3. coarse demand ping when a user hits a supply gap ----------
create or replace function public.report_supply_gap(
  p_kind text,
  p_lat double precision,
  p_lng double precision
) returns void
language plpgsql security definer
set search_path = public, extensions as $$
declare cell text;
begin
  if public.me() is null then raise exception 'not signed in'; end if;
  if p_kind is null or p_kind not in ('BIKE', 'AUTO', 'CAB', 'DELIVERY') then
    raise exception 'unknown supply kind';
  end if;
  if p_lat is null or p_lng is null
     or not (p_lat between -90 and 90 and p_lng between -180 and 180) then
    return;
  end if;
  cell := round(p_lat::numeric, 2)::text || ',' || round(p_lng::numeric, 2)::text;
  insert into public.demand_pings (area_cell, kind) values (cell, p_kind);
end $$;

-- ---------- 4. hard server truth triggers ----------
create or replace function public.guard_order_supply() returns trigger
language plpgsql security definer
set search_path = public, extensions as $$
declare r record;
begin
  if new.status <> 'PLACED' or new.delivery_mode not in ('MARKETPLACE', 'STORE_RIDER') then
    return new;
  end if;
  -- Bike-first consent policy: never pre-enable Auto delivery on order insert; buyers must
  -- opt in via buyer_choose_auto_delivery(order_id) after seeing the upfront quote.
  if new.delivery_mode = 'MARKETPLACE' then
    new.allow_auto_delivery := false;
  end if;
  if coalesce(public.setting('enforce_supply_gates'), 1) <= 0 then
    return new;
  end if;
  select * into r from public.shop_delivery_readiness(new.listing_id);
  if new.delivery_mode = 'MARKETPLACE' then
    if coalesce(r.marketplace_state, 'NO_LOCAL_SUPPLY') = 'NO_LOCAL_SUPPLY' then
      raise exception 'NO_DELIVERY_SUPPLY: No delivery riders or autos are registered in this area yet. Choose pick-up, shipping, or invite a rider.';
    elsif r.marketplace_state = 'OFFLINE_NOW' then
      raise exception 'NO_ONLINE_RIDERS: Delivery riders and autos here are offline right now. Choose pick-up, shipping, or try again shortly.';
    end if;
    -- 'AVAILABLE' and 'AUTO_ONLY' are both allowed; Auto suggestion metadata is exposed by
    -- shop_delivery_readiness() ('NO_BIKE') and auto_delivery_quote() ('NO_BIKE' | 'LARGE_ORDER').
  elsif new.delivery_mode = 'STORE_RIDER' then
    if coalesce(r.store_rider_state, 'NO_LOCAL_SUPPLY') = 'NO_LOCAL_SUPPLY' then
      raise exception 'NO_STORE_RIDERS: This shop has no delivery riders assigned yet. Choose pick-up or shipping.';
    elsif r.store_rider_state = 'OFFLINE_NOW' then
      raise exception 'STORE_RIDERS_OFFLINE: This shop''s riders are offline right now. Choose pick-up or try again shortly.';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists aa_guard_order_supply on public.orders;
create trigger aa_guard_order_supply
  before insert on public.orders
  for each row execute function public.guard_order_supply();

create or replace function public.guard_ride_supply() returns trigger
language plpgsql security definer
set search_path = public, extensions as $$
declare
  rad double precision := public.dispatch_cfg('ride_radius_wave2_m', 6000)::double precision;
  v_reg int := 0;
  v_on int := 0;
begin
  if coalesce(public.setting('enforce_supply_gates'), 1) <= 0 then
    return new;
  end if;
  if new.type <> 'RIDE' or new.status <> 'SEARCHING'
     or new.order_id is not null or coalesce(cardinality(new.only_riders), 0) > 0 then
    return new;
  end if;
  if new.pickup is null then
    return new;
  end if;
  select
    count(distinct p.vehicle_id)::int,
    count(distinct p.profile_id) filter (where p.online and p.updated_at > now() - interval '5 minutes')::int
  into v_reg, v_on
  from public.driver_presence p
  join public.vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
  where p.kind = new.vehicle_kind
    and p.location is not null
    and p.updated_at > now() - interval '14 days'
    and st_dwithin(p.location, new.pickup, rad);

  if coalesce(v_reg, 0) = 0 then
    raise exception 'NO_VEHICLE_SUPPLY: No % drivers are registered in this area yet. Invite a driver to unlock rides.', lower(new.vehicle_kind);
  elsif coalesce(v_on, 0) = 0 then
    raise exception 'NO_ONLINE_DRIVERS: % drivers here are offline right now. Try again shortly or invite another driver.', initcap(lower(new.vehicle_kind));
  end if;
  return new;
end $$;

drop trigger if exists aa_guard_ride_supply on public.tasks;
create trigger aa_guard_ride_supply
  before insert on public.tasks
  for each row execute function public.guard_ride_supply();

-- ---------- 5. grants ----------
revoke execute on function public.guard_order_supply(), public.guard_ride_supply() from public, anon, authenticated;
revoke execute on function
  public.locality_readiness(double precision, double precision),
  public.shop_delivery_readiness(uuid),
  public.report_supply_gap(text, double precision, double precision)
  from public, anon;
grant execute on function
  public.locality_readiness(double precision, double precision),
  public.shop_delivery_readiness(uuid),
  public.report_supply_gap(text, double precision, double precision)
  to authenticated;
