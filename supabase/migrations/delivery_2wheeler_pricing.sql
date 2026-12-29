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
-- (The canonical drivers_to_ring function lives in migrations/ring_drivers.sql.)
insert into public.settings (key, value) values ('delivery_radius_m', 3000)
on conflict (key) do nothing;

-- Ensure push_tasks fires on every new DELIVERY task insert, when only_riders widens after exclusive timeout,
-- and when wave_sent expands to Wave 2/3.
drop trigger if exists push_tasks on public.tasks;
create trigger push_tasks after insert or update of status, only_riders, wave_sent on public.tasks
  for each row execute function public.push_notify();
