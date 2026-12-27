-- ============================================================================
-- Bucks: Per-vehicle custom pricing + Bike/Auto/Cab ride picker + full local addresses
-- Updates ride_free_drivers(), ride_options(), and request_ride() so:
--   1. Drivers' own vehicles.base_price & vehicles.per_km_price appear live in ride_options()
--      (falling back to settings fare_base / fare_<kind>_per_km when null).
--   2. BIKE, AUTO, and CAB can all appear in nearby online vehicle search & ride booking.
--   3. Picking a single driver locks request_ride() fare to that driver's pricing;
--      ringing all nearby drivers uses platform baseline and lets first accepter take it.
--   4. pickup_label & drop_label accept up to 260 chars so full local addresses & landmarks
--      are preserved for local drivers even when maps lack street names.
-- ============================================================================

drop function if exists public.ride_free_drivers(uuid, text, double precision, double precision);
create or replace function public.ride_free_drivers(p_rider uuid, p_kind text, p_lat double precision, p_lng double precision)
returns table (profile_id uuid, kind text, model text, plate text, up integer, down integer, distance_m double precision, base_price integer, per_km_price integer)
language sql stable security definer set search_path = public, extensions as $$
  select p.profile_id, p.kind, v.model, v.plate,
         coalesce(l.trust_up, 0), coalesce(l.trust_down, 0),
         st_distance(p.location, geo(p_lat, p_lng)),
         coalesce(v.base_price, round(dispatch_cfg('fare_base', 20))::int),
         coalesce(v.per_km_price, round(dispatch_cfg('fare_' || lower(p.kind) || '_per_km', case p.kind when 'BIKE' then 8 when 'AUTO' then 12 else 18 end))::int)
  from driver_presence p
  join profiles pr on pr.id = p.profile_id and pr.status = 'ACTIVE'
  join vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
  left join lateral (select trust_up, trust_down from listings x where x.owner_id = p.profile_id and x.kind = 'DRIVER' order by x.created_at limit 1) l on true
  where p.online and p.location is not null
    and p.kind in ('BIKE', 'AUTO', 'CAB') and (p_kind is null or p.kind = p_kind)
    and p.updated_at > now() - make_interval(secs => dispatch_cfg('claim_fresh_seconds', 180)::double precision)
    and p.profile_id is distinct from p_rider
    and st_dwithin(p.location, geo(p_lat, p_lng), coalesce(setting('ride_radius_m'), 5000))
    and not exists (select 1 from tasks t where t.driver_id = p.profile_id and t.status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS'))
$$;

create or replace function public.ride_options(p_lat double precision, p_lng double precision, p_kind text default null)
returns table (pick uuid, kind text, model text, plate text, up integer, down integer, distance_m integer, base integer, per_km integer)
language plpgsql volatile security definer set search_path = public, extensions as $$
#variable_conflict use_column
declare my uuid := me();
begin
  if my is null then raise exception 'not signed in'; end if;
  if p_kind is not null and p_kind not in ('BIKE', 'AUTO', 'CAB') then raise exception 'choose a bike, auto, or cab'; end if;
  if p_lat is null or p_lng is null or not (p_lat between -90 and 90 and p_lng between -180 and 180) then raise exception 'that location is not valid'; end if;
  perform rate_hit('drivers_map');
  return query
  select ride_pick_id(d.profile_id, my, now()), d.kind, d.model, '••' || right(d.plate, 4), d.up, d.down,
         (greatest(round(d.distance_m / 100.0), 1) * 100)::int,
         d.base_price,
         d.per_km_price
  from ride_free_drivers(my, p_kind, p_lat, p_lng) d
  order by d.distance_m
  limit 30;
end $$;

create or replace function public.request_ride(p_kind text, p_lat double precision, p_lng double precision, p_pickup_label text, d_lat double precision, d_lng double precision, p_drop_label text, p_km numeric, p_fare integer, p_picks uuid[] default null)
returns public.tasks
language plpgsql security definer set search_path = public, extensions as $$
declare
  t tasks;
  my uuid := public.me();
  straight numeric;
  km numeric;
  fare int;
  floor_factor numeric := coalesce(setting('ride_min_km_factor'), 1.2);
  picked uuid[];
  v_base int;
  v_per_km int;
begin
  if my is null then raise exception 'not signed in'; end if;
  if p_kind is null or p_kind not in ('BIKE', 'AUTO', 'CAB') then raise exception 'choose a bike, auto, or cab'; end if;
  if p_lat is null or p_lng is null or d_lat is null or d_lng is null or not (p_lat between -90 and 90 and d_lat between -90 and 90 and p_lng between -180 and 180 and d_lng between -180 and 180) then
    raise exception 'that location is not valid';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('ride:' || my::text, 0));
  update tasks set status = 'NO_DRIVER'
    where requester_id = my and type = 'RIDE' and order_id is null and status = 'SEARCHING'
      and status_at < now() - make_interval(secs => public.dispatch_cfg('ring_window_seconds', 180)::double precision);
  if exists (select 1 from tasks x where x.requester_id = my and x.type = 'RIDE' and x.order_id is null and x.status in ('SEARCHING', 'MATCHED', 'ARRIVED', 'IN_PROGRESS')) then
    raise exception 'you already have a ride in progress';
  end if;
  straight := (st_distance(geo(p_lat, p_lng), geo(d_lat, d_lng)) / 1000.0)::numeric;
  km := case when p_km is not null and p_km >= floor_factor * straight and p_km <= 4 * straight then round(p_km, 1) else round(1.3 * straight, 1) end;
  if km < 0.2 then raise exception 'that trip is too short'; end if;
  if km > 150 then raise exception 'that trip is too far for Bucks'; end if;
  if cardinality(p_picks) > 0 then
    picked := public.ride_picks_resolve(p_picks, my, p_kind, p_lat, p_lng);
    if coalesce(cardinality(picked), 0) = 0 then raise exception 'the drivers you picked are no longer free. Ring everyone nearby instead'; end if;
  end if;

  if coalesce(cardinality(picked), 0) = 1 then
    select coalesce(v.base_price, round(public.dispatch_cfg('fare_base', 20))::int),
           coalesce(v.per_km_price, round(public.dispatch_cfg('fare_' || lower(p_kind) || '_per_km', case p_kind when 'BIKE' then 8 when 'AUTO' then 12 else 18 end))::int)
      into v_base, v_per_km
      from driver_presence dp
      join vehicles v on v.id = dp.vehicle_id
      where dp.profile_id = picked[1];
  end if;
  v_base := coalesce(v_base, round(public.dispatch_cfg('fare_base', 20))::int);
  v_per_km := coalesce(v_per_km, round(public.dispatch_cfg('fare_' || lower(p_kind) || '_per_km', case p_kind when 'BIKE' then 8 when 'AUTO' then 12 else 18 end))::int);
  fare := round(v_base + v_per_km * km)::int;

  begin
    insert into tasks (type, requester_id, vehicle_kind, pickup, pickup_label, drop_at, drop_label, km, fare, only_riders)
    values ('RIDE', my, p_kind, geo(p_lat, p_lng), left(coalesce(p_pickup_label, ''), 260), geo(d_lat, d_lng), left(coalesce(p_drop_label, ''), 260), km, fare, picked)
    returning * into t;
  exception when unique_violation then raise exception 'you already have a ride in progress';
  end;
  return t;
end $$;

revoke execute on function public.ride_free_drivers(uuid, text, double precision, double precision) from public, anon, authenticated;
revoke execute on function public.ride_options(double precision, double precision, text),
  public.request_ride(text, double precision, double precision, text, double precision, double precision, text, numeric, integer, uuid[]) from public, anon;
grant execute on function public.ride_options(double precision, double precision, text),
  public.request_ride(text, double precision, double precision, text, double precision, double precision, text, numeric, integer, uuid[]) to authenticated;
