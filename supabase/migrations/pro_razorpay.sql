-- Bucks Pro Membership & Razorpay Standard Checkout (Business Pro + 2-Wheeler Delivery Pro).
--   * Business Pro: 1 month FREE trial for new users, then ₹499/mo · ₹2,499/6 mo (Save 16%) · ₹4,499/12 mo (Save 25%).
--   * 2-Wheeler Delivery Pro: ₹199/mo · ₹999/6 mo (Save 16%) · ₹1,799/12 mo (Save 25%).
-- Only active Pro licence holders can list a business (BUSINESS/SKILL) or attach a 2-wheeler for delivery.
-- Both validities are surfaced in the user's Bucks Pro Licence card (my_pro_status).
-- Safe to run more than once. Registered in supabase/apply_all.sh after calls.sql.
set search_path = public, extensions;

-- ---------- configurable toggle ----------
insert into public.billing_config (key, value) values
  ('enforce_pro_gate', 'on')   -- 'on' enforces Pro-only creation of BUSINESS/SKILL listings and vehicles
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
create or replace function public.is_pro(p_profile uuid default public.me(), p_track text default 'BUSINESS') returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (
    select 1 from public.pro_memberships m
     where m.profile_id = coalesce(p_profile, public.me())
       and m.track = upper(coalesce(p_track, 'BUSINESS'))
       and m.status = 'ACTIVE'
       and m.valid_till > now()
  )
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
  bike_days_left int
)
language sql stable security definer set search_path = public, extensions as $$
  with me_row as (select public.me() as uid),
  biz as (
    select m.plan_code, p.label, m.valid_from, m.valid_till,
           m.is_trial, m.trial_claimed_at,
           (m.status = 'ACTIVE' and m.valid_till > now()) as active
      from public.pro_memberships m
      join public.pro_plans p on p.code = m.plan_code
      join me_row r on r.uid = m.profile_id
     where m.track = 'BUSINESS'
  ),
  bike as (
    select m.plan_code, p.label, m.valid_till,
           (m.status = 'ACTIVE' and m.valid_till > now()) as active
      from public.pro_memberships m
      join public.pro_plans p on p.code = m.plan_code
      join me_row r on r.uid = m.profile_id
     where m.track = 'BIKE'
  )
  select coalesce((select active from biz), false),
         coalesce((select is_trial from biz where active), false),
         (not exists (select 1 from biz where trial_claimed_at is not null)),
         (select plan_code from biz),
         (select label from biz),
         (select valid_from from biz),
         (select valid_till from biz),
         coalesce((select greatest(0, ceil(extract(epoch from (valid_till - now())) / 86400.0)::int) from biz where active), 0),
         coalesce((select active from bike), false),
         (select plan_code from bike),
         (select label from bike),
         (select valid_till from bike),
         coalesce((select greatest(0, ceil(extract(epoch from (valid_till - now())) / 86400.0)::int) from bike where active), 0)
$$;

-- One-time 1-month (30-day) FREE Business Pro trial for new users (no payment required).
create or replace function public.claim_pro_trial()
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  existing public.pro_memberships;
  new_till timestamptz;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into existing from public.pro_memberships where profile_id = my and track = 'BUSINESS' for update;
  if found and existing.trial_claimed_at is not null then
    raise exception 'You have already claimed your free Pro trial.';
  end if;
  if found and existing.status = 'ACTIVE' and existing.valid_till > now() then
    raise exception 'Your Business Pro account is already active.';
  end if;

  new_till := now() + interval '30 days';
  insert into public.pro_memberships (profile_id, track, plan_code, status, is_trial, trial_claimed_at, valid_from, valid_till, updated_at)
  values (my, 'BUSINESS', 'PRO_1M', 'ACTIVE', true, now(), now(), new_till, now())
  on conflict (profile_id, track) do update set
    status = 'ACTIVE',
    is_trial = true,
    trial_claimed_at = now(),
    valid_from = now(),
    valid_till = excluded.valid_till,
    updated_at = now();

  return jsonb_build_object('ok', true, 'is_trial', true, 'track', 'BUSINESS', 'plan_code', 'PRO_1M', 'plan_label', '1 month free', 'valid_till', new_till);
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

  label_txt := case when plan.track = 'BIKE' then '2-Wheeler Delivery Pro' else 'Bucks Business Pro' end;
  perform push_note(
    o.profile_id,
    'PRO',
    label_txt || ' activated!',
    format('Valid till %s. Check your Bucks Pro ID licence card anytime.', public.billing_ist_day(new_till)),
    'bucks-id'
  );

  return jsonb_build_object('already_paid', false, 'track', plan.track, 'valid_till', new_till, 'plan_code', o.plan_code, 'plan_label', plan.label);
end $$;

-- ---------- HARD SERVER-SIDE ENFORCEMENT ----------
create or replace function public.enforce_pro_for_listing()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if current_user = 'authenticated'
     and public.pro_gate_on()
     and new.kind in ('BUSINESS', 'SKILL')
     and not public.is_pro(new.owner_id, 'BUSINESS') then
    raise exception 'Bucks Business Pro required to list a business. Start your 1-month free trial to continue.';
  end if;
  return new;
end $$;
drop trigger if exists aa_enforce_pro_listing on public.listings;
create trigger aa_enforce_pro_listing before insert on public.listings
  for each row execute function public.enforce_pro_for_listing();

create or replace function public.enforce_pro_for_vehicle()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if current_user = 'authenticated'
     and public.pro_gate_on()
     and not public.is_pro(new.owner_id, 'BIKE') then
    raise exception 'Active 2-Wheeler Delivery Pro licence (₹199/mo) required to attach a 2-wheeler for delivery.';
  end if;
  return new;
end $$;
drop trigger if exists aa_enforce_pro_vehicle on public.vehicles;
create trigger aa_enforce_pro_vehicle before insert on public.vehicles
  for each row execute function public.enforce_pro_for_vehicle();

-- ---------- grants ----------
revoke execute on function public.pro_activate_order(text, text, text), public.enforce_pro_for_listing(), public.enforce_pro_for_vehicle() from public, anon, authenticated;
grant execute on function public.pro_activate_order(text, text, text) to service_role;
revoke execute on function public.is_pro(uuid, text), public.pro_gate_on(), public.my_pro_status(), public.claim_pro_trial() from public, anon;
grant execute on function public.is_pro(uuid, text), public.pro_gate_on(), public.my_pro_status() to authenticated, service_role;
grant execute on function public.claim_pro_trial() to authenticated;
