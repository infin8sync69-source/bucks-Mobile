-- Taxi and auto booking, end to end, with a pass/fail check on every step (QA BUG-055). dispatch_scenarios.sql walks one auto ride and
-- prints what it sees; this suite checks the same flow for both kinds: who gets rung, the fare, claiming, arrival and PIN, completing,
-- paying, cancelling after a match, handing a trip back, and what an offline or unverified driver cannot do.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- Walked in milliseconds and without moving anyone: the clock and distance checks are off, as in dispatch_scenarios.sql.
update public.settings set value = 0 where key in ('min_trip_seconds', 'arrive_radius_m', 'complete_radius_m', 'presence_max_speed_mps');

create or replace function pg_temp.check(ok boolean, what text) returns text language sql as $$ select case when ok then 'ok ' else 'FAIL ' end || what $$;
create or replace function pg_temp.fails(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want;
exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok refused: ' || want else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.t(k text) returns uuid language sql as $$ select current_setting('t.' || k)::uuid $$;
create or replace function pg_temp.status(k text) returns text language sql security definer as $$ select status from public.tasks where id = current_setting('t.' || k)::uuid $$;
create or replace function pg_temp.pin(k text) returns text language sql security definer as $$ select pin from public.tasks where id = current_setting('t.' || k)::uuid $$;
-- What a ride of this kind and length costs under the live settings.
create or replace function pg_temp.fare(kind text, km numeric) returns int language sql security definer as $$
  select round(public.dispatch_cfg('fare_base', 20) + public.dispatch_cfg('fare_' || lower(kind) || '_per_km', case kind when 'AUTO' then 12 else 18 end) * km)::int $$;

set role authenticated;
select pg_temp.as_user('rf_kavya');  select (public.ensure_profile('Kavya (rider)', '9000001001')).id is not null;
select pg_temp.as_user('rf_meera');  select (public.ensure_profile('Meera (rider)', '9000001002')).id is not null;
select pg_temp.as_user('rf_suresh'); select (public.ensure_profile('Suresh (auto)', '9000001003')).id is not null;
select pg_temp.as_user('rf_imran');  select (public.ensure_profile('Imran (cab)', '9000001004')).id is not null;
select pg_temp.as_user('rf_new');    select (public.ensure_profile('New driver (cab, not verified)', '9000001005')).id is not null;

-- Three drivers near Jayanagar: an auto and a cab, verified and online, and a cab still waiting for its documents (it cannot go online).
select pg_temp.as_user('rf_suresh'); insert into vehicles (owner_id, kind, model, plate) values (me(), 'AUTO', 'Bajaj RE', 'KA01RF0001');
select pg_temp.as_user('rf_imran');  insert into vehicles (owner_id, kind, model, plate) values (me(), 'CAB', 'Maruti Dzire', 'KA01RF0002');
select pg_temp.as_user('rf_new');    insert into vehicles (owner_id, kind, model, plate) values (me(), 'CAB', 'Toyota Etios', 'KA01RF0003');
reset role; update vehicles set status = 'ACTIVE' where plate in ('KA01RF0001', 'KA01RF0002'); set role authenticated;
select pg_temp.as_user('rf_suresh'); insert into driver_presence (profile_id, vehicle_id, kind, online, location) select me(), id, 'AUTO', true, geo(12.9260, 77.5940) from vehicles where plate = 'KA01RF0001';
select pg_temp.as_user('rf_imran');  insert into driver_presence (profile_id, vehicle_id, kind, online, location) select me(), id, 'CAB', true, geo(12.9262, 77.5944) from vehicles where plate = 'KA01RF0002';
select pg_temp.as_user('rf_new');
select pg_temp.fails($$insert into driver_presence (profile_id, vehicle_id, kind, online, location) select me(), id, 'CAB', true, geo(12.9258, 77.5936) from vehicles where plate = 'KA01RF0003'$$, 'row-level security');

\echo '== 1. What a rider cannot book'
select pg_temp.as_user('rf_kavya');
select pg_temp.fails($$select request_ride('BIKE', 12.9250, 77.5938, 'A', 12.9757, 77.6063, 'B', 7.2, 0)$$, 'bikes carry goods only');
select pg_temp.fails($$select request_ride('TRUCK', 12.9250, 77.5938, 'A', 12.9757, 77.6063, 'B', 7.2, 0)$$, 'choose an auto or a cab');
select pg_temp.fails($$select request_ride('AUTO', 12.9250, 77.5938, 'A', 12.9251, 77.5938, 'B', 0.01, 0)$$, 'too short');
select pg_temp.fails($$select request_ride('CAB', 12.9250, 77.5938, 'A', 13.0, 200.0, 'B', 7.2, 0)$$, 'not valid');

\echo '== 2. An auto request rings auto drivers only, at the auto fare the server works out'
select set_config('t.auto', (request_ride('AUTO', 12.9250, 77.5938, 'Jayanagar 4th block', 12.9757, 77.6063, 'MG Road', 7.2, 1)).id::text, false) is not null;
select pg_temp.check(km = 7.2 and fare = pg_temp.fare('AUTO', 7.2), 'auto fare from the server (' || fare || '), not the app''s 1') from tasks_geo where id = pg_temp.t('auto');
select pg_temp.fails($$select request_ride('CAB', 12.9250, 77.5938, 'A', 12.9757, 77.6063, 'B', 7.2, 0)$$, 'already have a ride');
select pg_temp.as_user('rf_suresh'); select pg_temp.check(exists (select 1 from open_tasks_near(12.9260, 77.5940) where id = pg_temp.t('auto')), 'the auto driver is rung');
select pg_temp.check((select pin from open_tasks_near(12.9260, 77.5940) where id = pg_temp.t('auto')) = '', 'the ring does not show the PIN');
select pg_temp.as_user('rf_imran');  select pg_temp.check(not exists (select 1 from open_tasks_near(12.9262, 77.5944) where id = pg_temp.t('auto')), 'the cab driver is not rung for an auto');
select pg_temp.check(not claim_task(pg_temp.t('auto')), 'the cab driver cannot claim an auto ride');

\echo '== 3. A cab request rings cab drivers only, and costs more than the same trip by auto'
select pg_temp.as_user('rf_meera');
select set_config('t.cab', (request_ride('CAB', 12.9250, 77.5938, 'Jayanagar 4th block', 12.9757, 77.6063, 'MG Road', 7.2, 1)).id::text, false) is not null;
select pg_temp.check(fare = pg_temp.fare('CAB', 7.2) and fare > pg_temp.fare('AUTO', 7.2), 'cab fare ' || fare || ' > auto fare ' || pg_temp.fare('AUTO', 7.2)) from tasks_geo where id = pg_temp.t('cab');
select pg_temp.as_user('rf_imran');  select pg_temp.check(exists (select 1 from open_tasks_near(12.9262, 77.5944) where id = pg_temp.t('cab')), 'the cab driver is rung');
select pg_temp.as_user('rf_suresh'); select pg_temp.check(not exists (select 1 from open_tasks_near(12.9260, 77.5940) where id = pg_temp.t('cab')), 'the auto driver is not rung for a cab');
select pg_temp.as_user('rf_new');    select pg_temp.fails(format($$select claim_task(%L)$$, pg_temp.t('cab')), 'go online first');

\echo '== 4. The auto ride: claim, arrive, PIN, complete, pay'
select pg_temp.as_user('rf_suresh');
select pg_temp.check(claim_task(pg_temp.t('auto')), 'the auto driver claims it');
select pg_temp.check(not claim_task(pg_temp.t('auto')), 'claiming twice does nothing');
select pg_temp.as_user('rf_kavya');
select pg_temp.check(status = 'MATCHED', 'the rider sees MATCHED') from my_open_task();
select pg_temp.check(plate like '%0001' and model = 'Bajaj RE', 'the rider sees the auto and its plate') from task_driver(pg_temp.t('auto'));
select pg_temp.as_user('rf_suresh');
select pg_temp.check((advance_task(pg_temp.t('auto'), 'ARRIVED')).status = 'ARRIVED', 'arrived at the pickup');
select (advance_task(pg_temp.t('auto'), 'IN_PROGRESS', '0000')).status is not null;
select pg_temp.check(pg_temp.status('auto') = 'ARRIVED', 'a wrong PIN does not start the trip');
select pg_temp.check((advance_task(pg_temp.t('auto'), 'IN_PROGRESS', pg_temp.pin('auto'))).status = 'IN_PROGRESS', 'the rider''s PIN starts it');
select pg_temp.fails(format($$select release_task(%L, 'OTHER')$$, pg_temp.t('auto')), 'before the trip starts');
select pg_temp.check((advance_task(pg_temp.t('auto'), 'COMPLETED')).status = 'COMPLETED', 'completed at the drop');
select pg_temp.fails(format($$select advance_task(%L, 'PAID', null, 'Cash')$$, pg_temp.t('auto')), 'cannot go');
select pg_temp.check(not exists (select 1 from my_open_task()), 'the driver is free again');
select pg_temp.as_user('rf_kavya');
select pg_temp.check((advance_task(pg_temp.t('auto'), 'PAID', null, 'UPI')).status = 'PAID', 'the rider pays');
select pg_temp.check(paid_with = 'UPI', 'paid by UPI is recorded') from tasks_geo where id = pg_temp.t('auto');
select pg_temp.check(not exists (select 1 from my_open_task()), 'nothing open for the rider after paying');

\echo '== 5. The cab ride: the rider cancels after a match, and the driver can take the next one'
select pg_temp.as_user('rf_imran');
select pg_temp.check(claim_task(pg_temp.t('cab')), 'the cab driver claims it');
select pg_temp.as_user('rf_meera');
select pg_temp.check((cancel_task(pg_temp.t('cab'), 'PLANS_CHANGED')).status = 'CANCELLED', 'the rider cancels');
select pg_temp.as_user('rf_imran');
select pg_temp.check(not exists (select 1 from my_open_task()), 'the cancelled ride leaves the driver''s screen');
select pg_temp.as_user('rf_meera');
select set_config('t.cab2', (request_ride('CAB', 12.9250, 77.5938, 'Jayanagar', 12.9352, 77.6245, 'Koramangala', 5.1, 1)).id::text, false) is not null;
select pg_temp.as_user('rf_imran');
select pg_temp.check(claim_task(pg_temp.t('cab2')), 'the same driver takes the next cab ride');

\echo '== 6. Handing a trip back before it starts puts it back in the search'
select pg_temp.check((release_task(pg_temp.t('cab2'), 'OTHER')).status = 'SEARCHING', 'handed back: searching again');
select pg_temp.check(driver_id is null, 'nobody holds it') from tasks_geo where id = pg_temp.t('cab2');
select pg_temp.as_user('rf_meera');
select pg_temp.check(status = 'SEARCHING', 'the rider sees it searching again') from my_open_task();
select pg_temp.check((cancel_task(pg_temp.t('cab2'), 'PLANS_CHANGED')).status = 'CANCELLED', 'and can still cancel it');

\echo '== 7. An offline driver is not rung and cannot claim'
select pg_temp.as_user('rf_kavya');
select set_config('t.auto2', (request_ride('AUTO', 12.9250, 77.5938, 'Jayanagar', 12.9352, 77.6245, 'Koramangala', 5.1, 1)).id::text, false) is not null;
select pg_temp.as_user('rf_suresh'); update driver_presence set online = false where profile_id = me();
select pg_temp.check(not exists (select 1 from open_tasks_near(12.9260, 77.5940) where id = pg_temp.t('auto2')), 'offline: not rung');
select pg_temp.fails(format($$select claim_task(%L)$$, pg_temp.t('auto2')), 'go online first');
update driver_presence set online = true where profile_id = me();
select pg_temp.check(claim_task(pg_temp.t('auto2')), 'back online: claims it');
reset role;
