-- Choose your ride (QA BUG-055 review, ride_picker.sql): the list of free autos and cabs a rider sees before booking, what it
-- shows and hides, ringing only the drivers picked, widening to everyone, and pick ids that went stale.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
update public.settings set value = 0 where key in ('min_trip_seconds', 'arrive_radius_m', 'complete_radius_m', 'presence_max_speed_mps', 'rate_limits_on');

create or replace function pg_temp.check(ok boolean, what text) returns text language sql as $$ select case when ok then 'ok ' else 'FAIL ' end || what $$;
create or replace function pg_temp.fails(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want;
exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok refused: ' || want else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.t(k text) returns uuid language sql as $$ select current_setting('t.' || k)::uuid $$;
create or replace function pg_temp.pid(u text) returns uuid language sql security definer as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.only_of(k text) returns uuid[] language sql security definer as $$ select only_riders from public.tasks where id = current_setting('t.' || k)::uuid $$;
create or replace function pg_temp.cfg(k text, d numeric) returns numeric language sql security definer as $$ select public.dispatch_cfg(k, d) $$;
create or replace function pg_temp.status(k text) returns text language sql security definer as $$ select status from public.tasks where id = current_setting('t.' || k)::uuid $$;
-- The pick id the current rider sees for the vehicle with this plate ending.
create or replace function pg_temp.pick(tail text) returns uuid language sql as $$ select pick from public.ride_options(12.9250, 77.5938) where plate = '••' || tail $$;

set role authenticated;
select pg_temp.as_user('rp_asha');  select (public.ensure_profile('Asha (rider)', '9000002001')).id is not null;
select pg_temp.as_user('rp_ravi');  select (public.ensure_profile('Ravi (rider)', '9000002002')).id is not null;
select pg_temp.as_user('rp_neha');  select (public.ensure_profile('Neha (rider)', '9000002003')).id is not null;
select pg_temp.as_user('rp_a1');    select (public.ensure_profile('Auto one', '9000002011')).id is not null;
select pg_temp.as_user('rp_a2');    select (public.ensure_profile('Auto two', '9000002012')).id is not null;
select pg_temp.as_user('rp_c1');    select (public.ensure_profile('Cab one', '9000002013')).id is not null;
select pg_temp.as_user('rp_far');   select (public.ensure_profile('Auto far away', '9000002014')).id is not null;
select pg_temp.as_user('rp_stale'); select (public.ensure_profile('Auto, phone lost signal', '9000002015')).id is not null;

select pg_temp.as_user('rp_a1');    insert into vehicles (owner_id, kind, model, plate) values (me(), 'AUTO', 'Bajaj RE', 'KA01RP1111');
select pg_temp.as_user('rp_a2');    insert into vehicles (owner_id, kind, model, plate) values (me(), 'AUTO', 'Piaggio Ape', 'KA01RP2222');
select pg_temp.as_user('rp_c1');    insert into vehicles (owner_id, kind, model, plate) values (me(), 'CAB', 'Maruti Dzire', 'KA01RP3333');
select pg_temp.as_user('rp_far');   insert into vehicles (owner_id, kind, model, plate) values (me(), 'AUTO', 'Bajaj RE', 'KA01RP4444');
select pg_temp.as_user('rp_stale'); insert into vehicles (owner_id, kind, model, plate) values (me(), 'AUTO', 'Bajaj RE', 'KA01RP5555');
reset role; update vehicles set status = 'ACTIVE' where plate like 'KA01RP%'; set role authenticated;
select pg_temp.as_user('rp_a1');    insert into driver_presence (profile_id, vehicle_id, kind, online, location) select me(), id, 'AUTO', true, geo(12.9262, 77.5944) from vehicles where plate = 'KA01RP1111';
select pg_temp.as_user('rp_a2');    insert into driver_presence (profile_id, vehicle_id, kind, online, location) select me(), id, 'AUTO', true, geo(12.9290, 77.5960) from vehicles where plate = 'KA01RP2222';
select pg_temp.as_user('rp_c1');    insert into driver_presence (profile_id, vehicle_id, kind, online, location) select me(), id, 'CAB', true, geo(12.9255, 77.5940) from vehicles where plate = 'KA01RP3333';
select pg_temp.as_user('rp_far');   insert into driver_presence (profile_id, vehicle_id, kind, online, location) select me(), id, 'AUTO', true, geo(13.1000, 77.5938) from vehicles where plate = 'KA01RP4444';
select pg_temp.as_user('rp_stale'); insert into driver_presence (profile_id, vehicle_id, kind, online, location) select me(), id, 'AUTO', true, geo(12.9251, 77.5939) from vehicles where plate = 'KA01RP5555';
reset role; alter table driver_presence disable trigger user;
update driver_presence set updated_at = now() - interval '1 hour' where profile_id = pg_temp.pid('rp_stale');
alter table driver_presence enable trigger user; set role authenticated;

\echo '== 1. The list: free autos near me, nearest first, with the price'
select pg_temp.as_user('rp_asha');
select pg_temp.check((select array_agg(plate order by distance_m) from ride_options(12.9250, 77.5938, 'AUTO')) = array['••1111', '••2222'],
  'autos in range only, nearest first (not the cab, the far one or the stale one)');
select pg_temp.check((select count(*) from ride_options(12.9250, 77.5938)) = 3, 'without a kind, autos and cabs together');
select pg_temp.check((select bool_and(base = round(pg_temp.cfg('fare_base', 20)) and per_km = round(pg_temp.cfg('fare_' || lower(kind) || '_per_km', 0))) from ride_options(12.9250, 77.5938)),
  'base and per-km price are the ones request_ride charges');
select pg_temp.check((select bool_and(distance_m % 100 = 0 and distance_m >= 100) from ride_options(12.9250, 77.5938)), 'distance is rounded to 100 m');
select pg_temp.check((select bool_and(plate not like '%KA01%' and length(plate) = 6) from ride_options(12.9250, 77.5938)), 'only the last 4 of the plate');
select pg_temp.check(not exists (select 1 from ride_options(12.9250, 77.5938) o join profiles p on p.id = o.pick), 'the pick id is not the driver''s id');
select pg_temp.fails($$select * from ride_options(12.9250, 77.5938, 'TRUCK')$$, 'choose a bike, auto, or cab');
select set_config('t.asha_pick', pg_temp.pick('1111')::text, false) is not null;
select pg_temp.as_user('rp_ravi');
select pg_temp.check(pg_temp.pick('1111') <> pg_temp.t('asha_pick'), 'another rider sees a different pick id for the same driver');
select pg_temp.as_user('rp_a1');
select pg_temp.check(not exists (select 1 from ride_options(12.9262, 77.5944) where plate = '••1111'), 'a driver does not see themself');
select pg_temp.fails($$select ride_picks_resolve(array[gen_random_uuid()], me(), 'AUTO', 0, 0)$$, 'permission denied');

\echo '== 2. Ring only the one I picked'
select pg_temp.as_user('rp_asha');
select set_config('t.picked', (request_ride('AUTO', 12.9250, 77.5938, 'Jayanagar', 12.9757, 77.6063, 'MG Road', 7.2, 0, array[pg_temp.pick('1111')])).id::text, false) is not null;
select pg_temp.check(pg_temp.only_of('picked') = array[pg_temp.pid('rp_a1')], 'the request is for the picked driver only');
reset role;
select pg_temp.check((select array_agg(x) from drivers_to_ring(pg_temp.t('picked')) x) = array[pg_temp.pid('rp_a1')], 'only the picked driver is rung');
set role authenticated;
select pg_temp.as_user('rp_a2');
select pg_temp.check(not exists (select 1 from open_tasks_near(12.9290, 77.5960) where id = pg_temp.t('picked')), 'a driver I did not pick does not see it');
select pg_temp.check(not claim_task(pg_temp.t('picked')), 'and cannot take it');

\echo '== 3. Nobody answered: ring everyone'
select pg_temp.as_user('rp_ravi');
select pg_temp.fails($$select ride_ring_all(current_setting('t.picked')::uuid)$$, 'no longer looking');
select pg_temp.as_user('rp_asha');
select pg_temp.check((ride_ring_all(pg_temp.t('picked'))).only_riders is null, 'the rider widens the request to every driver');
reset role;
select pg_temp.check((select count(*) from drivers_to_ring(pg_temp.t('picked'))) = 2, 'both nearby autos are rung now');
set role authenticated;
select pg_temp.as_user('rp_a2');
select pg_temp.check(claim_task(pg_temp.t('picked')), 'the first to accept takes it');
select pg_temp.as_user('rp_a1');
select pg_temp.check(not claim_task(pg_temp.t('picked')), 'the other one cannot');
select pg_temp.as_user('rp_asha');
select pg_temp.fails($$select ride_ring_all(current_setting('t.picked')::uuid)$$, 'no longer looking');

\echo '== 4. Busy drivers and stale picks'
select pg_temp.as_user('rp_ravi');
select pg_temp.check(not exists (select 1 from ride_options(12.9250, 77.5938) where plate = '••2222'), 'a driver on a trip drops off the list');
reset role; select set_config('t.busy', ride_pick_id(pg_temp.pid('rp_a2'), pg_temp.pid('rp_ravi'), now())::text, false) is not null; set role authenticated;
select pg_temp.fails($$select request_ride('AUTO', 12.9250, 77.5938, 'A', 12.9757, 77.6063, 'B', 7.2, 0, array[pg_temp.t('busy')])$$, 'no longer free');
select pg_temp.fails($$select request_ride('AUTO', 12.9250, 77.5938, 'A', 12.9757, 77.6063, 'B', 7.2, 0, array[gen_random_uuid()])$$, 'no longer free');
select pg_temp.fails($$select request_ride('CAB', 12.9250, 77.5938, 'A', 12.9757, 77.6063, 'B', 7.2, 0, array[pg_temp.pick('1111')])$$, 'no longer free');
reset role;
select set_config('t.last_hour', ride_pick_id(pg_temp.pid('rp_a1'), pg_temp.pid('rp_ravi'), now() - interval '1 hour')::text, false) is not null;
select set_config('t.two_hours', ride_pick_id(pg_temp.pid('rp_a1'), pg_temp.pid('rp_neha'), now() - interval '2 hours')::text, false) is not null;
set role authenticated;
select set_config('t.late', (request_ride('AUTO', 12.9250, 77.5938, 'A', 12.9757, 77.6063, 'B', 7.2, 0, array[pg_temp.t('last_hour')])).id::text, false) is not null;
select pg_temp.check(pg_temp.only_of('late') = array[pg_temp.pid('rp_a1')], 'a pick id from the hour before still books');
select pg_temp.as_user('rp_neha');
select pg_temp.fails($$select request_ride('AUTO', 12.9250, 77.5938, 'A', 12.9757, 77.6063, 'B', 7.2, 0, array[pg_temp.t('two_hours')])$$, 'no longer free');

\echo '== 5. Booking without picking still rings everyone (and older apps keep working)'
select set_config('t.all', (request_ride('CAB', 12.9250, 77.5938, 'A', 12.9757, 77.6063, 'B', 7.2, 0)).id::text, false) is not null;
select pg_temp.check(pg_temp.only_of('all') is null and pg_temp.status('all') = 'SEARCHING', 'no picks: the request is open to every cab in range');
