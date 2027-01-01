-- Who recommended a post (pilot feedback: "an option to see the people who recommended a post").
-- The same rule as explore_v2's "Shafeeq and 20 others recommended": only adults I sync with are named; everyone else stays a
-- count (posts.up). An under-18 viewer gets no names (count only, as explore shows them). Nothing for a post I can't see, for someone blocked either way, or when signed out. Read-only and additive.
create or replace function public.post_recommenders(p_post uuid, lim int default 100)
returns table (id uuid, name text, short_code text, photo_url text)
language sql stable security definer set search_path = public, extensions as $$
  with mine as (
    select x.pid from (select case when s.requester_id = me() then s.addressee_id else s.requester_id end pid
                       from syncs s where s.status = 'ACCEPTED' and me() in (s.requester_id, s.addressee_id)) x
    where not is_minor(x.pid)
  )
  select pr.id, pr.name, pr.short_code, pr.photo_url
  from posts p
  join post_votes v on v.post_id = p.id and v.vote = 1
  join mine on mine.pid = v.profile_id
  join profiles pr on pr.id = v.profile_id
  where me() is not null and not is_minor(me()) and p.id = p_post and can_see_post(p) and not blocked_between(me(), pr.id)
  order by pr.name, pr.id
  limit greatest(1, least(coalesce(lim, 100), 200))
$$;

revoke execute on function public.post_recommenders(uuid, int) from public, anon;
grant execute on function public.post_recommenders(uuid, int) to authenticated;
