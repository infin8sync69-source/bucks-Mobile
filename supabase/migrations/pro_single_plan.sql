-- Unify Bucks Pro into ONE single subscription mode & wire https://razorpay.me/@buckstech payment link.
-- Packages:
--   * PRO_1M:  1 month   -> ₹499   (49900 paise)  https://razorpay.me/@buckstech/499
--   * PRO_6M:  6 months  -> ₹2,499 (249900 paise) https://razorpay.me/@buckstech/2499  (Save 16% · Popular)
--   * PRO_12M: 12 months -> ₹4,499 (449900 paise) https://razorpay.me/@buckstech/4499  (Save 25% · Best value)
-- Safe to run repeatedly on already-migrated databases.

set search_path = public, extensions;

alter table public.pro_plans add column if not exists payment_url text;

-- Activate unified Pro packages with razorpay.me/@buckstech links; disable legacy separate BIKE track plans.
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

-- Migrate any existing active BIKE Pro memberships to unified BUSINESS Pro (keeping longest valid_till).
insert into public.pro_memberships (profile_id, track, plan_code, status, is_trial, valid_from, valid_till, last_order_id, last_payment_id, updated_at)
select b.profile_id, 'BUSINESS', 'PRO_1M', b.status, false, b.valid_from, b.valid_till, b.last_order_id, b.last_payment_id, now()
from public.pro_memberships b
where b.track = 'BIKE' and b.status = 'ACTIVE' and b.valid_till > now()
on conflict (profile_id, track) do update set
  status = 'ACTIVE',
  valid_till = greatest(public.pro_memberships.valid_till, excluded.valid_till),
  updated_at = now();

-- Single unified Pro gate for vehicles (matches listings).
create or replace function public.enforce_pro_for_listing()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if current_user = 'authenticated'
     and public.pro_gate_on()
     and new.kind in ('BUSINESS', 'SKILL')
     and not public.is_pro(new.owner_id, 'BUSINESS') then
    raise exception 'Bucks Pro subscription (₹499/mo · 6 & 12 month packages) required to list a business.';
  end if;
  return new;
end $$;

create or replace function public.enforce_pro_for_vehicle()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if current_user = 'authenticated'
     and public.pro_gate_on()
     and not public.is_pro(new.owner_id, 'BUSINESS') then
    raise exception 'Bucks Pro subscription (₹499/mo · 6 & 12 month packages) required to attach a vehicle.';
  end if;
  return new;
end $$;

-- Unify my_pro_status so unified Pro unlocks both business & vehicles cleanly.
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
  )
  select coalesce((select active from biz), false),
         coalesce((select is_trial from biz where active), false),
         (not exists (select 1 from biz where trial_claimed_at is not null)),
         (select plan_code from biz),
         (select label from biz),
         (select valid_from from biz),
         (select valid_till from biz),
         coalesce((select greatest(0, ceil(extract(epoch from (valid_till - now())) / 86400.0)::int) from biz where active), 0),
         coalesce((select active from biz), false),
         (select plan_code from biz),
         (select label from biz),
         (select valid_till from biz),
         coalesce((select greatest(0, ceil(extract(epoch from (valid_till - now())) / 86400.0)::int) from biz where active), 0)
$$;

-- Activate unified Bucks Pro when a payment arrives directly via https://razorpay.me/@buckstech/<amount> webhook.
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

  -- Idempotency check across pro_orders & pro_memberships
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

  -- Try matching Bucks short_code from Razorpay notes first, then verified phone number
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
revoke execute on function public.my_pro_status() from public, anon;
grant execute on function public.my_pro_status() to authenticated, service_role;

notify pgrst, 'reload schema';
