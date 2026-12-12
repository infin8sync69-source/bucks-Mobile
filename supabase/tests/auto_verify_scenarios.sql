\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- Automatic document checks (auto_verify.sql, QA BUG-056): a listing document or a vehicle that passes every machine check is verified
-- at once; anything doubtful (missing file, a number someone else uses, an odd plate, a past staff rejection) waits for staff.
-- Every check prints "ok, ..." or "FAIL ...".
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.check(ok boolean, what text) returns text language sql as $$ select case when ok then 'ok, ' || what else 'FAIL ' || what end $$;
create or replace function pg_temp.shop(t text) returns uuid language sql as $$ select id from public.listings where title = t $$;
create or replace function pg_temp.file(p text) returns void language sql as $$
  insert into storage.objects (bucket_id, name) values ('docs', p) $$;
create or replace function pg_temp.doc(t text, ty text) returns public.listing_documents language sql security definer as $$
  select d.* from public.listing_documents d join public.listings l on l.id = d.listing_id where l.title = t and d.doc_type = ty $$;
create or replace function pg_temp.veh(p text) returns public.vehicles language sql security definer as $$ select * from public.vehicles where plate = p $$;

insert into storage.buckets (id, name, public) values ('docs', 'docs', false) on conflict (id) do nothing;
set role authenticated;
select pg_temp.as_user('av_owner');  select (public.ensure_profile('Meena (owner)', '9000000301')).id is not null;
select pg_temp.as_user('av_other');  select (public.ensure_profile('Suresh (another shop)', '9000000302')).id is not null;
select pg_temp.as_user('av_staff');  select (public.ensure_profile('Bucks staff', '9000000303')).id is not null;
select pg_temp.as_user('av_driver'); select (public.ensure_profile('Imran (driver)', '9000000304')).id is not null;
do $$ declare i int; begin for i in 1..7 loop
  perform set_config('request.jwt.claims', format('{"sub":"avn%s"}', i), false); perform public.ensure_profile(format('Neighbour %s', i), format('90000003%s', lpad((10 + i)::text, 2, '0')));
end loop; end $$;
reset role; insert into staff (profile_id) values (pg_temp.pid('av_staff')); set role authenticated;

select pg_temp.as_user('av_owner');
insert into listings (kind, owner_id, title, category, area, location, service) values ('BUSINESS', me(), 'Meena Meals', 'Restaurant', 'Jayanagar', geo(12.9250, 77.5938), 'FOOD');
select pg_temp.as_user('av_other');
insert into listings (kind, owner_id, title, category, area, location, service) values ('BUSINESS', me(), 'Suresh Snacks', 'Restaurant', 'Jayanagar', geo(12.9260, 77.5940), 'FOOD');
reset role;
insert into recommendations (listing_id, recommender_id, at_location) select pg_temp.shop('Meena Meals'), id, geo(12.9250, 77.5938) from profiles where auth_uid like 'avn_';
set role authenticated;

\echo '== 1. A listing document whose file is there and whose number is unique is verified at once, and the page goes live'
reset role; select pg_temp.file(pg_temp.pid('av_owner')::text || '/fssai.pdf'); select pg_temp.file(pg_temp.pid('av_owner')::text || '/pan.jpg'); set role authenticated;
select pg_temp.as_user('av_owner');
select pg_temp.check((submit_document(pg_temp.shop('Meena Meals'), 'FSSAI', me()::text || '/fssai.pdf', '12345678901234', current_date + 300)).status = 'VERIFIED', 'FSSAI comes back VERIFIED from submit_document');
select pg_temp.check((pg_temp.doc('Meena Meals', 'FSSAI')).auto_verified, 'marked as checked automatically');
select pg_temp.check((select status from listings where id = pg_temp.shop('Meena Meals')) = 'PENDING', 'owner ID still missing -> still PENDING');
select pg_temp.check((submit_document(pg_temp.shop('Meena Meals'), 'OWNER_ID', me()::text || '/pan.jpg', '', null)).status = 'VERIFIED', 'owner ID verified too');
select pg_temp.check((select status from listings where id = pg_temp.shop('Meena Meals')) = 'LIVE', 'both documents and seven recommendations -> LIVE');

\echo '== 2. Doubtful documents wait for staff'
select pg_temp.as_user('av_other');
select pg_temp.check((submit_document(pg_temp.shop('Suresh Snacks'), 'OWNER_ID', me()::text || '/missing.jpg', '', null)).status = 'PENDING', 'file not uploaded -> PENDING');
reset role; select pg_temp.file(pg_temp.pid('av_other')::text || '/fssai.pdf'); set role authenticated;
select pg_temp.as_user('av_other');
select pg_temp.check((submit_document(pg_temp.shop('Suresh Snacks'), 'FSSAI', me()::text || '/fssai.pdf', '12345678901234', current_date + 300)).status = 'PENDING', 'another person''s FSSAI number -> PENDING');
select pg_temp.as_user('av_staff');
select pg_temp.check((select count(*) from documents_to_review() where listing_title = 'Suresh Snacks') = 2, 'both are in the staff queue');

\echo '== 3. A staff rejection sends every later upload of that document to a person'
select pg_temp.check(review_document((pg_temp.doc('Suresh Snacks', 'FSSAI')).id, false, 'This FSSAI belongs to another shop') is not null, 'staff reject the FSSAI');
reset role; select pg_temp.file(pg_temp.pid('av_other')::text || '/fssai2.pdf'); set role authenticated;
select pg_temp.as_user('av_other');
select pg_temp.check((submit_document(pg_temp.shop('Suresh Snacks'), 'FSSAI', me()::text || '/fssai2.pdf', '98765432109876', current_date + 300)).status = 'PENDING', 'a clean re-upload still waits for staff');
select pg_temp.as_user('av_staff');
select pg_temp.check((select count(*) from auto_verified_recent() where what = 'DOCUMENT') = 2, 'staff see the two automatic decisions');
select pg_temp.check(review_document((pg_temp.doc('Meena Meals', 'FSSAI')).id, false, 'Blurry, please retake') = 'LIVE', 'staff can revoke an automatic decision');
select pg_temp.check(not (pg_temp.doc('Meena Meals', 'FSSAI')).auto_verified and (pg_temp.doc('Meena Meals', 'FSSAI')).manual_review, 'revoked: now for people only');

\echo '== 4. A vehicle with every required document goes ACTIVE by itself'
select pg_temp.as_user('av_driver');
insert into vehicles (owner_id, kind, model, plate) values (me(), 'AUTO', 'Bajaj RE', 'KA 05 AB 1234');
select pg_temp.check((pg_temp.veh('KA05AB1234')).status = 'PENDING', 'added without documents -> PENDING');
reset role;
select pg_temp.file(pg_temp.pid('av_driver')::text || '/' || k || '.jpg') from unnest(array['rc', 'ins', 'dl', 'permit']) k;
set role authenticated;
select pg_temp.as_user('av_driver');
update vehicles set docs = jsonb_build_array(jsonb_build_object('kind', 'RC', 'path', me()::text || '/rc.jpg'), jsonb_build_object('kind', 'INSURANCE', 'path', me()::text || '/ins.jpg'),
  jsonb_build_object('kind', 'DL', 'path', me()::text || '/dl.jpg')) where plate = 'KA05AB1234';
select pg_temp.check((pg_temp.veh('KA05AB1234')).status = 'PENDING', 'an auto without its permit -> PENDING');
update vehicles set docs = docs || jsonb_build_array(jsonb_build_object('kind', 'PERMIT', 'path', me()::text || '/permit.jpg')) where plate = 'KA05AB1234';
select pg_temp.check((pg_temp.veh('KA05AB1234')).status = 'ACTIVE' and (pg_temp.veh('KA05AB1234')).auto_verified, 'permit added -> ACTIVE automatically');
select pg_temp.check((select status from vehicles where plate = 'KA05AB1234') = 'ACTIVE', 'the owner sees it ACTIVE');

\echo '== 5. Doubtful vehicles wait for staff'
select pg_temp.as_user('av_driver');
insert into vehicles (owner_id, kind, model, plate, docs) values (me(), 'CAB', 'Dzire', 'TESTCAB1',
  (select docs from vehicles where plate = 'KA05AB1234'));
select pg_temp.check((pg_temp.veh('TESTCAB1')).status = 'PENDING', 'a plate that is not an Indian plate -> PENDING');
select pg_temp.as_user('av_other');
reset role;
select pg_temp.file(pg_temp.pid('av_other')::text || '/' || k || '.jpg') from unnest(array['rc', 'ins', 'dl']) k;
select pg_temp.file(pg_temp.pid('av_driver')::text || '/bike-rc.jpg');
set role authenticated;
select pg_temp.as_user('av_other');
insert into vehicles (owner_id, kind, model, plate, docs) values (me(), 'BIKE', 'Activa', 'KA05CD5678',
  jsonb_build_array(jsonb_build_object('kind', 'RC', 'path', pg_temp.pid('av_driver')::text || '/bike-rc.jpg'), jsonb_build_object('kind', 'INSURANCE', 'path', me()::text || '/ins.jpg'),
                    jsonb_build_object('kind', 'DL', 'path', me()::text || '/dl.jpg')));
select pg_temp.check((pg_temp.veh('KA05CD5678')).status = 'PENDING', 'a document from a stranger''s folder -> PENDING');

\echo '== 6. Staff rejection sticks; the switch turns it all off'
select pg_temp.as_user('av_staff');
select review_vehicle((pg_temp.veh('KA05AB1234')).id, false, 'The RC photo is of another vehicle');
select pg_temp.as_user('av_driver');
update vehicles set docs = docs || jsonb_build_array(jsonb_build_object('kind', 'PUC', 'path', me()::text || '/rc.jpg')) where plate = 'KA05AB1234';
select pg_temp.check((pg_temp.veh('KA05AB1234')).status = 'PENDING', 'new documents after a rejection -> back to staff, not ACTIVE');
reset role; update settings set value = 0 where key = 'auto_verify_docs'; select pg_temp.file(pg_temp.pid('av_driver')::text || '/rc2.jpg'); set role authenticated;
select pg_temp.as_user('av_driver');
insert into vehicles (owner_id, kind, model, plate, docs) values (me(), 'BIKE', 'Pulsar', 'KA05EF9012',
  jsonb_build_array(jsonb_build_object('kind', 'RC', 'path', me()::text || '/rc2.jpg'), jsonb_build_object('kind', 'INSURANCE', 'path', me()::text || '/ins.jpg'),
                    jsonb_build_object('kind', 'DL', 'path', me()::text || '/dl.jpg')));
select pg_temp.check((pg_temp.veh('KA05EF9012')).status = 'PENDING', 'auto_verify_docs = 0 -> everything waits for staff');
reset role; update settings set value = 1 where key = 'auto_verify_docs';
