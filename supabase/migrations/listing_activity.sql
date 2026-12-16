-- One activity view across every page I run (QA BUG-075). The Studio lists my pages as cards, and each card opens its own dashboard;
-- with several pages, an order waiting on one of them or a new job application on another was only seen by opening each page.
-- Two read-only functions for the Studio's Activity section, for the pages where I am OWNER or ADMIN (not deleted ones):
--   my_listings_activity()      per page: what needs me now (orders waiting to be accepted, orders on the way, new applications, follow
--                               requests, required documents missing, rejected or expired) and the last 7 days (orders, delivered
--                               sales, recommendations, reviews up and down).
--   my_listings_feed(lim)       what happened lately on all of them, newest first, 30 days: orders, reviews, recommendations,
--                               applications, follow requests, document decisions. Names only where the page's team already sees them.
-- Safe to run more than once. Apply after commerce.sql, services.sql and the jobs tables (supabase/apply_all.sh does).
set search_path = public, extensions;

create or replace function public.my_listings_activity()
returns table (listing_id uuid, title text, kind text, status text, online boolean,
               orders_waiting int, orders_active int, applications_new int, follow_requests int, docs_attention int,
               orders_week int, sales_week int, recs_week int, reviews_up_week int, reviews_down_week int, last_activity timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  with mine as (
    select l.* from listings l join listing_members m on m.listing_id = l.id and m.profile_id = me() and m.role in ('OWNER', 'ADMIN')
    where l.status <> 'DELETED'),
  o as (
    select o.listing_id,
           count(*) filter (where o.status = 'PLACED' and o.accept_by > now()) waiting,
           count(*) filter (where o.status in ('ACCEPTED', 'READY', 'PICKED_UP', 'SHIPPED')) active,
           count(*) filter (where o.created_at > now() - interval '7 days' and o.status not in ('CANCELLED', 'REJECTED')) week,
           coalesce(sum(o.subtotal) filter (where o.status = 'DELIVERED' and coalesce(o.delivered_at, o.created_at) > now() - interval '7 days'), 0) sales,
           max(o.created_at) last_at
    from orders o where o.listing_id in (select id from mine) group by o.listing_id),
  a as (
    select j.listing_id, count(*) filter (where ap.status = 'APPLIED') n, max(ap.created_at) last_at
    from jobs j join applications ap on ap.job_id = j.id where j.listing_id in (select id from mine) group by j.listing_id),
  f as (select r.listing_id, count(*) n, max(r.created_at) last_at from listing_sync_requests r where r.listing_id in (select id from mine) group by r.listing_id),
  d as (
    select l.id listing_id, count(*) n
    from mine l join service_doc_rules r on r.service = l.service and r.required
    where not exists (select 1 from listing_documents x where x.listing_id = l.id and x.doc_type = r.doc_type
                        and x.status in ('VERIFIED', 'PENDING') and (x.expires_on is null or x.expires_on >= current_date))
    group by l.id),
  rc as (select r.listing_id, count(*) filter (where r.created_at > now() - interval '7 days') week, max(r.created_at) last_at
         from recommendations r where r.listing_id in (select id from mine) group by r.listing_id),
  rv as (select v.listing_id, count(*) filter (where v.vote > 0 and v.created_at > now() - interval '7 days') up,
                count(*) filter (where v.vote < 0 and v.created_at > now() - interval '7 days') down, max(v.created_at) last_at
         from reviews v where v.listing_id in (select id from mine) group by v.listing_id)
  select l.id, l.title, l.kind, l.status, l.online,
         coalesce(o.waiting, 0)::int, coalesce(o.active, 0)::int, coalesce(a.n, 0)::int, coalesce(f.n, 0)::int,
         -- documents only count where they hold the page back: an open go-live gate (launch_open_listings.sql) doesn't ask for them
         case when golive_open(l.kind) then 0 else coalesce(d.n, 0) end::int,
         coalesce(o.week, 0)::int, coalesce(o.sales, 0)::int, coalesce(rc.week, 0)::int, coalesce(rv.up, 0)::int, coalesce(rv.down, 0)::int,
         greatest(o.last_at, a.last_at, f.last_at, rc.last_at, rv.last_at)
  from mine l
  left join o on o.listing_id = l.id left join a on a.listing_id = l.id left join f on f.listing_id = l.id
  left join d on d.listing_id = l.id left join rc on rc.listing_id = l.id left join rv on rv.listing_id = l.id
  order by (coalesce(o.waiting, 0) + coalesce(a.n, 0) + coalesce(f.n, 0)) desc, greatest(o.last_at, a.last_at, f.last_at, rc.last_at, rv.last_at) desc nulls last, l.title
$$;

-- kind: ORDER (detail = status, amount = subtotal), REVIEW (amount = vote, detail = comment), RECOMMEND, APPLICATION (detail = job title),
-- FOLLOW_REQUEST, DOCUMENT (detail = status, label = the document). who: the person's name where the team already sees it on that screen.
create or replace function public.my_listings_feed(lim int default 30)
returns table (at timestamptz, listing_id uuid, listing_title text, kind text, ref uuid, who text, detail text, amount int)
language sql stable security definer set search_path = public, extensions as $$
  with mine as (
    select l.id, l.title from listings l join listing_members m on m.listing_id = l.id and m.profile_id = me() and m.role in ('OWNER', 'ADMIN')
    where l.status <> 'DELETED'),
  since as (select now() - interval '30 days' t)
  select * from (
    select o.created_at, o.listing_id, mine.title, 'ORDER'::text, o.id, coalesce(nullif(p.name, ''), 'A customer'), o.status, o.subtotal
    from orders o join mine on mine.id = o.listing_id join profiles p on p.id = o.buyer_id cross join since
    where o.created_at > since.t and (o.status <> 'CANCELLED' or o.cancelled_by = 'SHOP')
    union all
    select v.created_at, v.listing_id, mine.title, 'REVIEW', v.id, coalesce(nullif(p.name, ''), 'Someone'), left(v.comment, 140), v.vote::int
    from reviews v join mine on mine.id = v.listing_id join profiles p on p.id = v.author_id cross join since where v.created_at > since.t
    union all
    select r.created_at, r.listing_id, mine.title, 'RECOMMEND', null::uuid, coalesce(nullif(p.name, ''), 'A neighbour'), null, null
    from recommendations r join mine on mine.id = r.listing_id join profiles p on p.id = r.recommender_id cross join since where r.created_at > since.t
    union all
    select ap.created_at, j.listing_id, mine.title, 'APPLICATION', j.id, coalesce(nullif(p.name, ''), 'Someone'), j.title, null
    from applications ap join jobs j on j.id = ap.job_id join mine on mine.id = j.listing_id join profiles p on p.id = ap.applicant_id cross join since
    where ap.created_at > since.t and ap.status <> 'WITHDRAWN'
    union all
    select r.created_at, r.listing_id, mine.title, 'FOLLOW_REQUEST', null, coalesce(nullif(p.name, ''), 'Someone'), null, null
    from listing_sync_requests r join mine on mine.id = r.listing_id join profiles p on p.id = r.profile_id cross join since where r.created_at > since.t
    union all
    select coalesce(x.reviewed_at, x.updated_at), x.listing_id, mine.title, 'DOCUMENT', x.id, t.label, x.status, null
    from listing_documents x join mine on mine.id = x.listing_id join doc_types t on t.key = x.doc_type cross join since
    where x.status in ('VERIFIED', 'REJECTED', 'EXPIRED') and coalesce(x.reviewed_at, x.updated_at) > since.t
  ) s order by 1 desc limit greatest(1, least(coalesce(lim, 30), 100))
$$;

revoke execute on function public.my_listings_activity(), public.my_listings_feed(int) from public, anon;
grant execute on function public.my_listings_activity(), public.my_listings_feed(int) to authenticated;
