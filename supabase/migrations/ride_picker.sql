-- ============================================================================
-- Bucks: choose your ride (QA BUG-055 review)
-- Before booking, a rider sees the autos or cabs that are free near them, each with its price, and either rings all of them or
-- picks the ones they want. Whoever accepts first takes the trip; the rest stop ringing (claim_task, unchanged).
--
-- Privacy (security_hardening.sql keeps the drivers map blurred and nameless). This list shows more, and only that:
--   * the vehicle kind and model, the last 4 characters of the plate, the trust count of the driver's listing;
--   * the distance rounded to 100 m, never a position or the driver's name;
--   * a pick id per driver that is only good for ringing: it is different for every rider and changes every hour, so it cannot
--     be used to follow a driver across riders or days. request_ride turns pick ids back into drivers (ride_picks_resolve).
-- Prices are the settings request_ride charges by: fare_base + fare_<kind>_per_km per km.
-- ============================================================================

-- The id a rider sees for a driver in a given hour.
create or replace function public.ride_pick_id(p_driver uuid, p_rider uuid, p_at timestamptz) returns uuid
language sql immutable set search_path = public, extensions as $$
  select md5('pick:' || p_driver::text || ':' || coalesce(p_rider::text, '') || ':' || to_char(date_trunc('hour', p_at at time zone 'UTC'), 'YYYYMMDDHH24'))::uuid
$$;

-- Drivers who could take a ride from this point now: online with a fresh heartbeat, an active profile and vehicle of the kind,
-- inside the ride radius, not the rider, and not already on a trip.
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

-- What the rider's picker lists: nearest first, at most 30. p_kind null lists bikes, autos and cabs together.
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

-- Pick ids back to drivers, for request_ride. Ids from the hour before still count, so a list opened at 10:59 books at 11:00.
-- Drivers who went offline, took another trip or moved out of range since are dropped.
create or replace function public.ride_picks_resolve(p_picks uuid[], p_rider uuid, p_kind text, p_lat double precision, p_lng double precision) returns uuid[]
language sql stable security definer set search_path = public, extensions as $$
  select array_agg(d.profile_id order by d.distance_m)
  from ride_free_drivers(p_rider, p_kind, p_lat, p_lng) d
  where ride_pick_id(d.profile_id, p_rider, now()) = any(p_picks)
     or ride_pick_id(d.profile_id, p_rider, now() - interval '1 hour') = any(p_picks)
$$;

-- Nobody picked has answered: ring every driver of the kind in range instead. A fresh ring window starts (status_at), which is
-- what makes the notify function ring again.
create or replace function public.ride_ring_all(p_task uuid) returns public.tasks
language plpgsql security definer set search_path = public, extensions as $$
declare t tasks; my uuid := me();
begin
  if my is null then raise exception 'not signed in'; end if;
  update tasks set only_riders = null, status_at = now()
  where id = p_task and requester_id = my and type = 'RIDE' and order_id is null and status = 'SEARCHING'
  returning * into t;
  if t.id is null then raise exception 'that ride is no longer looking for a driver'; end if;
  return t;
end $$;

revoke execute on function public.ride_pick_id(uuid, uuid, timestamptz), public.ride_free_drivers(uuid, text, double precision, double precision),
  public.ride_picks_resolve(uuid[], uuid, text, double precision, double precision) from public, anon, authenticated;
revoke execute on function public.ride_options(double precision, double precision, text), public.ride_ring_all(uuid) from public, anon;
grant execute on function public.ride_options(double precision, double precision, text), public.ride_ring_all(uuid) to authenticated;
