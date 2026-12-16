-- Parity and Home activity fixes:
--   1. reply_to_moment (updated in supabase/schema.sql to obey single-definition rule)
--   2. my_listings_activity (updated in supabase/migrations/listing_activity.sql to exclude expired PLACED orders)
--   3. my_presence_status: lets the client align OnlineFab / driver presence strictly with fresh active server presence on launch.
set search_path = public, extensions;

create or replace function public.my_presence_status()
returns table (online boolean, vehicle_id uuid, kind text)
language sql stable security definer set search_path = public, extensions as $$
  select p.online and p.updated_at > now() - make_interval(secs => dispatch_cfg('claim_fresh_seconds', 180)::double precision),
         p.vehicle_id, p.kind
  from public.driver_presence p
  join public.vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
  where p.profile_id = public.me()
$$;

revoke execute on function public.my_presence_status() from public, anon;
grant execute on function public.my_presence_status() to authenticated;
