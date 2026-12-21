-- 2-wheeler delivery pricing (base price + per-km price) and guaranteed 3 km delivery ring radius.
-- Safe to run more than once. Apply after delivery_assignment.sql and catalogue_csv_bulk.sql (supabase/apply_all.sh does).
-- Note: guard_vehicle() only resets status to PENDING when kind, plate or docs change, so updating
-- base_price or per_km_price keeps an approved (ACTIVE) 2-wheeler online.
set search_path = public, extensions;

alter table public.vehicles add column if not exists base_price int;
alter table public.vehicles add column if not exists per_km_price int;

alter table public.vehicles drop constraint if exists vehicles_base_price_range;
alter table public.vehicles add constraint vehicles_base_price_range
  check (base_price is null or base_price between 0 and 5000);

alter table public.vehicles drop constraint if exists vehicles_per_km_price_range;
alter table public.vehicles add constraint vehicles_per_km_price_range
  check (per_km_price is null or per_km_price between 0 and 500);

-- Guarantee the delivery ring radius setting exists and defaults to 3 km (3000 m).
insert into public.settings (key, value) values ('delivery_radius_m', 3000)
on conflict (key) do nothing;

-- Ring online 2-wheeler (BIKE) delivery agents within delivery_radius_m (default 3 km = 3000 m)
-- when a business accepts an order and inserts a SEARCHING DELIVERY task.
create or replace function public.drivers_to_ring(p_task uuid) returns setof uuid
language sql stable security definer set search_path = public, extensions as $$
  select p.profile_id
  from public.tasks t
  join public.driver_presence p on p.online and p.kind = t.vehicle_kind and p.location is not null
  where t.id = p_task and t.status = 'SEARCHING'
    and p.profile_id <> t.requester_id
    and (t.only_riders is null or p.profile_id = any(t.only_riders))
    and p.updated_at > now() - interval '5 minutes'
    and st_dwithin(
      t.pickup,
      p.location,
      case when t.type = 'DELIVERY'
        then coalesce(public.setting('delivery_radius_m'), 3000)
        else coalesce(public.setting('ride_radius_m'), 5000)
      end
    )
  order by st_distance(t.pickup, p.location)
  limit 20
$$;
revoke execute on function public.drivers_to_ring(uuid) from public, anon, authenticated;
grant execute on function public.drivers_to_ring(uuid) to service_role;

-- Ensure push_tasks fires on every new DELIVERY task insert and when only_riders widens after exclusive timeout.
drop trigger if exists push_tasks on public.tasks;
create trigger push_tasks after insert or update of status, only_riders on public.tasks
  for each row execute function public.push_notify();
