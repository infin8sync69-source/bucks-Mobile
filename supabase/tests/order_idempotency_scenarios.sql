\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- Scenarios for migrations/order_idempotency.sql: a retried checkout (same reference) returns the first order instead of placing a second
-- one and taking the stock twice. Every printed line starts with "ok" or "FAIL". Run in a throw-away copy of a database built with
-- apply_all.sh (supabase/tests/run_all.sh does). Shop S at 12.9250,77.5938; drop N at 12.9300,77.6000 (0.9 km).

create or replace function pg_temp.as_user(u text) returns setof text language plpgsql as $$ begin perform set_config('request.jwt.claims', json_build_object('sub', u)::text, false); return; end $$;
create or replace function pg_temp.check(ok boolean, what text) returns text language sql as $$ select case when coalesce(ok, false) then 'ok, ' || what else 'FAIL ' || what end $$;
create or replace function pg_temp.eq(actual text, want text, what text) returns text language sql as $$
  select case when actual is not distinct from want then 'ok, ' || what else 'FAIL ' || what || ' (got: ' || left(coalesce(actual, '<null>'), 90) || ', want: ' || left(coalesce(want, '<null>'), 90) || ')' end $$;
create or replace function pg_temp.blocked(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm ilike '%' || want || '%'; end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql security definer as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.sq(sql text) returns text language plpgsql security definer as $$ declare r text; begin execute sql into r; return coalesce(r, '<null>'); exception when others then return 'ERR: ' || sqlerrm; end $$;
create or replace function pg_temp.mkuser(p_u text) returns uuid language plpgsql security definer as $$
declare pr uuid;
begin
  insert into public.profiles (auth_uid, name) values (p_u, initcap(p_u)) returning id into pr;
  insert into public.profile_private (profile_id, phone) values (pr, '98' || lpad((abs(hashtext(p_u)) % 100000000)::text, 8, '0'));
  return pr;
end $$;
create or replace function pg_temp.mkshop(p_owner text, p_title text, p_details jsonb) returns uuid language plpgsql security definer as $$
declare lid uuid;
begin
  insert into public.listings (kind, owner_id, title, category, area, location, details)
    values ('BUSINESS', pg_temp.pid(p_owner), p_title, 'Grocery', 'Jayanagar', public.geo(12.9250, 77.5938), p_details) returning id into lid;
  update public.listings set status = 'LIVE', online = true where id = lid;
  insert into public.items (listing_id, name, price, unit, stock) values (lid, 'Rice', 62, '1 kg', 10);
  return lid;
end $$;
create or replace function pg_temp.item(p_shop uuid, p_name text) returns uuid language sql security definer as $$ select id from public.items where listing_id = p_shop and name = p_name $$;
create or replace function pg_temp.stock(p_shop uuid) returns text language sql security definer as $$ select stock::text from public.items where listing_id = p_shop and name = 'Rice' $$;
create or replace function pg_temp.orders_of(u text) returns text language sql security definer as $$ select count(*)::text from public.orders where buyer_id = pg_temp.pid(u) $$;
create or replace function pg_temp.line(p_item uuid, p_qty int) returns jsonb language sql as $$ select jsonb_build_array(jsonb_build_object('item_id', p_item, 'qty', p_qty)) $$;
create or replace function pg_temp.addr() returns jsonb language sql as $$
  select jsonb_build_object('name', 'Uma R', 'phone', '9876543210', 'line1', '12 MG Road', 'line2', '', 'city', 'Mysuru', 'state', 'Karnataka', 'pincode', '570001') $$;

-- ---------- fixtures ----------
select pg_temp.mkuser('sol') is not null as fixture \gset
select pg_temp.mkuser('tia') is not null as fixture \gset
select pg_temp.mkuser('uma') is not null as fixture \gset
select pg_temp.mkuser('vic') is not null as fixture \gset
select pg_temp.mkshop('sol', 'Sol Silks', '{"ships_india": true, "ship_fee": 50, "delivery_radius_km": 3}') as shop \gset
select pg_temp.mkshop('tia', 'Tia Grocers', '{}') as other \gset
select gen_random_uuid() as ref1, gen_random_uuid() as ref2, gen_random_uuid() as ref3 \gset

set role authenticated;

-- ---------- local delivery: the same reference twice is one order ----------
select pg_temp.as_user('uma');
select place_order_once(:'ref1', :'shop', pg_temp.line(pg_temp.item(:'shop', 'Rice'), 2), 12.9300, 77.6000, 'Near', 'UPI', 'MARKETPLACE') as o1 \gset
select place_order_once(:'ref1', :'shop', pg_temp.line(pg_temp.item(:'shop', 'Rice'), 2), 12.9300, 77.6000, 'Near', 'UPI', 'MARKETPLACE') as o1again \gset
select pg_temp.eq(:'o1again', :'o1', 'a retried order with the same reference returns the first order');
select pg_temp.eq(pg_temp.orders_of('uma'), '1', 'the retry did not place a second order');
select pg_temp.eq(pg_temp.stock(:'shop'), '8', 'the retry did not take the stock a second time');

-- ---------- a new reference is a new order ----------
select place_order_once(:'ref2', :'shop', pg_temp.line(pg_temp.item(:'shop', 'Rice'), 1), 12.9300, 77.6000, 'Near', 'UPI', 'MARKETPLACE') as o2 \gset
select pg_temp.check(:'o2' <> :'o1', 'a new reference places a new order');
select pg_temp.eq(pg_temp.stock(:'shop'), '7', 'and takes its own stock');

-- ---------- misuse ----------
select pg_temp.check(pg_temp.blocked(format($$select place_order_once(%L, %L, %L::jsonb, 12.93, 77.60, 'Near', 'UPI', 'MARKETPLACE')$$, :'ref1', :'other', pg_temp.line(pg_temp.item(:'other', 'Rice'), 1)), 'another shop'),
  'a reference reused for another shop is refused');
select pg_temp.check(pg_temp.blocked(format($$select place_order_once(null, %L, %L::jsonb, 12.93, 77.60, 'Near', 'UPI', 'MARKETPLACE')$$, :'shop', pg_temp.line(pg_temp.item(:'shop', 'Rice'), 1)), 'no reference'),
  'an order without a reference is refused');
select pg_temp.check(pg_temp.blocked(format($$select place_order_once(%L, %L, %L::jsonb, 12.93, 77.60, 'Near', 'UPI', 'SHIP')$$, gen_random_uuid(), :'shop', pg_temp.line(pg_temp.item(:'shop', 'Rice'), 1)), 'place_order_ship'),
  'the rules of place_order still apply (SHIP goes to place_order_ship)');
select pg_temp.eq(pg_temp.stock(:'shop'), '7', 'refused attempts take no stock');

-- ---------- references belong to one buyer ----------
select pg_temp.as_user('vic');
select place_order_once(:'ref1', :'shop', pg_temp.line(pg_temp.item(:'shop', 'Rice'), 1), 12.9300, 77.6000, 'Near', 'UPI', 'MARKETPLACE') as ovic \gset
select pg_temp.check(:'ovic' <> :'o1', 'another buyer with the same reference gets their own order, not uma''s');

-- ---------- shipped orders ----------
select pg_temp.as_user('uma');
select place_order_ship_once(:'ref3', :'shop', pg_temp.line(pg_temp.item(:'shop', 'Rice'), 1), pg_temp.addr(), 'UPI') as s1 \gset
select place_order_ship_once(:'ref3', :'shop', pg_temp.line(pg_temp.item(:'shop', 'Rice'), 1), pg_temp.addr(), 'UPI') as s1again \gset
select pg_temp.eq(:'s1again', :'s1', 'a retried shipped order returns the first order');
select pg_temp.eq(pg_temp.orders_of('uma'), '3', 'the shipped retry did not place another order');
select pg_temp.eq(pg_temp.stock(:'shop'), '5', 'the shipped retry did not take the stock again');
select pg_temp.eq(pg_temp.sq(format($$select delivery_mode || ' ' || status from orders where id = %L$$, :'s1')), 'SHIP PLACED', 'the shipped order is an ordinary SHIP order');

-- ---------- the old functions still work for app versions that call them (vic: uma is at the 3-waiting-orders limit) ----------
select pg_temp.as_user('vic');
select pg_temp.check(pg_temp.sq(format($$select place_order(%L, %L::jsonb, 12.93, 77.60, 'Near', 'UPI', 'MARKETPLACE')$$, :'other', pg_temp.line(pg_temp.item(:'other', 'Rice'), 1))) !~ '^ERR',
  'place_order without a reference still works');

-- ---------- a rejected order gives the stock back once, whatever path placed it ----------
reset role;
update public.orders set status = 'REJECTED' where id = :'o1';
select pg_temp.eq(pg_temp.stock(:'shop'), '7', 'rejecting the retried order returns its stock once');

-- ---------- grants ----------
select pg_temp.check(not has_function_privilege('authenticated', 'public.order_by_ref(uuid, uuid, uuid)', 'execute'), 'order_by_ref is internal');
select pg_temp.check(not has_function_privilege('anon', 'public.place_order_once(uuid, uuid, jsonb, double precision, double precision, text, text, text)', 'execute'), 'anon cannot place orders');
