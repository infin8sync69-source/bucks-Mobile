-- map_overview.sql: every live page I may see, with coordinates, at any distance. Every line prints ok or FAIL.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.seen(t text) returns boolean language sql as $$ select exists (select 1 from public.map_overview() m where m.title = t) $$;

insert into settings (key, value) values ('pilot_skip_checks', 1) on conflict (key) do update set value = 1;
-- run_all.sh switches the skill-page blur off for older suites; this one checks it, so it is back on (the live default).
update settings set value = 500 where key = 'listing_blur_m';

set role authenticated;
select pg_temp.as_user('mo1'); select (ensure_profile('Maya Viewer', '9000002201')).id is not null;
select pg_temp.as_user('mo2'); select (ensure_profile('Nikhil Owner', '9000002202')).id is not null;
select pg_temp.as_user('mo3'); select (ensure_profile('Omar Blocked', '9000002203')).id is not null;

select pg_temp.as_user('mo2');
insert into listings (kind, owner_id, title, category, description, area, location) values
  ('BUSINESS', me(), 'Gonikoppal Bakery', 'Bakery', 'Breads and cakes', 'Gonikoppal', geo(12.1860, 75.9260)),
  ('BUSINESS', me(), 'Pune Stationers', 'Stationery', 'Pens and paper', 'Pashan, Pune', geo(18.5590, 73.7870)),
  ('BUSINESS', me(), 'Pending Tailor', 'Tailor', 'Alterations', 'Gonikoppal', geo(12.1870, 75.9270)),
  ('BUSINESS', me(), 'Spirits Corner', 'Wine shop', 'Beer, whisky and rum', 'Gonikoppal', geo(12.1880, 75.9280)),
  ('SKILL', me(), 'Home electrician', 'Electrician', 'Wiring and repairs', 'Gonikoppal', geo(12.18634, 75.92571));
select pg_temp.as_user('mo3');
insert into listings (kind, owner_id, title, category, description, area, location) values
  ('BUSINESS', me(), 'Omar Mobiles', 'Electronics', 'Phones', 'Gonikoppal', geo(12.1890, 75.9290));
reset role;
update listings set status = 'LIVE', online = true where title in ('Gonikoppal Bakery', 'Pune Stationers', 'Spirits Corner', 'Home electrician', 'Omar Mobiles');
insert into blocks (blocker_id, blocked_id) values (pg_temp.pid('mo3'), pg_temp.pid('mo1'));
set role authenticated;

select pg_temp.as_user('mo1');
select pg_temp.check('a live page is on the overview', pg_temp.seen('Gonikoppal Bakery'));
select pg_temp.check('a page 700 km away is on it too', pg_temp.seen('Pune Stationers'));
select pg_temp.check('with its coordinates', (select round(lat::numeric, 3) = 18.559 and round(lng::numeric, 3) = 73.787 from map_overview() where title = 'Pune Stationers'));
select pg_temp.check('a page that is not live is not', not pg_temp.seen('Pending Tailor'));
select pg_temp.check('a screened page is not', not pg_temp.seen('Spirits Corner'));
select pg_temp.check('a page run by someone who blocked me is not', not pg_temp.seen('Omar Mobiles'));
select pg_temp.check('a skill page shows its blurred point, not the exact one',
  (select not (round(lat::numeric, 5) = 12.18634 and round(lng::numeric, 5) = 75.92571) from map_overview() where title = 'Home electrician'));
select pg_temp.check('the limit is honoured', (select count(*) = 1 from map_overview(1)));

select pg_temp.as_user('mo2');
select pg_temp.check('the owner sees their own screened page', pg_temp.seen('Spirits Corner'));
select pg_temp.check('the owner does not see a pending page here either', not pg_temp.seen('Pending Tailor'));

select set_config('request.jwt.claims', '', false);
select pg_temp.check('nothing when signed out', not exists (select 1 from map_overview()));
reset role;
select pg_temp.check('anon cannot call it', not has_function_privilege('anon', 'public.map_overview(integer)', 'execute'));
