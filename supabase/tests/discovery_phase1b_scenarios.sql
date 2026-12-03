-- discovery_phase1b.sql: search_v2 sections (D3), the Open now filter (D4), personalised order with its switch and never for minors (D1),
-- and the lexicon held to English and Hinglish until a reviewer releases a language (D5). Every line prints ok or FAIL.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.lid(t text) returns uuid language sql security definer as $$ select id from public.listings where title = t $$;

set role authenticated;
select pg_temp.as_user('dq_me');    select (ensure_profile('Dev Searcher', '9000001201')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('dq_fr');    select (ensure_profile('Farah Friend', '9000001202')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('dq_teen');  select (ensure_profile('Tanu Teen', '9000001203')).id is not null; select set_birth_date((current_date - interval '15 years')::date);
select pg_temp.as_user('dq_own');   select (ensure_profile('Omar Owner', '9000001204')).id is not null;
select pg_temp.as_user('dq_staff'); select (ensure_profile('Stella Staff', '9000001205')).id is not null;
reset role;
insert into guardian_consents (profile_id, guardian_name, guardian_phone, relation) values (pg_temp.pid('dq_teen'), 'Parent', '9000001299', 'PARENT');
insert into staff (profile_id) values (pg_temp.pid('dq_staff'));
insert into listings (kind, owner_id, title, category, area, location, online) values
  ('BUSINESS', pg_temp.pid('dq_own'), 'Quiet Crumb Bakery', 'Bakery', 'Madikeri', geo(12.4244, 75.7382), false),
  ('BUSINESS', pg_temp.pid('dq_own'), 'Open Oven Bakery', 'Bakery', 'Madikeri', geo(12.4250, 75.7390), true);
insert into listings (kind, owner_id, title, category, area, location, online, details) values
  ('BUSINESS', pg_temp.pid('dq_own'), 'Far Cake Studio', 'Bakery', 'Pune', geo(18.52, 73.85), true, '{"ships_india": "true"}');
insert into items (listing_id, name, price) values (pg_temp.lid('Open Oven Bakery'), 'Coorg Coffee Powder', 250);
update listings set status = 'LIVE' where title in ('Quiet Crumb Bakery', 'Open Oven Bakery', 'Far Cake Studio');
-- Farah (synced with me) and the teen (synced with me) recommend the quiet bakery.
insert into syncs (requester_id, addressee_id, status) values (pg_temp.pid('dq_me'), pg_temp.pid('dq_fr'), 'ACCEPTED'), (pg_temp.pid('dq_me'), pg_temp.pid('dq_teen'), 'ACCEPTED');
insert into reviews (listing_id, author_id, vote, comment) values (pg_temp.lid('Quiet Crumb Bakery'), pg_temp.pid('dq_fr'), 1, ''), (pg_temp.lid('Quiet Crumb Bakery'), pg_temp.pid('dq_teen'), 1, '');
set role authenticated;

\echo '== D3 sections'
select pg_temp.as_user('dq_me');
select pg_temp.check('local bakeries come first, the far shop that ships comes last as SHIPS',
       (select array_agg(section order by rank) from search_v2('bakery', 12.4244, 75.7382, 10000)) = array['LOCAL', 'LOCAL', 'SHIPS']);
select pg_temp.check('the far shop says SHIPS in its reasons', (select 'SHIPS' = any(why) from search_v2('bakery', 12.4244, 75.7382, 10000) where title = 'Far Cake Studio'));
select pg_temp.check('a local row carries its distance', (select exists (select 1 from unnest(why) w where w like 'NEAR:%') from search_v2('bakery', 12.4244, 75.7382, 10000) where title = 'Quiet Crumb Bakery'));

\echo '== D4 Open now'
select pg_temp.check('p_open_now keeps only pages switched on', (select bool_and(online) and count(*) = 2 from search_v2('bakery', 12.4244, 75.7382, 10000, null, 40, null, true)));
select pg_temp.check('without it the closed one is there too', exists (select 1 from search_v2('bakery', 12.4244, 75.7382, 10000) where title = 'Quiet Crumb Bakery'));

\echo '== D1 personalised order'
select pg_temp.check('the old search puts the open bakery first', (select title from search_listings('bakery', 12.4244, 75.7382, 10000) limit 1) = 'Open Oven Bakery');
select pg_temp.check('one adult I sync with recommends the quiet one (the teen is not counted)',
       (select synced_recommenders = 1 and personalised and 'SYNCED:1' = any(why) from search_v2('bakery', 12.4244, 75.7382, 10000) where title = 'Quiet Crumb Bakery'));
select pg_temp.check('personalised: it moves up to first', (select title from search_v2('bakery', 12.4244, 75.7382, 10000) where rank = 1) = 'Quiet Crumb Bakery');
select * from set_social_prefs(null, false);
select pg_temp.check('switch off: back to the plain order', (select title from search_v2('bakery', 12.4244, 75.7382, 10000) where rank = 1) = 'Open Oven Bakery');
select pg_temp.check('switch off: the count is still told, but did not move it', (select synced_recommenders = 1 and not personalised from search_v2('bakery', 12.4244, 75.7382, 10000) where title = 'Quiet Crumb Bakery'));
select * from set_social_prefs(null, true);
select pg_temp.as_user('dq_teen');
select pg_temp.check('a teen never gets a personalised order', (select bool_and(not personalised) from search_v2('bakery', 12.4244, 75.7382, 10000)));

\echo '== D5 languages held until reviewed'
select pg_temp.as_user('dq_me');
select pg_temp.check('English still finds coffee', exists (select 1 from search_v2('coffee', 12.4244, 75.7382, 10000) where title = 'Open Oven Bakery'));
select pg_temp.check('Kannada script is held: ಕಾಫಿ finds nothing', not exists (select 1 from search_v2('ಕಾಫಿ', 12.4244, 75.7382, 10000)));
reset role;
select pg_temp.check('only English and Hinglish seed rows are live', not exists (select 1 from search_lexicon where status = 'live' and source = 'seed' and reviewed_at is null and lang not in ('en', 'hi-Latn')));
set role authenticated;
select 'a non-staff release -> ' || pg_temp.expect_fail('select lexicon_release_lang(''kn'', ''Someone'')', 'staff only');
select pg_temp.as_user('dq_staff');
select 'a release without a reviewer -> ' || pg_temp.expect_fail('select lexicon_release_lang(''kn'', '''')', 'native speaker');
select pg_temp.check('staff release Kannada with the reviewer''s name', lexicon_release_lang('kn', 'Kavya Reviewer') > 0);
select pg_temp.as_user('dq_me');
select pg_temp.check('now ಕಾಫಿ finds the coffee', exists (select 1 from search_v2('ಕಾಫಿ', 12.4244, 75.7382, 10000) where title = 'Open Oven Bakery'));
reset role;
select pg_temp.check('the released rows record who reviewed them', not exists (select 1 from search_lexicon where lang = 'kn' and source = 'seed' and status = 'live' and reviewed_by is distinct from 'Kavya Reviewer'));
