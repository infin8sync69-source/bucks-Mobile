-- fleet_phase2.sql: vehicle kinds, areas, owner-set prices, offers and best match, the booking lifecycle (Send/freight and equipment
-- hire), ratings after a booking, and the fleet dashboard. Every line prints ok or FAIL.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_phone(u text, ph text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'phone_number', ph)::text, false) $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.veh(p text) returns uuid language sql security definer as $$ select id from public.vehicles where plate = public.norm_plate(p) $$;
create or replace function pg_temp.bk(n text) returns uuid language sql security definer as $$ select id from public.bookings where notes = n $$;
-- tomorrow at a given hour in India
create or replace function pg_temp.ist(h int) returns timestamptz language sql as $$
  select (date_trunc('day', now() at time zone 'Asia/Kolkata') + interval '1 day' + make_interval(hours => h)) at time zone 'Asia/Kolkata' $$;

set role authenticated;
select pg_temp.as_phone('fo', '+919000001301');  select (ensure_profile('Farid Fleet', '9000001301')).id is not null; select set_birth_date((current_date - interval '40 years')::date);
select pg_temp.as_phone('fo2', '+919000001302'); select (ensure_profile('Gita Goods', '9000001302')).id is not null; select set_birth_date((current_date - interval '35 years')::date);
select pg_temp.as_phone('fd', '+919000001303');  select (ensure_profile('Dinesh Driver', '9000001303')).id is not null; select set_birth_date((current_date - interval '28 years')::date);
select pg_temp.as_phone('fc', '+919000001304');  select (ensure_profile('Chitra Customer', '9000001304')).id is not null; select set_birth_date((current_date - interval '33 years')::date);
select pg_temp.as_phone('ft', '+919000001305');  select (ensure_profile('Tanvi Teen', '9000001305')).id is not null; select set_birth_date((current_date - interval '16 years')::date);
reset role;
insert into guardian_consents (profile_id, guardian_name, guardian_phone, relation) values (pg_temp.pid('ft'), 'Parent', '9000001399', 'PARENT');
set role authenticated;

\echo '== 1. vehicle kinds and uses'
select pg_temp.as_user('fo');
insert into vehicles (owner_id, kind, model, plate) values (me(), 'TRUCK', 'Tata 1109', 'KA01TR1111');
insert into vehicles (owner_id, kind, model, plate) values (me(), 'TRACTOR', 'Mahindra 575', 'KA01TC2222');
select pg_temp.check('a truck carries goods by default', (select uses = array['GOODS'] and status = 'PENDING' from vehicles where id = pg_temp.veh('KA01TR1111')));
select pg_temp.check('a tractor is equipment hire by default', (select uses = array['EQUIPMENT'] from vehicles where id = pg_temp.veh('KA01TC2222')));
select 'an unknown kind -> ' || pg_temp.expect_fail('insert into vehicles (owner_id, kind, plate) values (me(), ''SPACESHIP'', ''KA01XX0001'')', 'vehicles_kind_check');
select pg_temp.check('the owner sets capacity and uses', (select capacity_kg = 7000 and uses = array['GOODS', 'RENT'] from set_vehicle_profile(pg_temp.veh('KA01TR1111'), array['GOODS', 'RENT'], null, 7000, 'Open body')));
select 'a bad use -> ' || pg_temp.expect_fail(format('select set_vehicle_profile(%L, array[''FLYING''])', pg_temp.veh('KA01TR1111')), 'uses are');
select pg_temp.check('changing uses does not send the vehicle back for review', (select status = 'PENDING' from vehicles where id = pg_temp.veh('KA01TR1111')));
select pg_temp.as_user('ft');
select 'a teen adding a vehicle -> ' || pg_temp.expect_fail('insert into vehicles (owner_id, kind, plate) values (me(), ''PICKUP'', ''KA01TT0003'')', '18');
select pg_temp.as_user('fo2');
insert into vehicles (owner_id, kind, model, plate) values (me(), 'MINI_TRUCK', 'Ace', 'KA02MT3333');
select set_vehicle_profile(pg_temp.veh('KA02MT3333'), null, null, 1000) is not null;

\echo '== 2. areas and prices'
select pg_temp.as_user('fo');
select set_vehicle_area(pg_temp.veh('KA01TR1111'), 12.97, 77.59, 50000, 'CITY', 'Bengaluru') is not null;
select set_vehicle_rate(pg_temp.veh('KA01TR1111'), '{"use": "GOODS", "base": 500, "per_km": 30, "min_fare": 800, "night_pct": 20, "empty_return_pct": 50, "tolls_to_customer": true, "wait_per_min": 2}') is not null;
select set_vehicle_area(pg_temp.veh('KA01TC2222'), 12.97, 77.59, 30000, 'CITY', 'Bengaluru') is not null;
select set_vehicle_rate(pg_temp.veh('KA01TC2222'), '{"use": "EQUIPMENT", "base": 0, "per_hour": 400, "per_day": 2500}') is not null;
select 'a bad scope -> ' || pg_temp.expect_fail(format('select set_vehicle_area(%L, 12.9, 77.5, 5000, ''PLANET'')', pg_temp.veh('KA01TR1111')), 'scope is');
select 'an hourly use without an hourly price -> ' || pg_temp.expect_fail(format('select set_vehicle_rate(%L, ''{"use": "RENT", "base": 100}'')', pg_temp.veh('KA01TR1111')), 'check');
select pg_temp.check('owner preview, day: 500 + 300 + 150 empty return', (select price = 950 from preview_rate((select id from vehicle_rates where vehicle_id = pg_temp.veh('KA01TR1111')), 10, 1, pg_temp.ist(12))));
select pg_temp.check('owner preview, night: +20%', (select price = 1140 from preview_rate((select id from vehicle_rates where vehicle_id = pg_temp.veh('KA01TR1111')), 10, 1, pg_temp.ist(23))));
select pg_temp.check('owner preview, short job: the minimum fare', (select price = 800 and (parts->>'min_fare_applied')::boolean from preview_rate((select id from vehicle_rates where vehicle_id = pg_temp.veh('KA01TR1111')), 1, 1, pg_temp.ist(12))));
select pg_temp.as_user('fo2');
select set_vehicle_area(pg_temp.veh('KA02MT3333'), 12.98, 77.60, 40000, 'CITY', 'Bengaluru') is not null;
select set_vehicle_rate(pg_temp.veh('KA02MT3333'), '{"use": "GOODS", "base": 300, "per_km": 25}') is not null;
select pg_temp.as_user('fc');
select 'a stranger setting the truck''s price -> ' || pg_temp.expect_fail(format('select set_vehicle_rate(%L, ''{"use": "GOODS", "base": 1}'')', pg_temp.veh('KA01TR1111')), 'owner or an admin');
select pg_temp.check('a stranger can''t read the truck''s prices', not exists (select 1 from vehicle_rates where vehicle_id = pg_temp.veh('KA01TR1111')));

\echo '== 3. offers'
select pg_temp.as_user('fc');
select (create_booking(jsonb_build_object('use', 'GOODS', 'pickup', jsonb_build_object('lat', 12.97, 'lng', 77.59, 'label', 'Jayanagar'),
        'drop', jsonb_build_object('lat', 13.03, 'lng', 77.59, 'label', 'Hebbal'), 'km', 10, 'scheduled_at', pg_temp.ist(12),
        'goods', jsonb_build_object('size', 'L', 'weight_kg', 500, 'description', 'Sofa and boxes'), 'loading_help', true, 'helpers', 2,
        'photos', jsonb_build_array(me()::text || '/sofa.jpg'), 'notes', 'move-1'))).status = 'OPEN';
select pg_temp.check('the road distance is kept when it is plausible', (select km = 10 from bookings where id = pg_temp.bk('move-1')));
select pg_temp.check('no offers while the vehicles are not checked (PENDING)', not exists (select 1 from booking_offers(pg_temp.bk('move-1'))));
reset role; update vehicles set status = 'ACTIVE' where plate in (norm_plate('KA01TR1111'), norm_plate('KA01TC2222'), norm_plate('KA02MT3333')); set role authenticated;
select pg_temp.as_user('fc');
select pg_temp.check('two offers once checked', (select count(*) = 2 from booking_offers(pg_temp.bk('move-1'))));
select pg_temp.check('the truck''s price is 950 (day)', (select price = 950 and currency = 'INR' and parts->>'tolls' = 'CUSTOMER' from booking_offers(pg_temp.bk('move-1')) where kind = 'TRUCK'));
select pg_temp.check('the best match is the cheaper mini truck (550)', (select kind = 'MINI_TRUCK' and price = 550 from booking_offers(pg_temp.bk('move-1')) where best));
select pg_temp.check('the tractor (equipment hire) is not offered for goods', not exists (select 1 from booking_offers(pg_temp.bk('move-1')) where kind = 'TRACTOR'));
select pg_temp.as_user('fo');
select pg_temp.check('nobody else can read the customer''s offers', not exists (select 1 from booking_offers(pg_temp.bk('move-1'))));
select pg_temp.as_user('fc');
select (create_booking(jsonb_build_object('use', 'GOODS', 'pickup', jsonb_build_object('lat', 12.97, 'lng', 77.59), 'drop', jsonb_build_object('lat', 13.03, 'lng', 77.59),
        'km', 10, 'goods', jsonb_build_object('weight_kg', 2000), 'notes', 'heavy'))).status = 'OPEN';
select pg_temp.check('too heavy for the mini truck (1,000 kg): only the truck', (select array_agg(kind) = array['TRUCK'] from booking_offers(pg_temp.bk('heavy'))));
select pg_temp.check('a far drop is outside both CITY areas', (select count(*) = 0 from booking_offers((create_booking(jsonb_build_object('use', 'GOODS',
        'pickup', jsonb_build_object('lat', 12.97, 'lng', 77.59), 'drop', jsonb_build_object('lat', 12.30, 'lng', 76.64), 'notes', 'far'))).id)));
select 'a fourth open booking -> ' || pg_temp.expect_fail('select create_booking(''{"use": "RENT", "hours": 2, "pickup": {"lat": 12.97, "lng": 77.59}}'')', 'too many open bookings');
select cancel_booking(pg_temp.bk('far')) is not null;
select cancel_booking(pg_temp.bk('heavy')) is not null;

\echo '== 4. pick, decline, accept, complete'
select pg_temp.check('the customer picks the best match', (select status = 'OFFERED' and price = 550 from choose_offer(pg_temp.bk('move-1'))));
select pg_temp.as_user('fo2');
select pg_temp.check('the owner was told', exists (select 1 from notifications where profile_id = me() and kind = 'BOOKING_OFFER'));
select pg_temp.check('the owner sees it waiting', exists (select 1 from vehicle_bookings() where status = 'OFFERED' and loading_help and helpers = 2));
select pg_temp.check('the owner declines: open again', (select status = 'OPEN' from respond_booking(pg_temp.bk('move-1'), false)));
select pg_temp.as_user('fc');
select pg_temp.check('the vehicle that declined is not offered again', not exists (select 1 from booking_offers(pg_temp.bk('move-1')) where kind = 'MINI_TRUCK'));
select pg_temp.check('the customer picks the truck', (select status = 'OFFERED' and price = 950 from choose_offer(pg_temp.bk('move-1'), pg_temp.veh('KA01TR1111'))));
reset role; insert into vehicle_members (vehicle_id, profile_id, role) values (pg_temp.veh('KA01TR1111'), pg_temp.pid('fd'), 'ADMIN'), (pg_temp.veh('KA01TR1111'), pg_temp.pid('ft'), 'ADMIN'); set role authenticated;
select pg_temp.as_user('fd');
select 'a teen as the driver -> ' || pg_temp.expect_fail(format('select respond_booking(%L, true, %L)', pg_temp.bk('move-1'), pg_temp.pid('ft')), '18 or over');
select 'a stranger as the driver -> ' || pg_temp.expect_fail(format('select respond_booking(%L, true, %L)', pg_temp.bk('move-1'), pg_temp.pid('fc')), 'one of this vehicle');
select pg_temp.check('the admin accepts and drives', (select status = 'BOOKED' and driver_id = me() from respond_booking(pg_temp.bk('move-1'), true)));
select pg_temp.as_user('fc');
select pg_temp.check('the customer gets the driver''s phone while booked', contact_for_booking(pg_temp.bk('move-1')) is not null);
select 'the customer starting it -> ' || pg_temp.expect_fail(format('select start_booking(%L)', pg_temp.bk('move-1')), 'booked driver');
select pg_temp.as_user('fd');
select start_booking(pg_temp.bk('move-1')) is not null;
select pg_temp.check('complete with 10 minutes waiting and 120 tolls: 950 + 20 + 120', (select status = 'COMPLETED' and final_price = 1090 from complete_booking(pg_temp.bk('move-1'), 10, 120)));
select pg_temp.check('no phone after it is done', contact_for_booking(pg_temp.bk('move-1')) is null);
select rate_booking(pg_temp.bk('move-1'), 1, 'Ready on time');
select pg_temp.as_user('fc');
select rate_booking(pg_temp.bk('move-1'), 1, 'Careful with the sofa');
select 'rating twice -> ' || pg_temp.expect_fail(format('select rate_booking(%L, 1)', pg_temp.bk('move-1')), 'already rated');
reset role;
select pg_temp.check('both ratings count in person trust', (select trust_up = 1 from profiles where auth_uid = 'fd') and (select trust_up = 1 from profiles where auth_uid = 'fc'));
set role authenticated;

\echo '== 5. equipment hire and expiry'
select pg_temp.as_user('fc');
select (create_booking('{"use": "EQUIPMENT", "hours": 30, "pickup": {"lat": 12.97, "lng": 77.59}, "notes": "plough"}')).status = 'OPEN';
select pg_temp.check('30 hours of tractor: 2 days at 2,500', (select kind = 'TRACTOR' and price = 5000 and best from booking_offers(pg_temp.bk('plough'))));
select choose_offer(pg_temp.bk('plough')) is not null;
reset role; update bookings set respond_by = now() - interval '1 minute' where notes = 'plough'; set role authenticated;
select pg_temp.as_user('fc');
select pg_temp.check('an unanswered pick reopens, and that vehicle is not offered again', (select status = 'OPEN' from my_bookings() where notes = 'plough')
       and not exists (select 1 from booking_offers(pg_temp.bk('plough'))));

\echo '== 6. fleet dashboard'
select pg_temp.as_user('fo');
select pg_temp.check('my two vehicles', (select count(*) = 2 from fleet_vehicles()));
select pg_temp.check('the truck: 1 job, 1,090 INR', (select jobs_30d = 1 and earned_30d = '{"INR": 1090.00}'::jsonb and areas = 1 and rates = 1 from fleet_vehicles() where plate = norm_plate('KA01TR1111')));
select pg_temp.check('drivers: Dinesh on the truck with 1 job', (select jobs_30d = 1 from fleet_drivers() where name = 'Dinesh Driver'));
select pg_temp.check('jobs list has the booking', exists (select 1 from fleet_jobs() where source = 'BOOKING' and amount = 1090));
select pg_temp.check('payouts: 1,090 INR for the truck and Dinesh', (select gross = 1090 and jobs = 1 and currency = 'INR' from fleet_payouts(now() - interval '1 day', now() + interval '1 day') where driver_name = 'Dinesh Driver'));
select pg_temp.as_user('fc');
select pg_temp.check('someone else''s fleet is empty for me', not exists (select 1 from fleet_vehicles()) and not exists (select 1 from fleet_payouts()));

\echo '== 7. today''s rides are untouched'
select 'a truck ride through request_ride -> ' || pg_temp.expect_fail('select request_ride(''TRUCK'', 12.97, 77.59, '''', 13.0, 77.6, '''', 5, 0)', 'bike, auto, or cab');
