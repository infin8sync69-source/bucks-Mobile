-- global_countries.sql: the per-country switch (only IN on), phone numbers, a currency on every price, addresses in any format, and the
-- switch at sign-up, locale, addresses, bookings, vehicle areas and page currency. Every line prints ok or FAIL.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_phone(u text, ph text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'phone_number', ph)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.country(p uuid) returns text language sql security definer as $$ select country from public.profiles where id = p $$;
create or replace function pg_temp.lid(t text) returns uuid language sql security definer as $$ select id from public.listings where title = t $$;

\echo '== 1. the switch: only India is on'
reset role;
select pg_temp.check('India is on, nothing else', (select array_agg(code) = array['IN'] from countries where enabled));
select pg_temp.check('every country has a known currency', not exists (select 1 from countries c left join currencies u on u.code = c.currency where u.code is null));
select pg_temp.check('existing prices stay in rupees', not exists (select 1 from listings where currency <> 'INR') and not exists (select 1 from orders where currency <> 'INR'));
set role authenticated;
select pg_temp.as_phone('gl_in', '+919000001401'); select (ensure_profile('Isha India', '')).id is not null;
select pg_temp.check('a new Indian number signs up and takes country IN', pg_temp.country(me()) = 'IN');
select pg_temp.check('the picker lists India only', (select array_agg(code) = array['IN'] from countries_list()));
select pg_temp.check('staff screens can list every country', (select count(*) > 10 from countries_list(true)));

\echo '== 2. phone numbers'
select pg_temp.check('10 digits → +91', phone_e164('97319 67996') = '+919731967996');
select pg_temp.check('a leading 0 is dropped', phone_e164('09731967996') = '+919731967996');
select pg_temp.check('+91 as typed', phone_e164('+91 97319-67996') = '+919731967996');
select pg_temp.check('an Indian number must start 6-9', phone_e164('5731967996') is null);
select pg_temp.check('a Portuguese mobile with +', phone_e164('+351 912 345 678') = '+351912345678');
select pg_temp.check('a UK mobile typed with 0 and the country', phone_e164('07700 900123', 'GB') = '+447700900123');
select pg_temp.check('00 works like +', phone_e164('00351912345678') = '+351912345678');
select pg_temp.check('+1 is the US unless the person said Canada', phone_country('+14155550123') = 'US' and phone_country('+14165550123', 'CA') = 'CA');
select pg_temp.check('sign_in_check: India ok', (select (j->>'ok')::boolean and j->>'country' = 'IN' from (select sign_in_check('9731967996') j) x));
select pg_temp.check('sign_in_check: Portugal is off', (select not (j->>'ok')::boolean and j->>'reason' = 'COUNTRY_OFF' and j->>'country' = 'PT' from (select sign_in_check('+351912345678') j) x));
select pg_temp.check('sign_in_check: nonsense is INVALID', (select j->>'reason' = 'INVALID' from (select sign_in_check('12345') j) x));
select pg_temp.as_phone('gl_pt', '+351912345678');
select 'a new Portuguese number -> ' || pg_temp.expect_fail('select ensure_profile(''Pedro'')', 'not available in your country');

\echo '== 3. locale'
select pg_temp.as_phone('gl_in', '+919000001401');
select set_my_locale('PT', 'pt-PT');
select pg_temp.check('a country that is off is not stored; the language is', pg_temp.country(me()) = 'IN');
select 'not a country code -> ' || pg_temp.expect_fail('select set_my_locale(''Portugal'', ''pt'')', 'check');

\echo '== 4. addresses'
insert into addresses (profile_id, name, phone, line1, city, state, pincode) values (me(), 'Isha', '9731967996', '12 MG Road', 'Bengaluru', 'Karnataka', '560001');
select pg_temp.check('an Indian address keeps today''s form', (select phone = '9731967996' and country = 'IN' from addresses where profile_id = me()));
select 'a 5-digit PIN -> ' || pg_temp.expect_fail('insert into addresses (profile_id, name, phone, line1, city, state, pincode) values (me(), ''I'', ''9731967996'', ''12 MG Road'', ''B'', ''K'', ''56001'')', '6-digit pincode');
select 'an Indian address without a state -> ' || pg_temp.expect_fail('insert into addresses (profile_id, name, phone, line1, city, state, pincode) values (me(), ''I'', ''9731967996'', ''12 MG Road'', ''B'', '''', ''560001'')', 'state');
select 'a Portuguese address while Portugal is off -> ' || pg_temp.expect_fail('insert into addresses (profile_id, country, name, phone, line1, city, state, pincode) values (me(), ''PT'', ''I'', ''912345678'', ''Rua Augusta 1'', ''Lisboa'', '''', ''1100-048'')', 'not available');

\echo '== 5. page currency'
insert into listings (kind, owner_id, title, category, area, location) values ('BUSINESS', me(), 'Isha Spices', 'Grocery', 'Bengaluru', geo(12.97, 77.59));
select pg_temp.check('a new page prices in INR', (select currency = 'INR' from listings where title = 'Isha Spices'));
select 'switching to EUR while no euro country is on -> ' || pg_temp.expect_fail(format('select set_listing_currency(%L, ''EUR'')', pg_temp.lid('Isha Spices')), 'not available');
select 'writing the column directly -> ' || pg_temp.expect_fail('update listings set currency = ''USD'' where title = ''Isha Spices''', 'set_listing_currency');
select 'a new page in USD while the US is off -> ' || pg_temp.expect_fail('insert into listings (kind, owner_id, title, currency) values (''BUSINESS'', me(), ''Dollar Shop'', ''USD'')', 'not available');

\echo '== 6. bookings and vehicle areas'
select 'a booking from Lisbon -> ' || pg_temp.expect_fail('select create_booking(''{"use": "RENT", "hours": 2, "pickup": {"lat": 38.72, "lng": -9.14, "country": "PT"}}'')', 'not available');
select 'a booking from India to Portugal -> ' || pg_temp.expect_fail('select create_booking(''{"use": "GOODS", "pickup": {"lat": 12.97, "lng": 77.59, "country": "IN"}, "drop": {"lat": 38.72, "lng": -9.14, "country": "PT"}}'')', 'not available');
select pg_temp.check('a booking in India is in INR whatever the app sent', (select currency = 'INR' from create_booking('{"use": "RENT", "hours": 2, "currency": "EUR", "pickup": {"lat": 12.97, "lng": 77.59}}')));
insert into vehicles (owner_id, kind, plate) values (me(), 'TRUCK', 'KA05GL0001');
select 'an area that reaches Portugal -> ' || pg_temp.expect_fail(format('select set_vehicle_area(%L, 12.97, 77.59, 50000, ''CROSS_BORDER'', ''x'', array[''IN'', ''PT''])', (select id from vehicles where owner_id = me())), 'not available');

\echo '== 7. staff switch Portugal on'
reset role;
insert into staff (profile_id) select id from profiles where auth_uid = 'gl_in' on conflict do nothing;
set role authenticated;
select pg_temp.as_phone('gl_x', '+919000001402'); select (ensure_profile('Xavier', '')).id is not null;
select 'a non-staff switch -> ' || pg_temp.expect_fail('select set_country_enabled(''PT'', true)', 'staff only');
select pg_temp.as_phone('gl_in', '+919000001401');
select pg_temp.check('staff switch Portugal on', set_country_enabled('pt', true));
select pg_temp.as_phone('gl_pt', '+351912345678');
select pg_temp.check('now a Portuguese number signs up, country PT', (select country = 'PT' from ensure_profile('Pedro')));
insert into addresses (profile_id, country, name, phone, line1, city, state, pincode) values (me(), 'pt', 'Pedro', '912 345 678', 'Rua Augusta 1', 'Lisboa', '', '1100-048');
select pg_temp.check('a Portuguese address: phone stored as +351…, no region needed', (select phone = '+351912345678' and country = 'PT' from addresses where profile_id = me()));
select 'a wrong Portuguese postcode -> ' || pg_temp.expect_fail('insert into addresses (profile_id, country, name, phone, line1, city, pincode) values (me(), ''PT'', ''P'', ''912345678'', ''Rua Augusta 1'', ''Lisboa'', ''1100'')', 'código postal');
insert into listings (kind, owner_id, title, category, area, location) values ('BUSINESS', me(), 'Pastelaria Pedro', 'Bakery', 'Lisboa', geo(38.71, -9.14));
select pg_temp.check('the page can price in EUR before its first order', set_listing_currency(pg_temp.lid('Pastelaria Pedro'), 'eur') = 'EUR');
reset role;
insert into orders (listing_id, buyer_id, lines, subtotal, status, accept_by, payment, delivery_mode)
values (pg_temp.lid('Pastelaria Pedro'), pg_temp.pid('gl_in'), '[{"name": "Pastel de nata", "price": 2, "qty": 1}]', 2, 'PLACED', now() + interval '5 minutes', 'COD', 'PICKUP');
select pg_temp.check('the order takes the page''s currency', (select currency = 'EUR' from orders where listing_id = pg_temp.lid('Pastelaria Pedro')));
set role authenticated;
select pg_temp.as_phone('gl_pt', '+351912345678');
select 'changing the currency after an order -> ' || pg_temp.expect_fail(format('select set_listing_currency(%L, ''INR'')', pg_temp.lid('Pastelaria Pedro')), 'after the first order');
select pg_temp.check('a booking in Lisbon is in EUR', (select currency = 'EUR' from create_booking('{"use": "RENT", "hours": 2, "pickup": {"lat": 38.72, "lng": -9.14, "country": "PT"}}')));

\echo '== 8. switched off again: nobody already in is locked out'
select pg_temp.as_phone('gl_in', '+919000001401');
select pg_temp.check('staff switch Portugal off', not set_country_enabled('PT', false));
select pg_temp.as_phone('gl_pt', '+351912345678');
select pg_temp.check('Pedro still signs in', (select id is not null from ensure_profile('Pedro')));
select pg_temp.as_phone('gl_pt2', '+351912345679');
select 'a new Portuguese number -> ' || pg_temp.expect_fail('select ensure_profile(''Paula'')', 'not available in your country');
