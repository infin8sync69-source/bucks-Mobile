-- The Home map's overview (pilot feedback: "Map overall view as default, where all businesses and services are registered").
-- Every live page I may see, with its coordinates, in one call, so the map can open framed on all of them instead of on me.
-- search_listings stays the nearby search (50 km at most); this has no distance limit and no query.
-- The same rules as search_listings: live pages only, nobody blocked either way, screened pages hidden unless they are mine or I
-- help run them. Skill pages carry the blurred point security_hardening.sql stores in listings.location, never the exact one.
-- Signed out: nothing. Read-only and additive.
create or replace function public.map_overview(lim int default 300)
returns table (id uuid, kind text, title text, category text, description text, photo_url text, area text, online boolean,
               trust_up int, trust_down int, details jsonb, type_key text, owner_id uuid, owner_name text,
               lat double precision, lng double precision)
language sql stable security definer set search_path = public, extensions as $$
  with screened as (select s.kind, s.ref from public.search_screened() s)
  select l.id, l.kind, l.title, l.category, l.description, l.photo_url, l.area, l.online, l.trust_up, l.trust_down, l.details,
         l.type_key, l.owner_id, coalesce(nullif(o.name, ''), 'Bucks member'),
         st_y(l.location::geometry), st_x(l.location::geometry)
  from listings l join profiles o on o.id = l.owner_id
  where public.me() is not null
    and l.status = 'LIVE' and l.location is not null and l.kind <> 'DRIVER'
    and not public.blocked_between(public.me(), l.owner_id)
    and (not exists (select 1 from screened s where s.kind = 'LISTING' and s.ref = l.id) or l.owner_id = public.me() or public.listing_role(l.id) is not null)
  order by l.online desc, public.search_trust(l.trust_up, l.trust_down) desc, l.id
  limit greatest(1, least(coalesce(lim, 300), 500))
$$;

revoke execute on function public.map_overview(int) from public, anon;
grant execute on function public.map_overview(int) to authenticated;
