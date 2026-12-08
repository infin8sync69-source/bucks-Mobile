-- social_phase1b.sql: synced-only Feed with sort and kind, Explore scopes, sync auto-accept, page sync approval, person trust and the
-- strict under-18 rules. Every line prints ok or FAIL.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.synced(a uuid, b uuid) returns boolean language sql security definer as $$ select public.synced(a, b) $$;
create or replace function pg_temp.post(b text) returns uuid language sql security definer as $$ select id from public.posts where body = b $$;
create or replace function pg_temp.page() returns uuid language sql security definer as $$ select id from public.listings where title = 'Ola Bakery' $$;

insert into settings (key, value) values ('pilot_skip_checks', 1) on conflict (key) do update set value = 1;

set role authenticated;
select pg_temp.as_user('pa1'); select (ensure_profile('Asha Adult', '9000001101')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('pa2'); select (ensure_profile('Bala Auto', '9000001102')).id is not null; select set_birth_date((current_date - interval '31 years')::date);
select pg_temp.as_user('pt1'); select (ensure_profile('Tara Teen', '9000001103')).id is not null; select set_birth_date((current_date - interval '15 years')::date);
select pg_temp.as_user('po1'); select (ensure_profile('Ola Owner', '9000001104')).id is not null; select set_birth_date((current_date - interval '40 years')::date);
select pg_temp.as_user('ps1'); select (ensure_profile('Sam Stranger', '9000001105')).id is not null; select set_birth_date((current_date - interval '35 years')::date);
select pg_temp.as_user('pu5'); select (ensure_profile('Uma Unknown', '9000001106')).id is not null;
reset role;
insert into guardian_consents (profile_id, guardian_name, guardian_phone, relation) values (pg_temp.pid('pt1'), 'Parent Teen', '9000001199', 'PARENT');
set role authenticated;

\echo '== B4 people: auto-accept'
select pg_temp.as_user('pa2');
select pg_temp.check('an adult can switch auto-accept on', (select sync_auto_accept from set_social_prefs(true, null)));
select pg_temp.as_user('pa1');
select pg_temp.check('a request to someone who auto-accepts is accepted at once', request_sync(pg_temp.pid('pa2')) = 'ACCEPTED');
select pg_temp.check('the two are synced', pg_temp.synced(pg_temp.pid('pa1'), pg_temp.pid('pa2')));
select pg_temp.check('asking again says ACCEPTED, no second row', request_sync(pg_temp.pid('pa2')) = 'ACCEPTED');
select pg_temp.as_user('pt1');
select 'teen switching auto-accept on -> ' || pg_temp.expect_fail('select * from set_social_prefs(true, null)', 'under 18');
select pg_temp.check('a teen''s prefs show both off and locked', (select not sync_auto_accept and not personalise and not can_change from my_social_prefs()));
insert into user_settings (profile_id, sync_auto_accept, personalise) values (me(), true, true)
  on conflict (profile_id) do update set sync_auto_accept = true, personalise = true;
select pg_temp.check('a direct write is forced off for a teen', (select not sync_auto_accept and not personalise from user_settings where profile_id = me()));
select pg_temp.check('a teen asking someone who auto-accepts still waits', request_sync(pg_temp.pid('pa2')) = 'PENDING');
select pg_temp.check('teen syncs with Asha by request', request_sync(pg_temp.pid('pa1')) = 'PENDING');
select pg_temp.as_user('pa1'); update syncs set status = 'ACCEPTED' where addressee_id = me() and requester_id = pg_temp.pid('pt1');

\echo '== B4 pages: manual approval'
select pg_temp.as_user('po1');
insert into listings (kind, owner_id, title, category, area, location) values ('BUSINESS', me(), 'Ola Bakery', 'Bakery', 'Ponnampet', geo(12.14, 75.94));
reset role; update listings set status = 'LIVE' where title = 'Ola Bakery'; set role authenticated;
select pg_temp.as_user('pa1');
select pg_temp.check('a page that auto-accepts: synced at once', sync_page(pg_temp.page()) = 'ACCEPTED');
select unsync_page(pg_temp.page());
select pg_temp.check('unsynced', page_sync_state(pg_temp.page()) = 'NONE');
select 'a stranger setting the page to MANUAL -> ' || pg_temp.expect_fail(format('select set_page_sync_approval(%L, ''MANUAL'')', pg_temp.page()), 'owner or an admin');
select pg_temp.as_user('po1');
select pg_temp.check('the owner sets MANUAL', set_page_sync_approval(pg_temp.page(), 'manual') = 'MANUAL');
select pg_temp.as_user('pa1');
select pg_temp.check('now a sync waits', sync_page(pg_temp.page()) = 'PENDING');
select pg_temp.check('nothing in listing_syncs yet', not exists (select 1 from listing_syncs where profile_id = me() and listing_id = pg_temp.page()));
select pg_temp.check('my waiting requests list it', exists (select 1 from my_page_sync_requests() where title = 'Ola Bakery'));
select pg_temp.as_user('ps1');
insert into listing_syncs (profile_id, listing_id) values (me(), pg_temp.page());
select pg_temp.check('an older build''s direct insert becomes a request too', page_sync_state(pg_temp.page()) = 'PENDING');
select pg_temp.check('the stranger can''t read the page''s request list', not exists (select 1 from page_sync_requests(pg_temp.page())));
select 'the stranger answering -> ' || pg_temp.expect_fail(format('select respond_page_sync(%L, %L, true)', pg_temp.page(), pg_temp.pid('ps1')), 'owner or an admin');
select pg_temp.as_user('po1');
select pg_temp.check('the owner sees two waiting', (select count(*) = 2 from page_sync_requests(pg_temp.page())));
select pg_temp.check('the owner was told', exists (select 1 from notifications where profile_id = me() and kind = 'PAGE_SYNC_REQUEST'));
select pg_temp.check('accept Asha', respond_page_sync(pg_temp.page(), pg_temp.pid('pa1'), true) = 'ACCEPTED');
select pg_temp.check('decline Sam', respond_page_sync(pg_temp.page(), pg_temp.pid('ps1'), false) = 'DECLINED');
select pg_temp.check('Asha is in listing_syncs, Sam is not', exists (select 1 from listing_syncs where profile_id = pg_temp.pid('pa1') and listing_id = pg_temp.page())
                                                          and not exists (select 1 from listing_syncs where profile_id = pg_temp.pid('ps1') and listing_id = pg_temp.page()));
select 'answering twice -> ' || pg_temp.expect_fail(format('select respond_page_sync(%L, %L, true)', pg_temp.page(), pg_temp.pid('ps1')), 'no such request');
select pg_temp.as_user('pu5');
select pg_temp.check('a third person waits', sync_page(pg_temp.page()) = 'PENDING');
select pg_temp.as_user('po1');
select pg_temp.check('switching back to AUTO', set_page_sync_approval(pg_temp.page(), 'AUTO') = 'AUTO');
select pg_temp.check('... accepts everyone waiting', exists (select 1 from listing_syncs where profile_id = pg_temp.pid('pu5') and listing_id = pg_temp.page()));
select pg_temp.check('... and leaves no request', not exists (select 1 from listing_sync_requests where listing_id = pg_temp.page()));

\echo '== B1, B2 Feed'
select pg_temp.as_user('pa2');
insert into posts (author_id, body, visibility, media) values (me(), 'Bala video', 'SYNCED', '[{"path": "x/v.mp4", "mime": "video/mp4"}]');
insert into posts (author_id, body, visibility) values (me(), 'Bala text', 'SYNCED');
select pg_temp.as_user('po1');
insert into posts (author_id, listing_id, body, visibility) values (me(), pg_temp.page(), 'Fresh bread today', 'PUBLIC');
select pg_temp.as_user('ps1');
insert into posts (author_id, body, visibility, location) values (me(), 'Sam public near', 'PUBLIC', geo(12.141, 75.941));
insert into posts (author_id, body, visibility, location) values (me(), 'Sam quiet near', 'LOCAL', geo(12.142, 75.942));
select pg_temp.as_user('pt1');
insert into posts (author_id, body, visibility, location) values (me(), 'Teen public near', 'PUBLIC', geo(12.141, 75.941));
select pg_temp.as_user('pa1');
select pg_temp.check('a synced person''s posts are in my Feed', (select count(*) = 2 from feed_v2() where body like 'Bala %'));
select pg_temp.check('a synced page''s post is in my Feed', exists (select 1 from feed_v2() where body = 'Fresh bread today'));
select pg_temp.check('a stranger''s public post is not', not exists (select 1 from feed_v2() where body like 'Sam %'));
select pg_temp.check('VIDEO keeps only the video', (select array_agg(body) = array['Bala video'] from feed_v2('NEWEST', 'VIDEO') where body like 'Bala %'));
select pg_temp.check('IMAGE finds none of these', not exists (select 1 from feed_v2('NEWEST', 'IMAGE') where body like 'Bala %'));
select pg_temp.check('NEWEST is newest first', (select array_agg(body order by n) from (select body, row_number() over () n from feed_v2() where body like 'Bala %') x) = array['Bala text', 'Bala video']);
select pg_temp.as_user('pa1'); insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Bala video'), me(), 1);
select pg_temp.check('RECOMMENDED puts the voted post first', (select body from feed_v2('RECOMMENDED') where body like 'Bala %' limit 1) = 'Bala video');
select pg_temp.check('the old feed still shows strangers'' public posts', exists (select 1 from feed(12.14, 75.94) where body = 'Sam public near'));
reset role; update settings set value = 0 where key = 'feed_legacy_public'; set role authenticated;
select pg_temp.as_user('pa1');
select pg_temp.check('with feed_legacy_public = 0 the old feed is synced-only', not exists (select 1 from feed(12.14, 75.94) where body like 'Sam %')
                                                                              and exists (select 1 from feed(12.14, 75.94) where body = 'Bala text'));
reset role; update settings set value = 1 where key = 'feed_legacy_public'; set role authenticated;

\echo '== B3 Explore'
select pg_temp.as_user('pa1');
select pg_temp.check('NEARBY: a stranger''s public and local posts near me', (select count(*) = 2 from explore_v2('NEARBY', 'ALL', null, 12.14, 75.94) where body like 'Sam %' and reason = 'NEARBY'));
select pg_temp.check('NEARBY: never from people or pages I sync with', not exists (select 1 from explore_v2('NEARBY', 'ALL', null, 12.14, 75.94) where body in ('Bala text', 'Fresh bread today')));
select pg_temp.check('NEARBY: nothing from far away', not exists (select 1 from explore_v2('NEARBY', 'ALL', null, 28.6, 77.2) where body like 'Sam %'));
select pg_temp.check('NEARBY: without a position, nothing', not exists (select 1 from explore_v2('NEARBY')));
select pg_temp.check('POPULAR: nothing until a post has an up vote', not exists (select 1 from explore_v2('POPULAR', 'ALL', null, 12.14, 75.94) where body like 'Sam %'));
select pg_temp.as_user('pa2'); insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Sam public near'), me(), 1);
select pg_temp.as_user('pt1'); insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Sam public near'), me(), 1);
select pg_temp.as_user('pa1');
select pg_temp.check('POPULAR: a post a sync voted up is there, labelled as from my sync', exists (select 1 from explore_v2('POPULAR', 'ALL', null, 12.14, 75.94) where body = 'Sam public near' and reason = 'SYNCED_RECOMMENDED'));
select pg_temp.as_user('po1'); insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Sam quiet near'), me(), 1);
select pg_temp.as_user('pa1');
select pg_temp.check('POPULAR: a post only strangers voted up is labelled POPULAR', exists (select 1 from explore_v2('POPULAR', 'ALL', null, 12.14, 75.94) where body = 'Sam quiet near' and reason = 'POPULAR' and recommenders = 0));
select pg_temp.check('RECOMMENDED: synced recommendation, counted once (the teen''s vote does not count)',
       (select recommenders = 1 and recommender_name = 'Bala Auto' and reason = 'SYNCED_RECOMMENDED' from explore_v2() where body = 'Sam public near'));
select pg_temp.check('the old explore() says the same', (select recommenders = 1 from explore() where body = 'Sam public near'));
select pg_temp.check('the post''s up count leaves the teen out', (select up = 1 from posts where body = 'Sam public near'));

\echo '== Under-18s in Explore'
select pg_temp.as_user('ps1');
select pg_temp.check('a stranger never sees a teen''s post in NEARBY', not exists (select 1 from explore_v2('NEARBY', 'ALL', null, 12.14, 75.94) where body = 'Teen public near'));
select pg_temp.check('... nor in RECOMMENDED', not exists (select 1 from explore_v2() where body = 'Teen public near'));
select pg_temp.as_user('pa1');
select pg_temp.check('someone who syncs with the teen still sees it', exists (select 1 from explore_v2() where body = 'Teen public near' and reason = 'SYNCED'));

\echo '== Under-18 votes and recounts'
select pg_temp.as_user('pu5'); insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Fresh bread today'), me(), 1);
select pg_temp.check('an unknown age counts as an adult', (select up = 1 from posts where body = 'Fresh bread today'));
select set_birth_date((current_date - interval '16 years')::date);
select pg_temp.check('once the date of birth says 16, the vote is taken off', (select up = 0 from posts where body = 'Fresh bread today'));
select pg_temp.as_user('pt1'); select rate_listing(pg_temp.page(), 1, 'Nice bread');
select pg_temp.check('a teen''s page vote does not count', (select trust_up = 0 from listings where id = pg_temp.page()));
select pg_temp.as_user('pa1'); select rate_listing(pg_temp.page(), 1, '');
select pg_temp.check('an adult''s does', (select trust_up = 1 from listings where id = pg_temp.page()));
reset role;
insert into product_ratings (listing_id, product_key, profile_id, vote) values (pg_temp.page(), 'bread', pg_temp.pid('pt1'), 1), (pg_temp.page(), 'bread', pg_temp.pid('pa1'), 1);
set role authenticated;
select pg_temp.as_user('pt1');
select pg_temp.check('product up count leaves the teen out, but the teen still sees their own arrow',
       (select up = 1 and mine = 1 from product_ratings_summary(pg_temp.page()) where product_key = 'bread'));

\echo '== B5 person trust'
reset role;
insert into orders (listing_id, buyer_id, lines, subtotal, status, accept_by, payment, delivery_mode)
values (pg_temp.page(), pg_temp.pid('pa1'), '[{"name": "Bread", "price": 40, "qty": 1}]', 40, 'DELIVERED', now() + interval '5 minutes', 'COD', 'PICKUP');
set role authenticated;
select pg_temp.as_user('pa1');
select 'the buyer rating their own order -> ' || pg_temp.expect_fail(format('select rate_buyer(%L, 1)', (select id from orders where buyer_id = me())), 'after the order is delivered');
select pg_temp.as_user('po1');
select 'a down without a reason -> ' || pg_temp.expect_fail(format('select rate_buyer(%L, -1)', (select id from orders where buyer_id = pg_temp.pid('pa1'))), 'what went wrong');
select rate_buyer((select id from orders where buyer_id = pg_temp.pid('pa1')), 1, 'Paid on time');
select pg_temp.check('the buyer''s trust is counted', (select trust_up = 1 from profiles where id = pg_temp.pid('pa1')));
select 'rating the same order twice -> ' || pg_temp.expect_fail(format('select rate_buyer(%L, 1)', (select id from orders where buyer_id = pg_temp.pid('pa1'))), 'already rated');
select pg_temp.check('person_trust: one vote, no percentage yet', (select up = 1 and votes = 1 and pct is null and not shown from person_trust(pg_temp.pid('pa1'))));
reset role; update settings set value = 1 where key = 'person_trust_min_votes'; set role authenticated;
select pg_temp.as_user('ps1');
select pg_temp.check('from the minimum it shows 100%', (select pct = 100 and shown from person_trust(pg_temp.pid('pa1'))));

\echo '== D1 personalised order'
select pg_temp.as_user('pa1');
select pg_temp.check('on by default for an adult', (select personalise from my_social_prefs()));
select pg_temp.check('the switch turns it off', (select not personalise from set_social_prefs(null, false)));
select pg_temp.check('explore still answers with the switch off', exists (select 1 from explore_v2() where body = 'Sam public near'));

\echo '== Privacy of the helpers'
select 'personalised_for is not callable (it would tell who is a minor) -> ' || pg_temp.expect_fail(format('select personalised_for(%L)', pg_temp.pid('pt1')), 'permission denied');
select pg_temp.check('listing_sync_requests: nothing of others visible', not exists (select 1 from listing_sync_requests where profile_id <> me()));
