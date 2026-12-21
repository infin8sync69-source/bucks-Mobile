-- Notification track for newly onboarded businesses and newly added products/services.
-- Writes both an auditable alert batch row (public.business_alert_events) and individual user alerts
-- (public.notifications via public.push_note), respecting per-user notify preferences and a 60-minute
-- anti-spam cooldown per shop for bulk product uploads / CSV imports.
--
-- Safe to run more than once. Registered in supabase/apply_all.sh after pro_razorpay.sql.
set search_path = public, extensions;

insert into public.settings (key, value) values
  ('local_alert_radius_m', 5000),        -- notify users within 5 km of the business
  ('product_alert_cooldown_min', 60)     -- group rapid product additions into at most 1 alert/hour per shop
on conflict (key) do nothing;

alter table public.user_settings alter column notify set default
  '{"messages": true, "sync_requests": true, "moments": true, "comments": true, "orders": true, "tasks": true, "my_orders": true, "my_trips": true, "offers": false, "new_businesses": true, "new_products": true}';

-- Auditable notification track: one row per alert broadcast batch.
create table if not exists public.business_alert_events (
  id               uuid primary key default public.uuid_v7(),
  event_kind       text not null check (event_kind in ('NEW_BUSINESS', 'NEW_PRODUCT')),
  listing_id       uuid not null references public.listings on delete cascade,
  item_id          uuid references public.items on delete set null,
  title            text not null,
  body             text not null default '',
  recipients_count int  not null default 0,
  created_at       timestamptz not null default now()
);
create unique index if not exists business_alert_once_uq
  on public.business_alert_events (event_kind, listing_id)
  where event_kind = 'NEW_BUSINESS';
create index if not exists business_alert_cooldown_idx
  on public.business_alert_events (listing_id, event_kind, created_at desc);

alter table public.business_alert_events enable row level security;
revoke all on public.business_alert_events from public, anon, authenticated;
drop policy if exists business_alert_staff_read on public.business_alert_events;
create policy business_alert_staff_read on public.business_alert_events
  for select to authenticated using (public.is_staff());
grant select on public.business_alert_events to authenticated;

-- ---------- Trigger 1: New Business Onboarded (first time listing goes LIVE) ----------
create or replace function public.notify_new_business()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare
  radius_m double precision := coalesce(public.setting('local_alert_radius_m'), 5000);
  title_txt text;
  body_txt  text;
  sent_cnt  int := 0;
  u_id      uuid;
begin
  if new.kind not in ('BUSINESS', 'SKILL') or new.status <> 'LIVE' then return null; end if;
  if tg_op = 'UPDATE' and old.status = 'LIVE' then return null; end if;

  -- Dedupe: alert neighbors only the first time this business goes LIVE.
  if exists (select 1 from public.business_alert_events where event_kind = 'NEW_BUSINESS' and listing_id = new.id) then
    return null;
  end if;

  title_txt := 'New on Bucks: ' || left(new.title, 70);
  body_txt := trim(both ' ·' from coalesce(nullif(new.category, ''), 'Local business') ||
    case when coalesce(new.area, '') <> '' then ' · ' || new.area else '' end ||
    ' is now open near you.');

  if new.location is not null then
    for u_id in
      select p.id
        from public.profiles p
        left join public.user_settings s on s.profile_id = p.id
       where p.id <> new.owner_id
         and p.home is not null
         and st_dwithin(p.home, new.location, radius_m)
         and coalesce((s.notify->>'new_businesses')::boolean, true)
         and not exists (select 1 from public.blocks b where (b.blocker_id = p.id and b.blocked_id = new.owner_id) or (b.blocker_id = new.owner_id and b.blocked_id = p.id))
       order by st_distance(p.home, new.location) asc
       limit 200
    loop
      perform public.push_note(u_id, 'NEW_BUSINESS', title_txt, body_txt, 'listing/' || new.id);
      sent_cnt := sent_cnt + 1;
    end loop;
  end if;

  insert into public.business_alert_events (event_kind, listing_id, title, body, recipients_count)
  values ('NEW_BUSINESS', new.id, title_txt, body_txt, sent_cnt)
  on conflict do nothing;

  return null;
end $$;

drop trigger if exists zz_notify_new_business on public.listings;
create trigger zz_notify_new_business
  after insert or update of status on public.listings
  for each row execute function public.notify_new_business();

-- ---------- Trigger 2: New Product / Service Added (with 60-min anti-spam cooldown per shop) ----------
create or replace function public.notify_new_product()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare
  radius_m     double precision := coalesce(public.setting('local_alert_radius_m'), 5000);
  cooldown_min int := coalesce(public.setting('product_alert_cooldown_min')::int, 60);
  shop         record;
  title_txt    text;
  body_txt     text;
  sent_cnt     int := 0;
  u_id         uuid;
begin
  if not coalesce(new.available, true) then return null; end if;

  select l.id, l.owner_id, l.title, l.status, l.kind, l.location, l.area
    into shop
    from public.listings l
   where l.id = new.listing_id;

  if not found or shop.status <> 'LIVE' or shop.kind not in ('BUSINESS', 'SKILL') then return null; end if;

  -- Cooldown guard: bulk CSV / multi-item adds send 1 crisp grouped notification per shop per hour.
  if exists (
    select 1 from public.business_alert_events
     where listing_id = shop.id
       and event_kind = 'NEW_PRODUCT'
       and created_at > now() - make_interval(mins => greatest(cooldown_min, 5))
  ) then
    return null;
  end if;

  title_txt := left(shop.title, 50) || ' added new ' || case when new.kind = 'SERVICE' then 'services' else 'products' end;
  body_txt := left(new.name, 80) ||
    case when new.price > 0 then ' (₹' || new.price || ')' else '' end ||
    ' — tap to explore.';

  for u_id in
    select distinct uid from (
      -- Previous buyers of this shop (even if slightly outside radius)
      select o.buyer_id as uid
        from public.orders o
       where o.listing_id = shop.id
      union
      -- Nearby neighbors within radius
      select p.id as uid
        from public.profiles p
       where shop.location is not null
         and p.home is not null
         and st_dwithin(p.home, shop.location, radius_m)
    ) cand
    left join public.user_settings s on s.profile_id = cand.uid
    where cand.uid <> shop.owner_id
      and coalesce((s.notify->>'new_products')::boolean, true)
      and not exists (select 1 from public.blocks b where (b.blocker_id = cand.uid and b.blocked_id = shop.owner_id) or (b.blocker_id = shop.owner_id and b.blocked_id = cand.uid))
    limit 200
  loop
    perform public.push_note(u_id, 'NEW_PRODUCT', title_txt, body_txt, 'listing/' || shop.id);
    sent_cnt := sent_cnt + 1;
  end loop;

  insert into public.business_alert_events (event_kind, listing_id, item_id, title, body, recipients_count)
  values ('NEW_PRODUCT', shop.id, new.id, title_txt, body_txt, sent_cnt);

  return null;
end $$;

drop trigger if exists zz_notify_new_product on public.items;
create trigger zz_notify_new_product
  after insert on public.items
  for each row execute function public.notify_new_product();

-- Staff / monitoring RPC to inspect the notification track.
create or replace function public.business_alert_track(p_lim int default 50)
returns table (
  id uuid,
  event_kind text,
  listing_id uuid,
  listing_title text,
  title text,
  body text,
  recipients_count int,
  created_at timestamptz
)
language sql stable security definer set search_path = public, extensions as $$
  select e.id, e.event_kind, e.listing_id, l.title, e.title, e.body, e.recipients_count, e.created_at
    from public.business_alert_events e
    join public.listings l on l.id = e.listing_id
   where public.is_staff()
   order by e.created_at desc
   limit greatest(1, least(coalesce(p_lim, 50), 200))
$$;

revoke execute on function public.notify_new_business(), public.notify_new_product() from public, anon, authenticated;
revoke execute on function public.business_alert_track(int) from public, anon;
grant execute on function public.business_alert_track(int) to authenticated;
