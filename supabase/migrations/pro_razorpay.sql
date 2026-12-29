-- Bucks Pro Membership & Razorpay Standard Checkout:
--   * Everyone has full Bucks Pro access FREE for their first 100 successful orders (delivered shop orders + completed driver rides/deliveries + completed fleet bookings).
--   * After 100 successful orders, subscription applies: ₹199/mo · ₹499/3 mo (Save 16%) · ₹699/6 mo (Save 41%) · ₹1,299/12 mo (Save 46%).
--   * Single unified plan covers Businesses, Services & attaching Vehicles.
-- Safe to run more than once. Registered in supabase/apply_all.sh after calls.sql.
set search_path = public, extensions;

-- ---------- configurable toggle & free quota ----------
insert into public.billing_config (key, value) values
  ('enforce_pro_gate', 'off'),   -- 'off': no upfront block or payment nag; notify automatically after 100 orders
  ('free_orders_limit', '100')   -- every user gets full Pro access free up to this many orders
on conflict (key) do nothing;

-- ---------- Pro membership plans (GST included, paise) ----------
create table if not exists public.pro_plans (
  code         text primary key,
  track        text not null default 'BUSINESS' check (track in ('BUSINESS', 'BIKE')),
  label        text not null,
  months       int  not null check (months in (1, 3, 6, 12)),
  price_paise  int  not null check (price_paise > 0),
  badge        text,
  sort_order   int  not null default 0,
  active       boolean not null default true,
  payment_url  text
);
alter table public.pro_plans add column if not exists track text not null default 'BUSINESS';
alter table public.pro_plans add column if not exists payment_url text;

alter table public.pro_plans enable row level security;
revoke all on public.pro_plans from public, anon;
drop policy if exists pro_plans_read on public.pro_plans;
create policy pro_plans_read on public.pro_plans for select to authenticated using (active = true);
grant select on public.pro_plans to authenticated;

insert into public.pro_plans (code, track, label, months, price_paise, badge, sort_order, active, payment_url) values
  ('PRO_1M',   'BUSINESS', '1 month',   1,  19900, null,                     1, true,  'https://razorpay.me/@buckstech/199'),
  ('PRO_3M',   'BUSINESS', '3 months',  3,  49900, 'Save 16%',               2, true,  'https://razorpay.me/@buckstech/499'),
  ('PRO_6M',   'BUSINESS', '6 months',  6,  69900, 'Save 41% · Popular',     3, true,  'https://razorpay.me/@buckstech/699'),
  ('PRO_12M',  'BUSINESS', '12 months', 12, 129900, 'Save 46% · Best value', 4, true,  'https://razorpay.me/@buckstech/1299'),
  ('BIKE_1M',  'BIKE',     '1 month',   1,  19900, null,                     5, false, null),
  ('BIKE_6M',  'BIKE',     '6 months',  6,  99900, 'Save 16% · Popular',     6, false, null),
  ('BIKE_12M', 'BIKE',     '12 months', 12, 179900, 'Save 25% · Best value', 7, false, null)
on conflict (code) do update set
  track = excluded.track,
  label = excluded.label,
  months = excluded.months,
  price_paise = excluded.price_paise,
  badge = excluded.badge,
  sort_order = excluded.sort_order,
  active = excluded.active,
  payment_url = excluded.payment_url;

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
create unique index if not exists pro_orders_payment_id_uq on public.pro_orders (payment_id) where payment_id is not null;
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
         and o.status = 'DELIVERED'
    ) + (
      select count(*)::int
        from public.tasks t
       where t.driver_id = (select uid from target)
         and t.status in ('COMPLETED', 'PAID')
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
         and b.status = 'COMPLETED'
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
    raise exception 'Free limit of % orders reached. Subscribe to Bucks Pro (₹199/mo · 3, 6 & 12 month packages) to continue.', lim;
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
      format('You have completed %s successful orders on Bucks. Your Bucks Pro plan starts at ₹199/mo.', lim),
      'bucks-id'
    );
  end if;
end $$;
revoke all on function public.pro_maybe_notify_limit(uuid) from public, anon, authenticated;

create or replace function public.on_order_pro_limit() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare v_owner uuid;
begin
  if new.status = 'DELIVERED' then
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
  if new.driver_id is not null and new.status in ('COMPLETED', 'PAID') then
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
  if new.status = 'COMPLETED' then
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

-- Triggers run SECURITY INVOKER so current_user accurately identifies 'authenticated' vs internal triggers.
create or replace function public.enforce_pro_for_listing()
returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user = 'authenticated'
     and public.pro_gate_on()
     and new.kind in ('BUSINESS', 'SKILL')
     and not public.is_pro(new.owner_id, 'BUSINESS') then
    raise exception 'Free limit of % orders reached. Subscribe to Bucks Pro (₹199/mo · 3, 6 & 12 month packages) to list a business.', public.pro_free_orders_limit();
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
    raise exception 'Free limit of % orders reached. Subscribe to Bucks Pro (₹199/mo · 3, 6 & 12 month packages) to attach a vehicle.', public.pro_free_orders_limit();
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
