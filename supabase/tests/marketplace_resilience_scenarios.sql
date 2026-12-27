\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.as_phone(u text, ph text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'phone_number', ph)::text, false) $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.shop() returns uuid language sql as $$ select id from public.listings where title = 'Malnad Cafe' $$;

set role authenticated;
select pg_temp.as_phone('mr_o', '9110000101'); select (public.ensure_profile('Owner Meera', '9110000101')).id is not null;
select pg_temp.as_phone('mr_a', '9110000102'); select (public.ensure_profile('Admin Arjun', '9110000102')).id is not null;
select pg_temp.as_phone('mr_b', '9110000103'); select (public.ensure_profile('Buyer Balu', '9110000103')).id is not null;
select pg_temp.as_phone('mr_d1', '9110000104'); select (public.ensure_profile('Driver Dev', '9110000104')).id is not null;
select pg_temp.as_phone('mr_d2', '9110000105'); select (public.ensure_profile('Driver Diya', '9110000105')).id is not null;
select pg_temp.as_phone('mr_x', '9110000106'); select (public.ensure_profile('Stranger X', '9110000106')).id is not null;

select pg_temp.as_user('mr_o');
insert into listings (kind, owner_id, title, category, area, location, details)
  values ('BUSINESS', me(), 'Malnad Cafe', 'Food', 'Indiranagar', geo(12.9716, 77.5946), '{"cod": true, "ships_india": true, "ship_fee": 40}');
insert into items (listing_id, name, price, unit, stock) values
  (pg_temp.shop(), 'Idli', 50, 'plate', 10),
  (pg_temp.shop(), 'Vada', 40, 'plate', 5);
select invite(pg_temp.shop(), null, (select short_code from profiles where auth_uid = 'mr_a'), 'ADMIN') is not null;
select pg_temp.as_user('mr_a'); select respond_invite((select id from invites where invitee_id = me() and status = 'PENDING'), true);

reset role;
update listings set status = 'LIVE', online = true where id = pg_temp.shop();
insert into vehicles (owner_id, kind, model, plate, status) values
  (pg_temp.pid('mr_d1'), 'BIKE', 'Activa', 'KA01MR1111', 'ACTIVE'),
  (pg_temp.pid('mr_d2'), 'AUTO', 'Bajaj RE', 'KA01MR2222', 'ACTIVE');
insert into driver_presence (profile_id, vehicle_id, kind, online, location, updated_at) values
  (pg_temp.pid('mr_d1'), (select id from vehicles where plate = 'KA01MR1111'), 'BIKE', true, geo(12.9730, 77.5950), now()),
  (pg_temp.pid('mr_d2'), (select id from vehicles where plate = 'KA01MR2222'), 'AUTO', true, geo(12.9980, 77.5946), now());
set role authenticated;

\echo '== 1. live supply check + team admins + assign order handler'
select pg_temp.as_user('mr_o');
select pg_temp.check('supply sees 1 bike and 1 auto within 6 km', (select online_bikes = 1 and online_autos = 1 from nearby_delivery_supply(pg_temp.shop())));
select pg_temp.check('team_admins lists owner and admin', (select count(*) from team_admins(pg_temp.shop())) = 2);

select pg_temp.as_user('mr_b');
select set_config('t.o1', place_order(pg_temp.shop(), jsonb_build_array(
  jsonb_build_object('item_id', (select id from items where name = 'Idli'), 'qty', 2),
  jsonb_build_object('item_id', (select id from items where name = 'Vada'), 'qty', 1)
), 12.9750, 77.6000, 'Gate 2 near temple', 'UPI', 'MARKETPLACE')::text, false) is not null;

select pg_temp.as_user('mr_x');
select 'stranger cannot assign handler -> ' || pg_temp.expect_fail(format($$select assign_order_handler(%L, %L)$$, current_setting('t.o1'), pg_temp.pid('mr_a')), 'order not found');
select pg_temp.as_user('mr_o');
select assign_order_handler(current_setting('t.o1')::uuid, pg_temp.pid('mr_a'));
select pg_temp.check('assigned_to updated to admin', (select assigned_to = pg_temp.pid('mr_a') from orders where id = current_setting('t.o1')::uuid));
select 'cannot assign stranger -> ' || pg_temp.expect_fail(format($$select assign_order_handler(%L, %L)$$, current_setting('t.o1'), pg_temp.pid('mr_x')), 'choose an owner or admin');

\echo '== 2. two-phase FIND_RIDER_FIRST + landmark note copy + rider lock auto-ACCEPTED'
select pg_temp.as_user('mr_b');
select confirm_location_note('ORDER', current_setting('t.o1')::uuid, 'Blue gate opposite bakery');
select pg_temp.as_user('mr_a');
select pg_temp.check('FIND_RIDER_FIRST sets status FINDING_RIDER', (accept_order_smart(current_setting('t.o1')::uuid, 'FIND_RIDER_FIRST', null)->>'status') = 'FINDING_RIDER');
reset role;
select pg_temp.check('task inherited location_note', (select location_note = 'Blue gate opposite bakery' from tasks where order_id = current_setting('t.o1')::uuid));
update tasks set status = 'MATCHED', driver_id = pg_temp.pid('mr_d1'), vehicle_id = (select id from vehicles where plate = 'KA01MR1111') where order_id = current_setting('t.o1')::uuid;
select pg_temp.check('matching rider auto-flips FINDING_RIDER to ACCEPTED', (select status = 'ACCEPTED' and accepted_at is not null from orders where id = current_setting('t.o1')::uuid));
set role authenticated;

\echo '== 3. SELF_DELIVERY with private buyer-only 4-digit PIN'
select pg_temp.as_user('mr_b');
select set_config('t.o2', place_order(pg_temp.shop(), jsonb_build_array(jsonb_build_object('item_id', (select id from items where name = 'Idli'), 'qty', 1)), 12.9760, 77.6010, 'Flat 4B', 'UPI', 'MARKETPLACE')::text, false) is not null;
select pg_temp.as_user('mr_o');
select pg_temp.check('SELF_DELIVERY does not return PIN to shop', (accept_order_smart(current_setting('t.o2')::uuid, 'SELF_DELIVERY', null)->>'delivery_pin') is null);
select pg_temp.check('shop cannot read buyer PIN via my_delivery_pin', my_delivery_pin(current_setting('t.o2')::uuid) is null);
select 'wrong self-delivery PIN rejected -> ' || pg_temp.expect_fail(format($$select complete_self_delivery(%L, '9999')$$, current_setting('t.o2')), 'wrong delivery PIN');
select pg_temp.as_user('mr_b');
select set_config('t.pin2', my_delivery_pin(current_setting('t.o2')::uuid), false) is not null;
select pg_temp.check('buyer sees 4-digit PIN', length(current_setting('t.pin2')) = 4);
select pg_temp.as_user('mr_o');
select complete_self_delivery(current_setting('t.o2')::uuid, current_setting('t.pin2'));
select pg_temp.check('correct PIN marks self-delivery DELIVERED', (select status = 'DELIVERED' from orders where id = current_setting('t.o2')::uuid));

\echo '== 4. OFFER_PICKUP + respond_pickup_offer + ITEM_UNAVAILABLE stock restore'
select pg_temp.as_user('mr_b');
select set_config('t.o3', place_order(pg_temp.shop(), jsonb_build_array(
  jsonb_build_object('item_id', (select id from items where name = 'Idli'), 'qty', 1),
  jsonb_build_object('item_id', (select id from items where name = 'Vada'), 'qty', 1)
), 12.9760, 77.6010, 'Park road', 'UPI', 'MARKETPLACE')::text, false) is not null;
select pg_temp.as_user('mr_o');
select pg_temp.check('OFFER_PICKUP keeps PLACED with flag', (accept_order_smart(current_setting('t.o3')::uuid, 'OFFER_PICKUP', null)->>'pickup_offered') = 'true');
select pg_temp.as_user('mr_b');
select pg_temp.check('respond_pickup_offer returns PICKUP', respond_pickup_offer(current_setting('t.o3')::uuid, true) = 'PICKUP');
select pg_temp.check('order switched to PICKUP with zero fee', (select delivery_mode = 'PICKUP' and delivery_fee = 0 from orders where id = current_setting('t.o3')::uuid));
select pg_temp.as_user('mr_o');
select pg_temp.check('shop proposes unavailable Vada', (propose_order_item_change(current_setting('t.o3')::uuid, array[(select id from items where name = 'Vada')], 'Finished just now')->>'new_subtotal')::int = 50);
select pg_temp.as_user('mr_b');
select set_config('t.vada_before', (select stock::text from items where name = 'Vada'), false) is not null;
select pg_temp.check('buyer accepts updated order', approve_order_item_change(current_setting('t.o3')::uuid, true) = 'UPDATED');
select pg_temp.check('order subtotal reduced & Vada stock restored', (select subtotal = 50 and item_change is null from orders where id = current_setting('t.o3')::uuid) and (select stock = current_setting('t.vada_before')::int + 1 from items where name = 'Vada'));

\echo '== 5. buyer_escape_order + boost_ride + report_order_issue'
select pg_temp.as_user('mr_b');
select set_config('t.o4', place_order(pg_temp.shop(), jsonb_build_array(jsonb_build_object('item_id', (select id from items where name = 'Idli'), 'qty', 1)), 12.9760, 77.6010, 'MG Road', 'UPI', 'MARKETPLACE')::text, false) is not null;
reset role;
update orders set created_at = now() - interval '4 minutes' where id = current_setting('t.o4')::uuid;
set role authenticated;
select pg_temp.as_user('mr_b');
select report_order_issue(current_setting('t.o4')::uuid, 'PAYMENT_ISSUE', 'UPI pending');
select pg_temp.check('issue flag saved', (select issue_flag = 'PAYMENT_ISSUE' from orders where id = current_setting('t.o4')::uuid));
select pg_temp.check('buyer can escape slow PLACED order', buyer_escape_order(current_setting('t.o4')::uuid, 'CANCEL', 0) = 'CANCELLED');

reset role;
insert into tasks (type, requester_id, vehicle_kind, pickup, pickup_label, drop_at, drop_label, km, fare, status)
  values ('RIDE', pg_temp.pid('mr_b'), 'AUTO', geo(12.9716, 77.5946), 'Metro', geo(12.9900, 77.6100), 'HSR', 3.5, 60, 'SEARCHING');
select set_config('t.r1', (select id::text from tasks where type = 'RIDE' and requester_id = pg_temp.pid('mr_b') order by created_at desc limit 1), false) is not null;
set role authenticated;
select pg_temp.as_user('mr_b');
select pg_temp.check('boost_ride increases fare by 20', (select boost_fee = 20 and fare = 80 from boost_ride(current_setting('t.r1')::uuid, 20)));

\echo '== 6. rider_no_show_cancel, shop_delay_release, excluded_driver guard, mark_delivery_failed'
reset role;
update tasks set status = 'MATCHED', driver_id = pg_temp.pid('mr_d2'), vehicle_id = (select id from vehicles where plate = 'KA01MR2222') where id = current_setting('t.r1')::uuid;
update tasks set status = 'ARRIVED' where id = current_setting('t.r1')::uuid;
set role authenticated;
select pg_temp.as_user('mr_d2');
select 'no-show blocked before 5 min -> ' || pg_temp.expect_fail(format($$select rider_no_show_cancel(%L)$$, current_setting('t.r1')), 'wait at least');
reset role;
update tasks set arrived_at = now() - interval '6 minutes' where id = current_setting('t.r1')::uuid;
set role authenticated;
select pg_temp.as_user('mr_d2');
select pg_temp.check('rider_no_show_cancel succeeds after 5 min', (select status = 'CANCELLED' and cancel_reason = 'RIDER_NO_SHOW' from rider_no_show_cancel(current_setting('t.r1')::uuid)));
reset role;
select pg_temp.check('no-show logged as MISSED (not CANCELLED cap)', (select event = 'MISSED' and reason = 'RIDER_NO_SHOW' from task_events where task_id = current_setting('t.r1')::uuid));

insert into tasks (type, requester_id, order_id, vehicle_kind, pickup, pickup_label, drop_at, drop_label, km, fare, status, driver_id, vehicle_id)
  values ('DELIVERY', pg_temp.pid('mr_b'), current_setting('t.o1')::uuid, 'BIKE', geo(12.9716, 77.5946), 'Malnad', geo(12.9750, 77.6000), 'Gate 2', 1.2, 30, 'ARRIVED', pg_temp.pid('mr_d1'), (select id from vehicles where plate = 'KA01MR1111'));
select set_config('t.d1', (select id::text from tasks where order_id = current_setting('t.o1')::uuid order by created_at desc limit 1), false) is not null;
update tasks set arrived_at = now() - interval '11 minutes' where id = current_setting('t.d1')::uuid;
set role authenticated;
select pg_temp.as_user('mr_d1');
select pg_temp.check('shop_delay_release returns task to SEARCHING & excludes driver', (select status = 'SEARCHING' and pg_temp.pid('mr_d1') = any(excluded_drivers) from shop_delay_release(current_setting('t.d1')::uuid)));
reset role;
select 'excluded driver blocked from re-grabbing -> ' || pg_temp.expect_fail(format($$update tasks set status = 'MATCHED', driver_id = %L where id = %L$$, pg_temp.pid('mr_d1'), current_setting('t.d1')), 'already released');
update tasks set status = 'IN_PROGRESS', driver_id = pg_temp.pid('mr_d2'), vehicle_id = (select id from vehicles where plate = 'KA01MR2222') where id = current_setting('t.d1')::uuid;
set role authenticated;
select pg_temp.as_user('mr_d2');
select mark_delivery_failed(current_setting('t.d1')::uuid, 'Phone switched off');
reset role;
select pg_temp.check('mark_delivery_failed updates order status', (select status = 'DELIVERY_FAILED' and issue_flag = 'DELIVERY_FAILED' from orders where id = current_setting('t.o1')::uuid));

\echo '== 7. escalate_pending_orders (T+90s + 2-miss ghost-shop pause + overdue SHIP) + watch_dispatch_resilience + demand_pings'
select pg_temp.check('escalate_pending_orders runs cleanly', escalate_pending_orders() >= 0);
set role authenticated;
select pg_temp.as_user('mr_b');
select set_config('t.s1', place_order_ship(pg_temp.shop(), jsonb_build_array(jsonb_build_object('item_id', (select id from items where name = 'Idli'), 'qty', 1)),
  jsonb_build_object('name', 'Balu', 'phone', '9845012345', 'line1', '12 Main Rd', 'line2', '', 'city', 'Mysuru', 'state', 'Karnataka', 'pincode', '570001'), 'UPI')::text, false) is not null;
reset role;
update orders set status = 'ACCEPTED' where id = current_setting('t.s1')::uuid;
update orders set accepted_at = now() - interval '50 hours' where id = current_setting('t.s1')::uuid;
select pg_temp.check('escalate flags overdue ship order', escalate_pending_orders() >= 1);
select pg_temp.check('overdue ship order flagged late', (select issue_flag = 'LATE_SHIPMENT' from orders where id = current_setting('t.s1')::uuid));

insert into tasks (type, requester_id, vehicle_kind, pickup, pickup_label, drop_at, drop_label, km, fare, status, driver_id, vehicle_id, matched_at, matched_dist_m, driver_location, status_at)
  values ('RIDE', pg_temp.pid('mr_b'), 'AUTO', geo(12.9716, 77.5946), 'Metro', geo(12.9900, 77.6100), 'HSR', 3.0, 55, 'MATCHED', pg_temp.pid('mr_d2'), (select id from vehicles where plate = 'KA01MR2222'), now() - interval '3 minutes', 3000, geo(12.9980, 77.5946), now() - interval '3 minutes');
select set_config('t.w1', (select id::text from tasks where type = 'RIDE' and status = 'MATCHED' order by created_at desc limit 1), false) is not null;
select pg_temp.check('watch nudges idle driver at 2 min', watch_dispatch_resilience() >= 1);
select pg_temp.check('idle_nudged_at stamped', (select idle_nudged_at is not null from tasks where id = current_setting('t.w1')::uuid));
update tasks set matched_at = now() - interval '5 minutes' where id = current_setting('t.w1')::uuid;
select pg_temp.check('watch releases idle driver at 4 min', watch_dispatch_resilience() >= 1);
select pg_temp.check('idle driver cleared and excluded', (select status = 'SEARCHING' and pg_temp.pid('mr_d2') = any(excluded_drivers) from tasks where id = current_setting('t.w1')::uuid));
update tasks set status = 'NO_DRIVER' where id = current_setting('t.w1')::uuid;
select pg_temp.check('NO_DRIVER logged demand_pings row', (select count(*) from demand_pings) >= 1);

-- Ghost-shop auto-pause after 2 consecutive SHOP_NO_RESPONSE orders
set role authenticated;
select pg_temp.as_user('mr_b');
select set_config('t.g1', place_order(pg_temp.shop(), jsonb_build_array(jsonb_build_object('item_id', (select id from items where name = 'Idli'), 'qty', 1)), 12.9760, 77.6010, 'Home', 'UPI', 'MARKETPLACE')::text, false) is not null;
select set_config('t.g2', place_order(pg_temp.shop(), jsonb_build_array(jsonb_build_object('item_id', (select id from items where name = 'Idli'), 'qty', 1)), 12.9760, 77.6010, 'Home', 'UPI', 'MARKETPLACE')::text, false) is not null;
reset role;
update orders set accept_by = now() - interval '10 seconds' where id in (current_setting('t.g1')::uuid, current_setting('t.g2')::uuid);
select escalate_pending_orders() >= 2;
select pg_temp.check('2 missed orders auto-pause ghost shop', (select not online and consecutive_missed_orders >= 2 from listings where id = pg_temp.shop()));
