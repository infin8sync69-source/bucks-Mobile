-- launch_open_listings.sql: with the gate open, pages go live on creation; DRIVER pages and vehicles keep their checks; closing the gate restores the old rule.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when cond then 'ok ' || label else 'FAIL ' || label end $$;

-- run_all.sh closes the gate for the older suites; this suite opens it.
update public.settings set value = 0 where key = 'golive_gate';

set role authenticated;
select pg_temp.as_user('lo1'); select (public.ensure_profile('Lata Owner', '9000000951')).id is not null;

\echo '== 1. Gate open: business, skill and property pages go live on creation'
insert into listings (kind, owner_id, title, category, area, location) values ('BUSINESS', me(), 'Lata Snacks', 'Snacks', 'Indiranagar', geo(12.97, 77.64));
insert into listings (kind, owner_id, title, category, area, location) values ('SKILL', me(), 'Lata Tutor', 'Tutor', 'Indiranagar', geo(12.97, 77.64));
insert into listings (kind, owner_id, title, category, area, location, details)
  values ('ASSET', me(), 'Lata Flat', 'Flat', 'Indiranagar', geo(12.97, 77.64), '{"mode":"RENT","price":38000,"price_unit":"MONTH"}');
reset role;
select pg_temp.check('business live on creation', (select status from listings where title = 'Lata Snacks') = 'LIVE');
select pg_temp.check('skill live on creation', (select status from listings where title = 'Lata Tutor') = 'LIVE');
select pg_temp.check('property live on creation', (select status from listings where title = 'Lata Flat') = 'LIVE');
select pg_temp.check('the owner is told a new page is live, once', (select count(*) from notifications where profile_id = (select id from profiles where name = 'Lata Owner') and kind = 'LISTING_LIVE' and title = 'Lata Snacks is live') = 1);

\echo '== 2. DRIVER pages keep the old gate'
insert into listings (kind, owner_id, title, category, area, location) values ('DRIVER', (select id from profiles where name = 'Lata Owner'), 'Lata Rides', 'Driver', 'Indiranagar', geo(12.97, 77.64));
select pg_temp.check('driver page stays pending', (select status from listings where title = 'Lata Rides') = 'PENDING');

\echo '== 3. Vehicles are untouched: a new vehicle is still PENDING until staff activate it'
insert into vehicles (owner_id, kind, plate) values ((select id from profiles where name = 'Lata Owner'), 'BIKE', 'KA01LO0001');
select pg_temp.check('vehicle still pending', (select status from vehicles where plate = 'KA01LO0001') = 'PENDING');

\echo '== 4. The nightly document job no longer suspends open pages'
select public.expire_documents();
select pg_temp.check('business still live after expiry job', (select status from listings where title = 'Lata Snacks') = 'LIVE');

\echo '== 5. A page suspended by staff (not a document hold) stays suspended'
update listings set status = 'SUSPENDED', compliance_hold = false where title = 'Lata Tutor';
select public.try_go_live((select id from listings where title = 'Lata Tutor'));
select pg_temp.check('staff suspension kept', (select status from listings where title = 'Lata Tutor') = 'SUSPENDED');

\echo '== 6. Closing the gate restores the old rule for new pages; live pages stay live'
update public.settings set value = 1 where key = 'golive_gate';
set role authenticated;
select pg_temp.as_user('lo1');
insert into listings (kind, owner_id, title, category, area, location) values ('BUSINESS', me(), 'Lata Sweets', 'Sweets', 'Indiranagar', geo(12.97, 77.64));
reset role;
select pg_temp.check('new page pending when gate closed', (select status from listings where title = 'Lata Sweets') = 'PENDING');
select pg_temp.check('earlier page still live', (select status from listings where title = 'Lata Snacks') = 'LIVE');
