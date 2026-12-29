-- Unify Bucks Pro into ONE single subscription mode & wire https://razorpay.me/@buckstech payment link.
-- Canonical edits to my_pro_status / enforce_pro_for_listing / enforce_pro_for_vehicle live in migrations/pro_razorpay.sql.
-- This file holds only additive DDL, data migration, and the new pro_activate_link_payment() RPC.

set search_path = public, extensions;

alter table public.pro_plans add column if not exists payment_url text;
create unique index if not exists pro_orders_payment_id_uq on public.pro_orders (payment_id) where payment_id is not null;

-- Activate unified Pro packages with razorpay.me/@buckstech links; disable legacy separate BIKE track plans.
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

-- Migrate any existing active BIKE Pro memberships to unified BUSINESS Pro (keeping longest valid_till).
insert into public.pro_memberships (profile_id, track, plan_code, status, is_trial, valid_from, valid_till, last_order_id, last_payment_id, updated_at)
select b.profile_id, 'BUSINESS', 'PRO_1M', b.status, false, b.valid_from, b.valid_till, b.last_order_id, b.last_payment_id, now()
from public.pro_memberships b
where b.track = 'BIKE' and b.status = 'ACTIVE' and b.valid_till > now()
on conflict (profile_id, track) do update set
  status = 'ACTIVE',
  valid_till = greatest(public.pro_memberships.valid_till, excluded.valid_till),
  updated_at = now();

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
    select case when count(*) = 1 then min(pp.profile_id::text)::uuid end
      into v_profile
      from public.profile_private pp
     where right(regexp_replace(coalesce(pp.phone, ''), '\D', '', 'g'), 10) = digits;
  end if;

  if v_profile is null then
    return jsonb_build_object('matched', false, 'reason', 'no unique profile found for note or contact');
  end if;

  -- Claim payment_id/order_id atomically before locking pro_memberships or sending push.
  insert into public.pro_orders (order_id, profile_id, plan_code, amount_paise, currency, status, payment_id, paid_at)
  values ('link_' || p_payment_id, v_profile, plan.code, plan.price_paise, 'INR', 'PAID', p_payment_id, now())
  on conflict do nothing;
  if not found then
    return jsonb_build_object('matched', true, 'already_paid', true);
  end if;

  select * into existing from public.pro_memberships where profile_id = v_profile and track = 'BUSINESS' for update;
  base_ts := case when found and existing.valid_till > now() then existing.valid_till else now() end;
  new_till := base_ts + make_interval(months => plan.months);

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

revoke execute on function public.pro_activate_link_payment(text, int, text, jsonb) from public, anon, authenticated;
grant execute on function public.pro_activate_link_payment(text, int, text, jsonb) to service_role;

notify pgrst, 'reload schema';
