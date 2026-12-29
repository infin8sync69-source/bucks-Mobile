-- Bucks Pro 100-free-orders tier + monthly subscription gating & Razorpay activation.
-- Every line prints ok or FAIL (run_all.sh runs this on an isolated DB copy).
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;

create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin
  execute sql;
  return 'FAIL (no error): ' || want;
exception when others then
  return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end;
end $$;
create or replace function pg_temp.as_phone(u text, ph text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'phone_number', ph)::text, false)
$$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u)::text, false)
$$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$
  select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end
$$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$
  select id from public.profiles where auth_uid = u
$$;

-- Enable enforcement in this isolated test copy (run_all.sh disables it globally for legacy suites).
insert into public.billing_config (key, value) values ('enforce_pro_gate', 'on')
  on conflict (key) do update set value = excluded.value;

set role authenticated;
select pg_temp.as_phone('po', '+919000002101'); select (ensure_profile('Owner Priya', '9000002101')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_phone('pd', '+919000002102'); select (ensure_profile('Driver Dev', '9000002102')).id is not null; select set_birth_date((current_date - interval '28 years')::date);
select pg_temp.as_phone('pb', '+919000002103'); select (ensure_profile('Buyer Bala', '9000002103')).id is not null; select set_birth_date((current_date - interval '29 years')::date);

\echo '== 1. New user has full Bucks Pro access FREE up to 100 orders without claiming a trial'
select pg_temp.as_user('po');
select pg_temp.check('new user starts is_pro = true', (select is_pro and not is_trial and not trial_eligible and not subscription_required and not paid_active and orders_used = 0 and free_orders_limit = 100 and orders_remaining = 100 and plan_code = 'FREE_100' from my_pro_status()));
insert into listings (kind, owner_id, title, category, area, location)
  values ('BUSINESS', me(), 'Priya Mart', 'Grocery', 'Indiranagar', geo(12.9716, 77.5946));
insert into vehicles (owner_id, kind, model, plate, base_price, per_km_price)
  values (me(), 'BIKE', 'Activa', 'KA03PR1001', 25, 10);
select pg_temp.check('business listing created without payment', exists (select 1 from listings where owner_id = me() and title = 'Priya Mart'));
select pg_temp.check('vehicle attached without payment', exists (select 1 from vehicles where owner_id = me() and plate = 'KA03PR1001'));

\echo '== 2. Rejected, cancelled, and pending orders do not deduct from the 100 successful orders'
reset role;
insert into orders (listing_id, buyer_id, lines, subtotal, delivery_fee, payment, delivery_mode, status, accept_by)
select l.id, pg_temp.pid('pb'), '[]'::jsonb, 100, 0, 'COD', 'PICKUP', s, now() + interval '10 minutes'
from listings l, unnest(array['REJECTED', 'CANCELLED', 'REJECTED', 'PLACED', 'ACCEPTED', 'READY']) as s
where l.owner_id = pg_temp.pid('po') and l.title = 'Priya Mart';
set role authenticated;
select pg_temp.as_user('po');
select pg_temp.check('unsuccessful and pending orders stay at 0 used', (select orders_used = 0 and orders_remaining = 100 and is_pro from my_pro_status()));

\echo '== 3. Up to 99 active/fulfilled orders remains free; self-delivered task does not double-count'
reset role;
insert into orders (listing_id, buyer_id, lines, subtotal, delivery_fee, payment, delivery_mode, status, accept_by)
select l.id, pg_temp.pid('pb'), '[]'::jsonb, 120, 0, 'COD', 'PICKUP', 'DELIVERED', now()
from listings l, generate_series(1, 99) g
where l.owner_id = pg_temp.pid('po') and l.title = 'Priya Mart';
insert into tasks (type, requester_id, order_id, vehicle_kind, pickup, drop_at, status, driver_id)
select 'DELIVERY', pg_temp.pid('pb'), o.id, 'BIKE', geo(12.97, 77.59), geo(12.98, 77.60), 'COMPLETED', pg_temp.pid('po')
from orders o
join listings l on l.id = o.listing_id
where l.owner_id = pg_temp.pid('po') and o.status = 'DELIVERED'
limit 1;
set role authenticated;
select pg_temp.as_user('po');
select pg_temp.check('99 orders keeps is_pro = true with 1 free order remaining and 0 Pro notifications', (select is_pro and orders_used = 99 and orders_remaining = 1 and not subscription_required from my_pro_status())
  and not exists (select 1 from public.notifications where profile_id = me() and kind = 'PRO'));
insert into listings (kind, owner_id, title, category, area, location)
  values ('SKILL', me(), 'Priya Tailoring', 'Tailor', 'Indiranagar', geo(12.9716, 77.5946));
select pg_temp.check('99 orders still allows creating a listing', exists (select 1 from listings where owner_id = me() and title = 'Priya Tailoring'));

\echo '== 4. Reaching 100 successful orders starts the Pro milestone notification (sent once) and flags subscription_required'
reset role;
insert into orders (listing_id, buyer_id, lines, subtotal, delivery_fee, payment, delivery_mode, status, accept_by)
select l.id, pg_temp.pid('pb'), '[]'::jsonb, 120, 0, 'COD', 'PICKUP', 'DELIVERED', now() + interval '15 minutes'
from listings l
where l.owner_id = pg_temp.pid('po') and l.title = 'Priya Mart';
-- 101st successful order must not send a second duplicate notification.
insert into orders (listing_id, buyer_id, lines, subtotal, delivery_fee, payment, delivery_mode, status, accept_by)
select l.id, pg_temp.pid('pb'), '[]'::jsonb, 120, 0, 'COD', 'PICKUP', 'DELIVERED', now() + interval '15 minutes'
from listings l
where l.owner_id = pg_temp.pid('po') and l.title = 'Priya Mart';
set role authenticated;
select pg_temp.as_user('po');
select pg_temp.check('at 100+ orders subscription is flagged and single notification delivered',
  (select not is_pro and orders_used = 101 and orders_remaining = 0 and subscription_required and not paid_active from my_pro_status())
  and (select count(*) = 1 from public.notifications where profile_id = me() and kind = 'PRO'));
select 'creating listing at 100+ orders with enforce_pro_gate=on -> ' || pg_temp.expect_fail(
  $$insert into listings (kind, owner_id, title, category, area, location) values ('BUSINESS', me(), 'Blocked Shop', 'Grocery', 'Indiranagar', geo(12.97, 77.59))$$,
  'Free limit of 100 orders reached'
);
select 'attaching vehicle at 100+ orders -> ' || pg_temp.expect_fail(
  $$insert into vehicles (owner_id, kind, model, plate, base_price, per_km_price) values (me(), 'BIKE', 'Scooter', 'KA03PR9999', 20, 10)$$,
  'Free limit of 100 orders reached'
);

\echo '== 5. Driver tasks also count toward the 100-order cap and trigger milestone notification'
select pg_temp.as_user('pd');
reset role;
insert into tasks (type, requester_id, vehicle_kind, pickup, drop_at, status, driver_id)
select 'RIDE', pg_temp.pid('pb'), 'AUTO', geo(12.97, 77.59), geo(12.98, 77.60), 'COMPLETED', pg_temp.pid('pd')
from generate_series(1, 100) g;
set role authenticated;
select pg_temp.as_user('pd');
select pg_temp.check('driver with 100 rides gets notification and subscription_required',
  (select not is_pro and orders_used = 100 and orders_remaining = 0 and subscription_required from my_pro_status())
  and (select count(*) = 1 from public.notifications where profile_id = me() and kind = 'PRO'));
select 'driver attaching second vehicle at 100 tasks -> ' || pg_temp.expect_fail(
  $$insert into vehicles (owner_id, kind, model, plate) values (me(), 'AUTO', 'Bajaj RE', 'KA03DR0100')$$,
  'Free limit of 100 orders reached'
);

\echo '== 6. Razorpay payment link / order unlocks Pro beyond 100 orders'
reset role;
select (pro_activate_link_payment('pay_test_100_unlock', 49900, '', jsonb_build_object('note', (select short_code from profiles where id = pg_temp.pid('po'))))->>'matched')::boolean as link_matched;
set role authenticated;
select pg_temp.as_user('po');
select pg_temp.check('paid 499 subscription activates PRO_3M past 100 orders', (select is_pro and paid_active and not subscription_required and orders_used = 101 and orders_remaining = 0 and plan_code = 'PRO_3M' and valid_till > now() + interval '80 days' from my_pro_status()));
insert into listings (kind, owner_id, title, category, area, location)
  values ('BUSINESS', me(), 'Unlocked Bakery', 'Food', 'Indiranagar', geo(12.9716, 77.5946));
select pg_temp.check('paid subscriber can create new listing after 100 orders', exists (select 1 from listings where owner_id = me() and title = 'Unlocked Bakery'));
