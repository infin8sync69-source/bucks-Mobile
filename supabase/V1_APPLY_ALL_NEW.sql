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
-- In-app 1:1 audio & video calling signaling for Bucks Mobile (LiveKit rooms).
-- Safe to run more than once. Apply after delivery_2wheeler_pricing.sql (supabase/apply_all.sh does).
set search_path = public, extensions;

create table if not exists public.calls (
  id              uuid primary key default public.uuid_v7(),
  conversation_id uuid not null references public.conversations on delete cascade,
  caller_id       uuid not null references public.profiles on delete cascade,
  callee_id       uuid not null references public.profiles on delete cascade,
  kind            text not null default 'AUDIO' check (kind in ('AUDIO', 'VIDEO')),
  room_name       text not null unique,
  status          text not null default 'RINGING'
                  check (status in ('RINGING', 'ANSWERED', 'DECLINED', 'MISSED', 'ENDED', 'BUSY')),
  created_at      timestamptz not null default now(),
  answered_at     timestamptz,
  ended_at        timestamptz,
  check (caller_id <> callee_id)
);

create index if not exists calls_callee_ring_idx on public.calls (callee_id, status, created_at desc);
create index if not exists calls_caller_idx on public.calls (caller_id, created_at desc);

alter table public.calls enable row level security;
revoke all on public.calls from public, anon;

drop policy if exists calls_read on public.calls;
create policy calls_read on public.calls for select to authenticated
  using (caller_id = public.me() or callee_id = public.me());

-- All writes go through SECURITY DEFINER RPCs so block / membership / safety rules are enforced.
revoke insert, update, delete on public.calls from authenticated;

-- Ensure Realtime delivers call inserts/updates to both participants.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'calls') then
    alter publication supabase_realtime add table public.calls;
  end if;
end $$;

-- Start a 1:1 call inside an existing conversation (DIRECT synced chat or active LISTING chat).
create or replace function public.start_call(p_conversation uuid, p_kind text default 'AUDIO')
returns public.calls
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  k text := upper(coalesce(p_kind, 'AUDIO'));
  other uuid;
  c public.calls;
begin
  if my is null then raise exception 'not signed in'; end if;
  if k not in ('AUDIO', 'VIDEO') then raise exception 'invalid call kind'; end if;
  if not exists (select 1 from conversation_members where conversation_id = p_conversation and profile_id = my) then
    raise exception 'conversation not found';
  end if;
  select profile_id into other
    from conversation_members
   where conversation_id = p_conversation and profile_id <> my
   order by case when role = 'ADMIN' then 0 else 1 end
   limit 1;
  if other is null then raise exception 'no recipient found in this conversation'; end if;
  if exists (select 1 from blocks where (blocker_id = my and blocked_id = other) or (blocker_id = other and blocked_id = my)) then
    raise exception 'you cannot call this person';
  end if;

  -- Close stale ringing attempts from this caller older than 60s.
  update calls set status = 'MISSED', ended_at = now()
   where caller_id = my and status = 'RINGING' and created_at < now() - interval '60 seconds';

  insert into calls (conversation_id, caller_id, callee_id, kind, room_name, status)
  values (p_conversation, my, other, k, 'bucks-' || replace(public.uuid_v7()::text, '-', ''), 'RINGING')
  returning * into c;
  return c;
end $$;

create or replace function public.answer_call(p_call uuid)
returns public.calls
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  c public.calls;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into c from calls where id = p_call for update;
  if not found or c.callee_id <> my then raise exception 'call not found'; end if;
  if c.status <> 'RINGING' then raise exception 'call is already %', lower(c.status); end if;
  update calls set status = 'ANSWERED', answered_at = now() where id = p_call returning * into c;
  return c;
end $$;

create or replace function public.end_call(p_call uuid, p_status text default 'ENDED')
returns public.calls
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  st text := upper(coalesce(p_status, 'ENDED'));
  c public.calls;
begin
  if my is null then raise exception 'not signed in'; end if;
  if st not in ('DECLINED', 'MISSED', 'ENDED', 'BUSY') then st := 'ENDED'; end if;
  select * into c from calls where id = p_call for update;
  if not found or (c.caller_id <> my and c.callee_id <> my) then raise exception 'call not found'; end if;
  if c.status in ('DECLINED', 'MISSED', 'ENDED', 'BUSY') then return c; end if;
  update calls set status = st, ended_at = now() where id = p_call returning * into c;
  return c;
end $$;

revoke execute on function public.start_call(uuid, text), public.answer_call(uuid), public.end_call(uuid, text) from public, anon;
grant execute on function public.start_call(uuid, text), public.answer_call(uuid), public.end_call(uuid, text) to authenticated;
-- Bucks Pro Membership & Razorpay Standard Checkout:
--   * Everyone has full Bucks Pro access FREE for their first 100 orders (shop orders + driver rides/deliveries + fleet bookings).
--   * After 100 orders, monthly subscription applies: ₹499/mo · ₹2,499/6 mo (Save 16%) · ₹4,499/12 mo (Save 25%).
--   * Single unified plan covers Businesses, Services & attaching Vehicles.
-- Safe to run more than once. Registered in supabase/apply_all.sh after calls.sql.
set search_path = public, extensions;

-- ---------- prerequisites from billing.sql (safe if billing.sql is not applied on live yet) ----------
create table if not exists public.billing_config (key text primary key, value text not null);
alter table public.billing_config enable row level security;
revoke all on public.billing_config from public, anon, authenticated;
create or replace function public.billing_ist_day(t timestamptz) returns text
language sql stable set search_path = public, extensions as $$
  select to_char(t at time zone 'Asia/Kolkata', 'FMDD Mon YYYY')
$$;

-- ---------- configurable toggle & free quota ----------
insert into public.billing_config (key, value) values
  ('enforce_pro_gate', 'off'),   -- 'off': no upfront block or payment nag; notify automatically after 100 orders
  ('free_orders_limit', '100')   -- every user gets full Pro access free up to this many orders
on conflict (key) do update set value = case
  when billing_config.key = 'enforce_pro_gate' then excluded.value
  else billing_config.value
end;

-- ---------- Pro membership plans (GST included, paise) ----------
create table if not exists public.pro_plans (
  code         text primary key,
  track        text not null default 'BUSINESS' check (track in ('BUSINESS', 'BIKE')),
  label        text not null,
  months       int  not null check (months in (1, 3, 6, 12)),
  price_paise  int  not null check (price_paise > 0),
  badge        text,
  sort_order   int  not null default 0,
  active       boolean not null default true
);
alter table public.pro_plans add column if not exists track text not null default 'BUSINESS';

alter table public.pro_plans enable row level security;
revoke all on public.pro_plans from public, anon;
drop policy if exists pro_plans_read on public.pro_plans;
create policy pro_plans_read on public.pro_plans for select to authenticated using (active = true);
grant select on public.pro_plans to authenticated;

insert into public.pro_plans (code, track, label, months, price_paise, badge, sort_order, active) values
  ('PRO_1M',   'BUSINESS', '1 month',   1,  49900, null,                     1, true),
  ('PRO_6M',   'BUSINESS', '6 months',  6, 249900, 'Save 16% · Popular',     2, true),
  ('PRO_12M',  'BUSINESS', '12 months', 12, 449900, 'Save 25% · Best value', 3, true),
  ('BIKE_1M',  'BIKE',     '1 month',   1,  19900, null,                     4, true),
  ('BIKE_6M',  'BIKE',     '6 months',  6,  99900, 'Save 16% · Popular',     5, true),
  ('BIKE_12M', 'BIKE',     '12 months', 12, 179900, 'Save 25% · Best value', 6, true)
on conflict (code) do update set
  track = excluded.track,
  label = excluded.label,
  months = excluded.months,
  price_paise = excluded.price_paise,
  badge = excluded.badge,
  sort_order = excluded.sort_order,
  active = excluded.active;

-- ---------- Account-level Pro memberships (one row per profile per track: BUSINESS / BIKE) ----------
create table if not exists public.pro_memberships (
  profile_id       uuid not null references public.profiles on delete cascade,
  track            text not null default 'BUSINESS' check (track in ('BUSINESS', 'BIKE')),
  plan_code        text not null references public.pro_plans,
  status           text not null default 'ACTIVE' check (status in ('ACTIVE', 'EXPIRED')),
  is_trial         boolean not null default false,
  trial_claimed_at timestamptz,
  valid_from       timestamptz not null default now(),
  valid_till       timestamptz not null,
  last_order_id    text,
  last_payment_id  text,
  updated_at       timestamptz not null default now(),
  primary key (profile_id, track)
);

-- Upgrade path if an older single-PK pro_memberships table already exists.
do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'pro_memberships' and column_name = 'track') then
    alter table public.pro_memberships add column track text not null default 'BUSINESS';
    alter table public.pro_memberships drop constraint if exists pro_memberships_pkey;
    alter table public.pro_memberships add primary key (profile_id, track);
  end if;
end $$;
alter table public.pro_memberships add column if not exists is_trial boolean not null default false;
alter table public.pro_memberships add column if not exists trial_claimed_at timestamptz;

alter table public.pro_memberships enable row level security;
revoke all on public.pro_memberships from public, anon;
drop policy if exists pro_memberships_read on public.pro_memberships;
create policy pro_memberships_read on public.pro_memberships for select to authenticated
  using (profile_id = public.me());
grant select on public.pro_memberships to authenticated;
revoke insert, update, delete on public.pro_memberships from authenticated;

-- ---------- Razorpay Orders ledger ----------
create table if not exists public.pro_orders (
  order_id     text primary key,                            -- Razorpay order_...
  profile_id   uuid not null references public.profiles on delete cascade,
  plan_code    text not null references public.pro_plans,
  amount_paise int  not null check (amount_paise > 0),
  currency     text not null default 'INR',
  status       text not null default 'CREATED' check (status in ('CREATED', 'PAID', 'FAILED')),
  payment_id   text,
  signature    text,
  paid_at      timestamptz,
  created_at   timestamptz not null default now()
);
create index if not exists pro_orders_profile_idx on public.pro_orders (profile_id, created_at desc);
alter table public.pro_orders enable row level security;
revoke all on public.pro_orders from public, anon;
drop policy if exists pro_orders_read on public.pro_orders;
create policy pro_orders_read on public.pro_orders for select to authenticated
  using (profile_id = public.me());
grant select on public.pro_orders to authenticated;
revoke insert, update, delete on public.pro_orders from authenticated;

-- ---------- helpers ----------
create or replace function public.pro_free_orders_limit() returns int
language sql stable security definer set search_path = public, extensions as $$
  select greatest(0, coalesce(nullif((select value from public.billing_config where key = 'free_orders_limit'), '')::int, 100))
$$;

create or replace function public.pro_orders_used(p_profile uuid default public.me()) returns int
language sql stable security definer set search_path = public, extensions as $$
  with target as (select coalesce(p_profile, public.me()) as uid)
  select case
    when (select uid from target) is null then 0
    else (
      select count(*)::int
        from public.orders o
        join public.listings l on l.id = o.listing_id
       where l.owner_id = (select uid from target)
         and o.status not in ('REJECTED', 'CANCELLED')
    ) + (
      select count(*)::int
        from public.tasks t
       where t.driver_id = (select uid from target)
         and t.status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS', 'COMPLETED', 'PAID')
         and (
           t.order_id is null
           or not exists (
             select 1 from public.orders o2
             join public.listings l2 on l2.id = o2.listing_id
             where o2.id = t.order_id and l2.owner_id = (select uid from target)
           )
         )
    ) + (
      select count(*)::int
        from public.bookings b
       where (b.owner_id = (select uid from target) or b.driver_id = (select uid from target))
         and b.status in ('BOOKED', 'IN_PROGRESS', 'COMPLETED')
    )
  end
$$;

create or replace function public.pro_has_paid(p_profile uuid default public.me(), p_track text default 'BUSINESS') returns boolean
language sql stable security definer set search_path = public, extensions as $$
  with target as (select coalesce(p_profile, public.me()) as uid)
  select exists (
    select 1 from public.pro_memberships m
     where m.profile_id = (select uid from target)
       and m.track in ('BUSINESS', upper(coalesce(p_track, 'BUSINESS')))
       and m.status = 'ACTIVE'
       and m.valid_till > now()
       and not m.is_trial
  )
$$;

create or replace function public.is_pro(p_profile uuid default public.me(), p_track text default 'BUSINESS') returns boolean
language sql stable security definer set search_path = public, extensions as $$
  with target as (select coalesce(p_profile, public.me()) as uid)
  select case
    when (select uid from target) is null then false
    else public.pro_has_paid((select uid from target), p_track)
         or public.pro_orders_used((select uid from target)) < public.pro_free_orders_limit()
  end
$$;

create or replace function public.pro_gate_on() returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select value from public.billing_config where key = 'enforce_pro_gate'), 'on') = 'on'
$$;

drop function if exists public.my_pro_status();
create or replace function public.my_pro_status()
returns table (
  is_pro boolean,
  is_trial boolean,
  trial_eligible boolean,
  plan_code text,
  plan_label text,
  valid_from timestamptz,
  valid_till timestamptz,
  days_left int,
  bike_pro boolean,
  bike_plan_code text,
  bike_plan_label text,
  bike_valid_till timestamptz,
  bike_days_left int,
  orders_used int,
  free_orders_limit int,
  orders_remaining int,
  subscription_required boolean,
  paid_active boolean
)
language sql stable security definer set search_path = public, extensions as $$
  with me_row as (select public.me() as uid),
  stats as (
    select r.uid,
           coalesce(public.pro_orders_used(r.uid), 0) as used,
           public.pro_free_orders_limit() as lim,
           coalesce(public.pro_has_paid(r.uid, 'BUSINESS'), false) as paid
      from me_row r
  ),
  biz as (
    select m.plan_code, p.label, m.valid_from, m.valid_till
      from public.pro_memberships m
      join public.pro_plans p on p.code = m.plan_code
      join me_row r on r.uid = m.profile_id
     where m.track = 'BUSINESS'
       and m.status = 'ACTIVE'
       and m.valid_till > now()
       and not m.is_trial
     order by m.valid_till desc
     limit 1
  ),
  resolved as (
    select s.uid,
           s.used,
           s.lim,
           s.paid,
           (s.uid is not null and (s.paid or s.used < s.lim)) as pro_ok,
           case
             when s.paid then (select plan_code from biz limit 1)
             when s.uid is not null and s.used < s.lim then 'FREE_100'
             else null
           end as r_code,
           case
             when s.paid then (select label from biz limit 1)
             when s.uid is not null and s.used < s.lim then format('Free up to %s orders', s.lim)
             else null
           end as r_label,
           case when s.paid then (select valid_from from biz limit 1) else null end as r_from,
           case when s.paid then (select valid_till from biz limit 1) else null end as r_till,
           case
             when s.paid then coalesce((select greatest(0, ceil(extract(epoch from (valid_till - now())) / 86400.0)::int) from biz limit 1), 0)
             else 0
           end as r_days
      from stats s
  )
  select pro_ok,
         false,
         false,
         r_code,
         r_label,
         r_from,
         r_till,
         r_days,
         pro_ok,
         r_code,
         r_label,
         r_till,
         r_days,
         used,
         lim,
         greatest(0, lim - used),
         (uid is not null and used >= lim and not paid),
         paid
    from resolved
$$;

-- Legacy compatibility RPC for older clients: everyone already has Pro free up to 100 orders without claiming a trial.
create or replace function public.claim_pro_trial()
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  used int;
  lim int := public.pro_free_orders_limit();
begin
  if my is null then raise exception 'not signed in'; end if;
  used := public.pro_orders_used(my);
  if used >= lim and not public.pro_has_paid(my, 'BUSINESS') then
    raise exception 'Free limit of % orders reached. Subscribe to Bucks Pro (₹499/mo · 6 & 12 month packages) to continue.', lim;
  end if;
  return jsonb_build_object(
    'ok', true,
    'is_trial', false,
    'track', 'BUSINESS',
    'plan_code', 'FREE_100',
    'plan_label', format('Free up to %s orders', lim),
    'valid_till', null,
    'orders_used', used,
    'free_orders_limit', lim
  );
end $$;

-- Called ONLY by service_role (razorpay-verify-payment / razorpay-webhook). Idempotent.
create or replace function public.pro_activate_order(
  p_order_id text,
  p_payment_id text,
  p_signature text default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  o public.pro_orders;
  plan public.pro_plans;
  existing public.pro_memberships;
  base_ts timestamptz;
  new_till timestamptz;
  label_txt text;
begin
  select * into o from public.pro_orders where order_id = p_order_id for update;
  if not found then raise exception 'order not found'; end if;

  select * into plan from public.pro_plans where code = o.plan_code;
  if not found then raise exception 'plan not found'; end if;

  if o.status = 'PAID' then
    select * into existing from public.pro_memberships where profile_id = o.profile_id and track = plan.track;
    return jsonb_build_object('already_paid', true, 'track', plan.track, 'valid_till', existing.valid_till, 'plan_code', existing.plan_code, 'plan_label', plan.label);
  end if;

  select * into existing from public.pro_memberships where profile_id = o.profile_id and track = plan.track for update;
  base_ts := case when found and existing.valid_till > now() then existing.valid_till else now() end;
  new_till := base_ts + make_interval(months => plan.months);

  update public.pro_orders
     set status = 'PAID',
         payment_id = coalesce(p_payment_id, payment_id),
         signature = coalesce(p_signature, signature),
         paid_at = now()
   where order_id = p_order_id;

  insert into public.pro_memberships (profile_id, track, plan_code, status, is_trial, valid_from, valid_till, last_order_id, last_payment_id, updated_at)
  values (o.profile_id, plan.track, o.plan_code, 'ACTIVE', false, coalesce(existing.valid_from, now()), new_till, p_order_id, p_payment_id, now())
  on conflict (profile_id, track) do update set
    plan_code = excluded.plan_code,
    status = 'ACTIVE',
    is_trial = false,
    valid_till = excluded.valid_till,
    last_order_id = excluded.last_order_id,
    last_payment_id = excluded.last_payment_id,
    updated_at = now();

  label_txt := 'Bucks Pro';
  perform push_note(
    o.profile_id,
    'PRO',
    label_txt || ' activated!',
    format('Valid till %s. Check your Bucks Pro ID licence card anytime.', public.billing_ist_day(new_till)),
    'bucks-id'
  );

  return jsonb_build_object('already_paid', false, 'track', plan.track, 'valid_till', new_till, 'plan_code', o.plan_code, 'plan_label', plan.label);
end $$;

-- ---------- 100-order milestone notification log (deduped per profile) ----------
create table if not exists public.pro_limit_notices (
  profile_id  uuid primary key references public.profiles on delete cascade,
  orders_used int  not null default 0,
  notified_at timestamptz not null default now()
);
alter table public.pro_limit_notices enable row level security;
revoke all on public.pro_limit_notices from public, anon, authenticated;

-- ---------- HARD SERVER-SIDE ENFORCEMENT & POST-100 NOTIFICATION ----------
create or replace function public.pro_maybe_notify_limit(p_profile uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare
  used int;
  lim  int := public.pro_free_orders_limit();
begin
  if p_profile is null or public.pro_has_paid(p_profile, 'BUSINESS') then return; end if;
  used := public.pro_orders_used(p_profile);
  if used < lim then return; end if;
  insert into public.pro_limit_notices (profile_id, orders_used, notified_at)
  values (p_profile, used, now())
  on conflict (profile_id) do nothing;
  if found then
    insert into public.notifications (profile_id, kind, title, body, route)
    values (
      p_profile,
      'PRO',
      '100 orders milestone reached',
      format('You have completed %s orders on Bucks. Your Bucks Pro monthly subscription starts from here.', lim),
      'bucks-id'
    );
  end if;
end $$;
revoke all on function public.pro_maybe_notify_limit(uuid) from public, anon, authenticated;

create or replace function public.on_order_pro_limit() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare v_owner uuid;
begin
  if new.status not in ('REJECTED', 'CANCELLED') then
    select owner_id into v_owner from public.listings where id = new.listing_id;
    perform public.pro_maybe_notify_limit(v_owner);
  end if;
  return null;
end $$;
drop trigger if exists zz_order_pro_limit on public.orders;
create trigger zz_order_pro_limit after insert or update of status on public.orders
  for each row execute function public.on_order_pro_limit();

create or replace function public.on_task_pro_limit() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.driver_id is not null and new.status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS', 'COMPLETED', 'PAID') then
    perform public.pro_maybe_notify_limit(new.driver_id);
  end if;
  return null;
end $$;
drop trigger if exists zz_task_pro_limit on public.tasks;
create trigger zz_task_pro_limit after insert or update of status, driver_id on public.tasks
  for each row execute function public.on_task_pro_limit();

create or replace function public.on_booking_pro_limit() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.status in ('BOOKED', 'IN_PROGRESS', 'COMPLETED') then
    perform public.pro_maybe_notify_limit(new.owner_id);
    if new.driver_id is distinct from new.owner_id then
      perform public.pro_maybe_notify_limit(new.driver_id);
    end if;
  end if;
  return null;
end $$;
drop trigger if exists zz_booking_pro_limit on public.bookings;
create trigger zz_booking_pro_limit after insert or update of status, owner_id, driver_id on public.bookings
  for each row execute function public.on_booking_pro_limit();

create or replace function public.enforce_pro_for_listing()
returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user = 'authenticated'
     and public.pro_gate_on()
     and new.kind in ('BUSINESS', 'SKILL')
     and not public.is_pro(new.owner_id, 'BUSINESS') then
    raise exception 'Free limit of % orders reached. Subscribe to Bucks Pro (₹499/mo · 6 & 12 month packages) to list a business.', public.pro_free_orders_limit();
  end if;
  return new;
end $$;
drop trigger if exists aa_enforce_pro_listing on public.listings;
create trigger aa_enforce_pro_listing before insert on public.listings
  for each row execute function public.enforce_pro_for_listing();

create or replace function public.enforce_pro_for_vehicle()
returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user = 'authenticated'
     and public.pro_gate_on()
     and not public.is_pro(new.owner_id, 'BUSINESS') then
    raise exception 'Free limit of % orders reached. Subscribe to Bucks Pro (₹499/mo · 6 & 12 month packages) to attach a vehicle.', public.pro_free_orders_limit();
  end if;
  return new;
end $$;
drop trigger if exists aa_enforce_pro_vehicle on public.vehicles;
create trigger aa_enforce_pro_vehicle before insert on public.vehicles
  for each row execute function public.enforce_pro_for_vehicle();

-- ---------- grants ----------
revoke execute on function public.pro_activate_order(text, text, text), public.pro_orders_used(uuid), public.pro_has_paid(uuid, text), public.pro_maybe_notify_limit(uuid), public.on_order_pro_limit(), public.on_task_pro_limit(), public.on_booking_pro_limit(), public.enforce_pro_for_listing(), public.enforce_pro_for_vehicle() from public, anon, authenticated;
grant execute on function public.pro_activate_order(text, text, text), public.pro_orders_used(uuid), public.pro_has_paid(uuid, text) to service_role;
revoke execute on function public.is_pro(uuid, text), public.pro_gate_on(), public.pro_free_orders_limit(), public.my_pro_status(), public.claim_pro_trial() from public, anon;
grant execute on function public.is_pro(uuid, text), public.pro_gate_on(), public.pro_free_orders_limit(), public.my_pro_status() to authenticated, service_role;
grant execute on function public.claim_pro_trial() to authenticated;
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
  if not coalesce(new.in_stock, true) then return null; end if;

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

-- ============================================================================
-- 5. Per-vehicle custom pricing + Bike/Auto/Cab ride picker + full local addresses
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

-- ============================================================================
-- 6. Unified Single Pro Subscription (₹499/mo · ₹2,499/6 mo · ₹4,499/12 mo)
--    + https://razorpay.me/@buckstech direct payment link & webhook matcher
-- ============================================================================
-- (Removed duplicate section 6 Pro re-definitions so canonical Section 3 above applies cleanly once.)
alter table public.pro_plans add column if not exists payment_url text;

insert into public.pro_plans (code, track, label, months, price_paise, badge, sort_order, active, payment_url) values
  ('PRO_1M',   'BUSINESS', '1 month',   1,  49900, null,                     1, true,  'https://razorpay.me/@buckstech/499'),
  ('PRO_6M',   'BUSINESS', '6 months',  6, 249900, 'Save 16% · Popular',     2, true,  'https://razorpay.me/@buckstech/2499'),
  ('PRO_12M',  'BUSINESS', '12 months', 12, 449900, 'Save 25% · Best value', 3, true,  'https://razorpay.me/@buckstech/4499'),
  ('BIKE_1M',  'BIKE',     '1 month',   1,  19900, null,                     4, false, null),
  ('BIKE_6M',  'BIKE',     '6 months',  6,  99900, 'Save 16% · Popular',     5, false, null),
  ('BIKE_12M', 'BIKE',     '12 months', 12, 179900, 'Save 25% · Best value', 6, false, null)
on conflict (code) do update set
  track = excluded.track,
  label = excluded.label,
  months = excluded.months,
  price_paise = excluded.price_paise,
  badge = excluded.badge,
  sort_order = excluded.sort_order,
  active = excluded.active,
  payment_url = excluded.payment_url;

insert into public.pro_memberships (profile_id, track, plan_code, status, is_trial, valid_from, valid_till, last_order_id, last_payment_id, updated_at)
select b.profile_id, 'BUSINESS', 'PRO_1M', b.status, false, b.valid_from, b.valid_till, b.last_order_id, b.last_payment_id, now()
from public.pro_memberships b
where b.track = 'BIKE' and b.status = 'ACTIVE' and b.valid_till > now()
on conflict (profile_id, track) do update set
  status = 'ACTIVE',
  valid_till = greatest(public.pro_memberships.valid_till, excluded.valid_till),
  updated_at = now();

create or replace function public.pro_activate_link_payment(
  p_payment_id text,
  p_amount_paise int,
  p_contact text,
  p_notes jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  plan public.pro_plans;
  v_profile uuid;
  digits text := right(regexp_replace(coalesce(p_contact, ''), '\D', '', 'g'), 10);
  note_val text;
  code_guess text;
  existing public.pro_memberships;
  base_ts timestamptz;
  new_till timestamptz;
begin
  if coalesce(p_payment_id, '') = '' then
    return jsonb_build_object('matched', false, 'reason', 'missing payment_id');
  end if;
  if exists (select 1 from public.pro_orders where payment_id = p_payment_id and status = 'PAID') then
    return jsonb_build_object('matched', true, 'already_paid', true);
  end if;
  select * into plan
    from public.pro_plans
   where track = 'BUSINESS' and active = true and price_paise = p_amount_paise
   limit 1;
  if not found then
    return jsonb_build_object('matched', false, 'reason', 'amount does not match Pro package');
  end if;
  if jsonb_typeof(p_notes) = 'object' then
    for note_val in select value from jsonb_each_text(p_notes) loop
      code_guess := upper(regexp_replace(coalesce(note_val, ''), '[^A-Za-z0-9]', '', 'g'));
      if length(code_guess) between 6 and 12 then
        select id into v_profile from public.profiles where upper(short_code) = code_guess limit 1;
        exit when v_profile is not null;
      end if;
    end loop;
  end if;
  if v_profile is null and length(digits) = 10 then
    select pp.profile_id into v_profile
      from public.profile_private pp
     where right(regexp_replace(coalesce(pp.phone, ''), '\D', '', 'g'), 10) = digits
     limit 1;
  end if;
  if v_profile is null then
    return jsonb_build_object('matched', false, 'reason', 'no profile found for note or contact');
  end if;
  select * into existing from public.pro_memberships where profile_id = v_profile and track = 'BUSINESS' for update;
  base_ts := case when found and existing.valid_till > now() then existing.valid_till else now() end;
  new_till := base_ts + make_interval(months => plan.months);
  insert into public.pro_orders (order_id, profile_id, plan_code, amount_paise, currency, status, payment_id, paid_at)
  values ('link_' || p_payment_id, v_profile, plan.code, plan.price_paise, 'INR', 'PAID', p_payment_id, now())
  on conflict (order_id) do nothing;
  insert into public.pro_memberships (profile_id, track, plan_code, status, is_trial, valid_from, valid_till, last_order_id, last_payment_id, updated_at)
  values (v_profile, 'BUSINESS', plan.code, 'ACTIVE', false, coalesce(existing.valid_from, now()), new_till, 'link_' || p_payment_id, p_payment_id, now())
  on conflict (profile_id, track) do update set
    plan_code = excluded.plan_code,
    status = 'ACTIVE',
    is_trial = false,
    valid_till = excluded.valid_till,
    last_order_id = excluded.last_order_id,
    last_payment_id = excluded.last_payment_id,
    updated_at = now();
  perform push_note(
    v_profile,
    'PRO',
    'Bucks Pro activated!',
    format('Valid till %s. Check your Bucks Pro ID card anytime.', public.billing_ist_day(new_till)),
    'bucks-id'
  );
  return jsonb_build_object('matched', true, 'profile_id', v_profile, 'plan_code', plan.code, 'valid_till', new_till);
end $$;

revoke execute on function public.enforce_pro_for_listing(), public.enforce_pro_for_vehicle(), public.pro_activate_link_payment(text, int, text, jsonb) from public, anon, authenticated;
grant execute on function public.pro_activate_link_payment(text, int, text, jsonb) to service_role;

-- Allow full 260-char local addresses + landmarks on ride pickups, drops, and delivery orders.
create or replace function public.tasks_hygiene() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  new.pickup_label := left(coalesce(new.pickup_label, ''), 260);
  new.drop_label := left(coalesce(new.drop_label, ''), 260);
  if new.paid_with is not null then
    new.paid_with := left(new.paid_with, 40);
    new.paid_with := case when btrim(new.paid_with) = '' then null when lower(new.paid_with) like '%cash%' then 'CASH' else 'UPI' end;
  end if;
  if tg_op = 'INSERT' or new.status is distinct from old.status then
    if new.status = 'IN_PROGRESS' then new.started_at := now(); end if;
    if new.status = 'COMPLETED' then new.completed_at := now(); end if;
  end if;
  return new;
end $$;

create or replace function public.orders_hygiene() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  new.drop_label := left(coalesce(new.drop_label, ''), 260);
  if tg_op = 'INSERT' or new.status is distinct from old.status then
    if new.status = 'ACCEPTED' then new.accepted_at := now(); end if;
    if new.status = 'DELIVERED' then new.delivered_at := now(); end if;
  end if;
  return new;
end $$;

alter table public.tasks drop constraint if exists tasks_labels_ok;
alter table public.tasks add constraint tasks_labels_ok check (length(pickup_label) <= 260 and length(drop_label) <= 260) not valid;
alter table public.orders drop constraint if exists orders_label_ok;
alter table public.orders add constraint orders_label_ok check (length(drop_label) <= 260) not valid;

-- Refresh PostgREST schema cache so new columns & RPCs take effect immediately.
notify pgrst, 'reload schema';
