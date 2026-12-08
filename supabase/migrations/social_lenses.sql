-- What the Feed and For you tabs show (UX restructure, 2026-11-09):
--   Feed: posts from people I'm synced with and pages I sync with, and my own. No strangers' public or nearby posts.
--   For you: only what my synced people recommend: posts they voted up (when at least 2 of them did, so one person's vote can't be
--            read off the list), and shops, pros and products they recommended or reviewed well. Counts only, never their names.
-- feed() stays as it was for older app builds.
-- Safe to run more than once. Apply after map_guardrails.sql (supabase/apply_all.sh does).
set search_path = public, extensions;

create or replace function public.feed_synced(before timestamptz default now(), lim int default 30)
returns table (id uuid, author_id uuid, author_name text, author_code text, listing_id uuid, listing_title text, body text, media jsonb, visibility text, area text,
               up int, down int, comments int, my_vote smallint, created_at timestamptz, synced boolean)
language sql stable security definer set search_path = public, extensions as $$
  select p.id, p.author_id, a.name, a.short_code, p.listing_id, l.title, p.body, p.media, p.visibility, p.area, p.up, p.down, p.comments,
         (select v.vote from post_votes v where v.post_id = p.id and v.profile_id = me()), p.created_at, synced(me(), p.author_id)
  from posts p join profiles a on a.id = p.author_id left join listings l on l.id = p.listing_id
  where me() is not null and p.created_at < coalesce(before, now()) and can_see_post(p)
    and (p.author_id = me() or synced(me(), p.author_id)
         or (p.listing_id is not null and exists (select 1 from listing_syncs s where s.profile_id = me() and s.listing_id = p.listing_id)))
  order by p.created_at desc
  limit greatest(1, least(coalesce(lim, 30), 100))
$$;

revoke all on function public.feed_synced(timestamptz, int) from public, anon;
grant execute on function public.feed_synced(timestamptz, int) to authenticated;
