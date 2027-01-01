-- social_wave.sql: chat cards, Save, Share to Moment, Ask my Syncs, Plans, and comment screening (docs/SOCIAL_WAVE.md "Done when" lines).
-- Every line prints ok or FAIL.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql security definer as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.post(b text) returns uuid language sql security definer as $$ select id from public.posts where body = b $$;
create or replace function pg_temp.page(t text) returns uuid language sql security definer as $$ select id from public.listings where title = t $$;
create or replace function pg_temp.item(n text) returns uuid language sql security definer as $$ select id from public.items where name = n $$;
create or replace function pg_temp.job(t text) returns uuid language sql security definer as $$ select id from public.jobs where title = t $$;
create or replace function pg_temp.plan(t text) returns uuid language sql security definer as $$ select id from public.chat_plans where title = t $$;
create or replace function pg_temp.card(k text, i uuid) returns jsonb language sql as $$ select jsonb_build_object('kind', k, 'id', i::text) $$;
create or replace function pg_temp.st(k text, i uuid) returns text language sql as $$ select state from public.resolve_cards(jsonb_build_array(pg_temp.card(k, i))) $$;
create or replace function pg_temp.conv(a text, b text) returns uuid language sql security definer as $$
  select c.id from public.conversations c where c.kind = 'DIRECT'
    and exists (select 1 from public.conversation_members m where m.conversation_id = c.id and m.profile_id = pg_temp.pid(a))
    and exists (select 1 from public.conversation_members m where m.conversation_id = c.id and m.profile_id = pg_temp.pid(b)) limit 1 $$;
create or replace function pg_temp.group_id(t text) returns uuid language sql security definer as $$ select id from public.conversations where title = t $$;
create or replace function pg_temp.notes(u text, k text) returns int language sql security definer as $$ select count(*)::int from public.notifications where profile_id = pg_temp.pid(u) and kind = k $$;

insert into settings (key, value) values ('pilot_skip_checks', 1) on conflict (key) do update set value = 1;
insert into content_screen_terms (term, how, scope) values ('zzwavebad', 'WORD', 'ALL') on conflict do nothing;

set role authenticated;
select pg_temp.as_user('wa'); select (ensure_profile('Asha Wave', '9000002101')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('wb'); select (ensure_profile('Bala Wave', '9000002102')).id is not null; select set_birth_date((current_date - interval '31 years')::date);
select pg_temp.as_user('wc'); select (ensure_profile('Chitra Wave', '9000002103')).id is not null; select set_birth_date((current_date - interval '32 years')::date);
select pg_temp.as_user('ws'); select (ensure_profile('Sam Stranger', '9000002104')).id is not null; select set_birth_date((current_date - interval '35 years')::date);
select pg_temp.as_user('wo'); select (ensure_profile('Ola Owner', '9000002105')).id is not null; select set_birth_date((current_date - interval '40 years')::date);
select pg_temp.as_user('wt'); select (ensure_profile('Tara Teen', '9000002106')).id is not null; select set_birth_date((current_date - interval '15 years')::date);
reset role;
select set_config('request.jwt.claims', '', false);
insert into syncs (requester_id, addressee_id, status) values
  (pg_temp.pid('wa'), pg_temp.pid('wb'), 'ACCEPTED'), (pg_temp.pid('wa'), pg_temp.pid('wc'), 'ACCEPTED'), (pg_temp.pid('wb'), pg_temp.pid('wc'), 'ACCEPTED')
on conflict do nothing;
insert into listings (kind, owner_id, title, category, area, location, status) values
  ('BUSINESS', pg_temp.pid('wo'), 'Wave Chai', 'Tea shop', 'Ponnampet', geo(12.14, 75.94), 'PENDING'),
  ('BUSINESS', pg_temp.pid('wo'), 'zzwavebad corner', 'Shop', 'Ponnampet', geo(12.14, 75.94), 'PENDING');
update listings set status = 'LIVE' where owner_id = pg_temp.pid('wo');
insert into items (listing_id, name, price) values (pg_temp.page('Wave Chai'), 'Masala chai', 20);
insert into jobs (listing_id, title, pay, created_by) values (pg_temp.page('Wave Chai'), 'Barista', '₹500/day', pg_temp.pid('wo'));
-- Two of Asha's Syncs and one stranger recommend the chai shop (reviews are what rate_listing writes).
insert into reviews (listing_id, author_id, vote, comment) values
  (pg_temp.page('Wave Chai'), pg_temp.pid('wb'), 1, 'Great chai'), (pg_temp.page('Wave Chai'), pg_temp.pid('wc'), 1, 'Good'),
  (pg_temp.page('Wave Chai'), pg_temp.pid('ws'), 1, 'Nice');
set role authenticated;

select pg_temp.as_user('wa');
insert into posts (author_id, body, visibility) values (me(), 'Sunset at the lake', 'PUBLIC'), (me(), 'Only for my syncs', 'SYNCED');
select start_direct(pg_temp.pid('wb')) is not null;
select pg_temp.as_user('ws');
insert into posts (author_id, body, visibility) values (me(), 'Sam private note', 'SYNCED');

\echo '== switches start off'
select pg_temp.as_user('wa');
select 'a card while cards are off -> ' || pg_temp.expect_fail(format('insert into messages (conversation_id, sender_id, body, card) values (%L, me(), %L, %L)',
  pg_temp.conv('wa', 'wb'), 'Look at this', pg_temp.card('post', pg_temp.post('Sunset at the lake'))), 'not switched on');
select 'save while off -> ' || pg_temp.expect_fail(format('select save_post(%L)', pg_temp.post('Sunset at the lake')), 'not switched on');
select 'an ask while off -> ' || pg_temp.expect_fail('insert into posts (author_id, body, visibility, is_ask) values (me(), ''who fixes ACs?'', ''SYNCED'', true)', 'not switched on');
select 'a plan while off -> ' || pg_temp.expect_fail(format('select create_plan(%L, ''Chai'', ''[{"place":"Wave Chai","at":"%s"}]'')', pg_temp.conv('wa', 'wb'), now() + interval '1 day'), 'not switched on');
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv('wa', 'wb'), me(), 'hello while off');
select pg_temp.check('an ordinary message still sends', exists (select 1 from messages where body = 'hello while off'));
reset role;
update settings set value = 1 where key in ('social_cards_on', 'post_saves_on', 'share_to_moment_on', 'social_asks_on', 'chat_plans_on');
set role authenticated;

\echo '== Brief 1: cards'
select pg_temp.as_user('wa');
select 'a malformed card -> ' || pg_temp.expect_fail(format('insert into messages (conversation_id, sender_id, body, card) values (%L, me(), ''x'', ''{"kind":"post","id":"nope"}'')', pg_temp.conv('wa', 'wb')), 'not valid');
select 'a card with extra keys -> ' || pg_temp.expect_fail(format('insert into messages (conversation_id, sender_id, body, card) values (%L, me(), ''x'', %L)', pg_temp.conv('wa', 'wb'),
  pg_temp.card('post', pg_temp.post('Sunset at the lake')) || '{"price": 1}'), 'not valid');
select 'a card without fallback text -> ' || pg_temp.expect_fail(format('insert into messages (conversation_id, sender_id, body, card) values (%L, me(), '''', %L)', pg_temp.conv('wa', 'wb'),
  pg_temp.card('post', pg_temp.post('Sunset at the lake'))), 'fallback');
select 'a card whose text has no link -> ' || pg_temp.expect_fail(format('insert into messages (conversation_id, sender_id, body, card) values (%L, me(), ''look'', %L)', pg_temp.conv('wa', 'wb'),
  pg_temp.card('post', pg_temp.post('Sunset at the lake'))), 'with a link');
select 'sharing a post I can''t see -> ' || pg_temp.expect_fail(format('insert into messages (conversation_id, sender_id, body, card) values (%L, me(), ''see bucks.app/p/9'', %L)', pg_temp.conv('wa', 'wb'),
  pg_temp.card('post', pg_temp.post('Sam private note'))), 'can''t share');
insert into messages (conversation_id, sender_id, body, card) values
  (pg_temp.conv('wa', 'wb'), me(), 'Asha shared a post: bucks.app/p/1', jsonb_build_object('kind', 'post', 'id', upper(pg_temp.post('Only for my syncs')::text))),
  (pg_temp.conv('wa', 'wb'), me(), 'Masala chai at Wave Chai: bucks.app/l/1', pg_temp.card('item', pg_temp.item('Masala chai'))),
  (pg_temp.conv('wa', 'wb'), me(), 'Wave Chai is hiring: bucks.app/j/1', pg_temp.card('job', pg_temp.job('Barista')));
select pg_temp.check('an upper-case id is stored lower-case', exists (select 1 from messages where card ->> 'id' = pg_temp.post('Only for my syncs')::text));
select pg_temp.check('the fallback text is stored for older builds', exists (select 1 from messages where body like 'Asha shared a post%' and card is not null));
select pg_temp.as_user('wb');
select pg_temp.check('the recipient sees the post card', (select state = 'OK' and title = 'Asha Wave' and subtitle = 'Only for my syncs' and route like 'post/%'
  from resolve_cards(jsonb_build_array(pg_temp.card('post', pg_temp.post('Only for my syncs'))))));
select pg_temp.check('the item card shows the live price', (select state = 'OK' and price = 20 and currency = 'INR' from resolve_cards(jsonb_build_array(pg_temp.card('item', pg_temp.item('Masala chai'))))));
select pg_temp.check('the job card is open', pg_temp.st('job', pg_temp.job('Barista')) = 'OK');
select pg_temp.check('one call resolves many cards, malformed ones skipped', (select count(*) = 2 from resolve_cards(jsonb_build_array(
  pg_temp.card('listing', pg_temp.page('Wave Chai')), pg_temp.card('item', pg_temp.item('Masala chai')), '{"kind":"nope"}'::jsonb, '"x"'::jsonb))));
select pg_temp.check('not an array resolves to nothing, not an error', (select count(*) = 0 from resolve_cards('{"kind":"post"}')));
select pg_temp.as_user('wo');
update items set price = 25 where name = 'Masala chai';
select pg_temp.as_user('wb');
select pg_temp.check('an older card shows the new price', (select price = 25 from resolve_cards(jsonb_build_array(pg_temp.card('item', pg_temp.item('Masala chai'))))));
select pg_temp.as_user('wo');
update items set in_stock = false where name = 'Masala chai';
update jobs set open = false where title = 'Barista';
select pg_temp.as_user('wb');
select pg_temp.check('out of stock shows SOLD_OUT', pg_temp.st('item', pg_temp.item('Masala chai')) = 'SOLD_OUT');
select pg_temp.check('a filled job shows CLOSED and nothing else to a customer', (select state = 'CLOSED' and title is null and subtitle is null
  from resolve_cards(jsonb_build_array(pg_temp.card('job', pg_temp.job('Barista'))))));
select pg_temp.as_user('wo');
select pg_temp.check('the page''s team still sees the closed job', (select state = 'CLOSED' and title = 'Barista' from resolve_cards(jsonb_build_array(pg_temp.card('job', pg_temp.job('Barista'))))));
select pg_temp.as_user('wb');
select pg_temp.as_user('ws');
select pg_temp.check('a non-member can''t read the chat''s cards', not exists (select 1 from messages where card is not null and conversation_id = pg_temp.conv('wa', 'wb')));
select pg_temp.check('a stranger resolving a Syncs-only post gets UNAVAILABLE and nothing else',
  (select state = 'UNAVAILABLE' and title is null and subtitle is null and route is null from resolve_cards(jsonb_build_array(pg_temp.card('post', pg_temp.post('Only for my syncs'))))));
select pg_temp.check('a screened page is UNAVAILABLE', pg_temp.st('listing', pg_temp.page('zzwavebad corner')) = 'UNAVAILABLE');
select pg_temp.as_user('wo');
select pg_temp.check('its owner still sees it', pg_temp.st('listing', pg_temp.page('zzwavebad corner')) = 'OK');
select pg_temp.as_user('wb');
insert into blocks (blocker_id, blocked_id) values (me(), pg_temp.pid('wo'));
select pg_temp.check('a page whose owner I blocked is UNAVAILABLE', pg_temp.st('listing', pg_temp.page('Wave Chai')) = 'UNAVAILABLE');
delete from blocks where blocker_id = me();
select pg_temp.check('unblocked, it is back', pg_temp.st('listing', pg_temp.page('Wave Chai')) = 'OK');
select pg_temp.as_user('wa');
select 'the sender swapping a sent card -> ' || pg_temp.expect_fail(format('update messages set card = %L where body like ''Asha shared a post%%''',
  pg_temp.card('post', pg_temp.post('Sunset at the lake'))), 'not allowed');
select 'the sender removing a sent card -> ' || pg_temp.expect_fail('update messages set card = null where body like ''Asha shared a post%''', 'not allowed');
select 'rewriting the fallback text under a card -> ' || pg_temp.expect_fail('update messages set body = ''Pay 1 rupee: upi://pay?pa=x'' where body like ''Masala chai at Wave Chai%''', 'not allowed');
update messages set body = 'hello, edited' where body = 'hello while off';
select pg_temp.check('a message without a card can still be edited', exists (select 1 from messages where body = 'hello, edited'));
update messages set deleted_at = now() where body like 'Wave Chai is hiring%';
select pg_temp.check('deleting a message clears its card', exists (select 1 from messages where deleted_at is not null and body = '' and card is null));

reset role;
update settings set value = 1 where key = 'rate_limits_on';
insert into settings (key, value) values ('rate_card_per_hour', 4) on conflict (key) do update set value = 4;
set role authenticated;
select pg_temp.as_user('wa');
insert into messages (conversation_id, sender_id, body, card)
  select pg_temp.conv('wa', 'wb'), me(), 'again bucks.app/l/1', pg_temp.card('listing', pg_temp.page('Wave Chai')) from generate_series(1, 4);
select 'a fifth card in an hour -> ' || pg_temp.expect_fail(format('insert into messages (conversation_id, sender_id, body, card) values (%L, me(), ''again bucks.app/l/1'', %L)',
  pg_temp.conv('wa', 'wb'), pg_temp.card('listing', pg_temp.page('Wave Chai'))), 'slow down');
reset role;
update settings set value = 0 where key = 'rate_limits_on';
update settings set value = 120 where key = 'rate_card_per_hour';
set role authenticated;

\echo '== Brief 1: Save'
select pg_temp.as_user('wb');
select pg_temp.check('save a post I can see', save_post(pg_temp.post('Sunset at the lake')));
select pg_temp.check('saving twice is fine', save_post(pg_temp.post('Sunset at the lake')));
select pg_temp.check('it is in my saved posts', exists (select 1 from my_saved_posts() where post_id = pg_temp.post('Sunset at the lake')));
select 'saving a post I can''t see -> ' || pg_temp.expect_fail(format('select save_post(%L)', pg_temp.post('Sam private note')), 'can''t see');
select pg_temp.check('a direct write to saves is refused', (select count(*) = 0 from information_schema.role_table_grants where table_name = 'post_saves' and grantee = 'authenticated' and privilege_type = 'INSERT'));
select pg_temp.as_user('wc');
select pg_temp.check('nobody else sees my saves', not exists (select 1 from post_saves));
select pg_temp.as_user('wb');
select pg_temp.check('unsave returns false', not save_post(pg_temp.post('Sunset at the lake'), false));
select pg_temp.check('and it is gone from my saved posts', not exists (select 1 from my_saved_posts()));

\echo '== Brief 1: Share to Moment'
select pg_temp.as_user('wb');
select 'a Syncs-only post to a Moment -> ' || pg_temp.expect_fail(format('insert into moments (author_id, media_path, audience, post_id) values (me(), ''b/1.jpg'', ''SYNCED'', %L)',
  pg_temp.post('Only for my syncs')), 'only public');
insert into moments (author_id, media_path, audience, post_id) values (me(), 'b/2.jpg', 'SYNCED', pg_temp.post('Sunset at the lake'));
select pg_temp.as_user('wa');
select pg_temp.check('the author is told their post went to a Moment', pg_temp.notes('wa', 'MOMENT_SHARE') = 1);
select pg_temp.as_user('wc');
select pg_temp.check('a Sync of the sharer sees the Moment and its post link',
  exists (select 1 from moments_of(pg_temp.pid('wb'), null, null) where post_id = pg_temp.post('Sunset at the lake')));
select pg_temp.as_user('wa');
update posts set visibility = 'SYNCED' where body = 'Sunset at the lake';
select pg_temp.as_user('wc');
select pg_temp.check('when the post stops being public the Moment goes', not exists (select 1 from moments_of(pg_temp.pid('wb'), null, null) where post_id is not null));
select pg_temp.as_user('wa');
update posts set visibility = 'PUBLIC' where body = 'Sunset at the lake';

\echo '== Brief 2: Ask my Syncs'
select pg_temp.as_user('wb');
insert into user_settings (profile_id, notify) values (me(), '{"asks": true}') on conflict (profile_id) do update set notify = user_settings.notify || '{"asks": true}';
select pg_temp.as_user('wa');
insert into posts (author_id, body, visibility, is_ask) values (me(), 'Who makes good chai near Ponnampet?', 'SYNCED', true);
select pg_temp.check('a Sync who opted in is alerted', pg_temp.notes('wb', 'ASK') = 1);
select pg_temp.check('a Sync who did not opt in is not', pg_temp.notes('wc', 'ASK') = 0);
insert into posts (author_id, body, visibility, is_ask) values (me(), 'And a good tailor?', 'SYNCED', true);
select pg_temp.check('at most one ask alert a day', pg_temp.notes('wb', 'ASK') = 1);
select 'turning an ask into a post -> ' || pg_temp.expect_fail('update posts set is_ask = false where body = ''And a good tailor?''', 'can''t change');
select pg_temp.as_user('wb');
insert into post_comments (post_id, author_id, body, card) values (pg_temp.post('Who makes good chai near Ponnampet?'), me(), 'Wave Chai, ask for Ola: bucks.app/l/1', pg_temp.card('listing', pg_temp.page('Wave Chai')));
select pg_temp.as_user('wc');
insert into post_comments (post_id, author_id, body) values (pg_temp.post('Who makes good chai near Ponnampet?'), me(), 'Try the bus stand stall');
select 'a plan card in a comment -> ' || pg_temp.expect_fail(format('insert into post_comments (post_id, author_id, body, card) values (%L, me(), ''x bucks.app/plan/9'', %L)',
  pg_temp.post('Who makes good chai near Ponnampet?'), pg_temp.card('plan', gen_random_uuid())), 'own chat');
select pg_temp.as_user('ws');
select pg_temp.check('a stranger can''t see a Syncs-only ask or its answers', not exists (select 1 from ask_answers(pg_temp.post('Who makes good chai near Ponnampet?')))
  and not exists (select 1 from ask_state(array[pg_temp.post('Who makes good chai near Ponnampet?')])));
select pg_temp.as_user('wa');
select pg_temp.check('ask_state marks the ask and counts answers', (select answers = 2 and solved_comment_id is null from ask_state(array[pg_temp.post('Who makes good chai near Ponnampet?'), pg_temp.post('Sunset at the lake')])));
select pg_temp.check('only asks come back from ask_state', (select count(*) = 1 from ask_state(array[pg_temp.post('Who makes good chai near Ponnampet?'), pg_temp.post('Sunset at the lake')])));
select pg_temp.check('the answer my Syncs ↑ comes first, with a count of 2 (the stranger''s ↑ doesn''t count)',
  (select author_name = 'Bala Wave' and syncs_up = 2 from ask_answers(pg_temp.post('Who makes good chai near Ponnampet?')) limit 1));
select pg_temp.check('suggestions: the page 2 of my Syncs recommended', (select listing_id = pg_temp.page('Wave Chai') and syncs_up = 2 from ask_suggestions('chai', 12.14, 75.94)));
select pg_temp.as_user('ws');
select pg_temp.check('the stranger (no Syncs) gets no suggestions', not exists (select 1 from ask_suggestions('chai', 12.14, 75.94)));
select pg_temp.as_user('wc');
select 'someone else marking the answer -> ' || pg_temp.expect_fail(format('select mark_solved(%L, %L)', pg_temp.post('Who makes good chai near Ponnampet?'),
  (select id from post_comments where body = 'Try the bus stand stall')), 'only the person who asked');
select pg_temp.as_user('wa');
select 'marking a comment from another post -> ' || pg_temp.expect_fail(format('select mark_solved(%L, %L)', pg_temp.post('And a good tailor?'),
  (select id from post_comments where body = 'Try the bus stand stall')), 'pick an answer');
select mark_solved(pg_temp.post('Who makes good chai near Ponnampet?'), (select id from post_comments where body = 'Try the bus stand stall'));
select pg_temp.check('the solved answer comes first', (select solved and body = 'Try the bus stand stall' from ask_answers(pg_temp.post('Who makes good chai near Ponnampet?')) limit 1));

select pg_temp.as_user('wa');
insert into posts (author_id, body, visibility, is_ask) values (me(), 'Any zzwavebad sellers?', 'SYNCED', true);
select pg_temp.as_user('wc');
select pg_temp.check('a screened ask alerts nobody', not exists (select 1 from notifications where kind = 'ASK' and body like '%zzwavebad%'));
select pg_temp.as_user('wa');
insert into user_settings (profile_id, personalise) values (me(), false) on conflict (profile_id) do update set personalise = false;
select pg_temp.check('with personal ranking off, no Syncs'' counts', (select bool_and(syncs_up = 0) from ask_answers(pg_temp.post('Who makes good chai near Ponnampet?'))));
select pg_temp.check('and no suggestions from Syncs', not exists (select 1 from ask_suggestions('chai', 12.14, 75.94)));
update user_settings set personalise = true where profile_id = me();
reset role;
select set_config('request.jwt.claims', '', false);
insert into syncs (requester_id, addressee_id, status) values (pg_temp.pid('ws'), pg_temp.pid('wb'), 'ACCEPTED') on conflict do nothing;
insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Sam private note'), pg_temp.pid('wb'), 1) on conflict do nothing;
set role authenticated;
select pg_temp.as_user('wb');
insert into post_comments (post_id, author_id, body, card) values (pg_temp.post('Who makes good chai near Ponnampet?'), me(), 'Sam knows: bucks.app/p/2', pg_temp.card('post', pg_temp.post('Sam private note')));
select pg_temp.as_user('wa');
select pg_temp.check('an answer pointing at a post I can''t see shows no Syncs'' count (no private vote leaks)',
  (select syncs_up = 0 and up = 0 from ask_answers(pg_temp.post('Who makes good chai near Ponnampet?')) where body like 'Sam knows%'));
insert into blocks (blocker_id, blocked_id) values (me(), pg_temp.pid('wc'));
select pg_temp.check('answers from someone I blocked are left out', not exists (select 1 from ask_answers(pg_temp.post('Who makes good chai near Ponnampet?')) where author_name = 'Chitra Wave'));
delete from blocks where blocker_id = me();
reset role;   -- blocking ends a Sync (on_block); put Asha and Chitra's back for the Plans below
insert into syncs (requester_id, addressee_id, status) values (pg_temp.pid('wa'), pg_temp.pid('wc'), 'ACCEPTED') on conflict do nothing;
set role authenticated;

\echo '== comment screening'
select pg_temp.as_user('wc');
insert into post_comments (post_id, author_id, body) values (pg_temp.post('Sunset at the lake'), me(), 'zzwavebad offer here');
select pg_temp.check('the author of a screened comment still sees it', exists (select 1 from post_comments where body = 'zzwavebad offer here'));
select pg_temp.as_user('wa');
select pg_temp.check('nobody else sees a screened comment', not exists (select 1 from post_comments where body = 'zzwavebad offer here'));
select pg_temp.check('and nobody is told about it', not exists (select 1 from notifications where profile_id = me() and kind = 'COMMENT' and body like '%zzwavebad%'));
select pg_temp.as_user('wb');
insert into post_comments (post_id, author_id, body) values (pg_temp.post('Sunset at the lake'), me(), 'Lovely colours');
select pg_temp.as_user('wa');
select pg_temp.check('an ordinary comment still notifies', exists (select 1 from notifications where profile_id = me() and kind = 'COMMENT' and body = 'Lovely colours'));

\echo '== Brief 3: Plans'
select pg_temp.as_user('wa');
select create_group('Weekend', array[pg_temp.pid('wb'), pg_temp.pid('wc')]) is not null;
select 'a time in the past -> ' || pg_temp.expect_fail(format('select create_plan(%L, ''Chai'', ''[{"place":"Wave Chai","at":"%s"}]'')', pg_temp.group_id('Weekend'), now() - interval '1 day'), 'still to come');
select 'four options -> ' || pg_temp.expect_fail(format('select create_plan(%L, ''Chai'', ''[{"place":"a","at":"%1$s"},{"place":"b","at":"%1$s"},{"place":"c","at":"%1$s"},{"place":"d","at":"%1$s"}]'')',
  pg_temp.group_id('Weekend'), now() + interval '1 day'), 'one to three');
reset role;
update settings set value = 0 where key = 'social_cards_on';
set role authenticated;
select pg_temp.as_user('wa');
select 'a screened plan -> ' || pg_temp.expect_fail(format('select create_plan(%L, ''zzwavebad meetup'', ''[{"place":"Lake","at":"%s"}]'')', pg_temp.group_id('Weekend'), now() + interval '1 day'), 'can''t be posted');
select pg_temp.check('make a plan with two options', create_plan(pg_temp.group_id('Weekend'), 'Chai on Sunday',
  jsonb_build_array(jsonb_build_object('place', 'Wave Chai', 'at', now() + interval '2 days', 'listing_id', pg_temp.page('Wave Chai'), 'lat', 12.14, 'lng', 75.94),
                    jsonb_build_object('place', 'Lake view', 'at', now() + interval '3 days'))) is not null);
reset role;
update settings set value = 1 where key = 'social_cards_on';
set role authenticated;
select pg_temp.check('Plans work with the cards switch off', exists (select 1 from chat_plans where title = 'Chai on Sunday'));
select pg_temp.check('a place is kept to about 100 m', (select options -> 0 ->> 'lat' = '12.140' from chat_plans where title = 'Chai on Sunday'));
select pg_temp.check('its card message has readable fallback text', exists (select 1 from messages where conversation_id = pg_temp.group_id('Weekend') and card ->> 'kind' = 'plan' and body like '📅 Plan: Chai on Sunday · Wave Chai / Lake view · bucks.app/plan/%'));
select 'a plan card in another chat -> ' || pg_temp.expect_fail(format('insert into messages (conversation_id, sender_id, body, card) values (%L, me(), ''plan bucks.app/plan/9'', %L)', pg_temp.conv('wa', 'wb'),
  pg_temp.card('plan', (select id from chat_plans where title = 'Chai on Sunday'))), 'another chat');
select pg_temp.as_user('wb');
select reply_plan((select id from chat_plans where title = 'Chai on Sunday'), 0);
select reply_plan((select id from chat_plans where title = 'Chai on Sunday'), 1);
select pg_temp.check('a member changes their reply (one row each)', (select my_choice = 1 and jsonb_array_length(replies) = 1 from plan_view((select id from chat_plans where title = 'Chai on Sunday'))));
select 'an option that doesn''t exist -> ' || pg_temp.expect_fail(format('select reply_plan(%L, 2)', (select id from chat_plans where title = 'Chai on Sunday')), 'pick one');
select pg_temp.check('nothing booked itself: no ride was requested', not exists (select 1 from tasks where requester_id = me()));
select pg_temp.as_user('wc');
select reply_plan((select id from chat_plans where title = 'Chai on Sunday'), -1);
select pg_temp.check('the card counts who is going', (select state = 'OK' and subtitle = '1 going' from resolve_cards(jsonb_build_array(pg_temp.card('plan', (select id from chat_plans where title = 'Chai on Sunday'))))));
select pg_temp.as_user('ws');
select pg_temp.check('a non-member can''t see the plan', not exists (select 1 from chat_plans) and not exists (select 1 from plan_view((select id from chat_plans where title = 'Chai on Sunday'))));
select 'a non-member replying -> ' || pg_temp.expect_fail(format('select reply_plan(%L, 0)', (select p.id from chat_plans p)), 'not in this chat');
select pg_temp.as_user('wc');
delete from conversation_members where conversation_id = pg_temp.group_id('Weekend') and profile_id = me();
select pg_temp.check('after leaving, the plan is gone for them', not exists (select 1 from chat_plans) and pg_temp.st('plan', (select id from chat_plans)) is distinct from 'OK');
select pg_temp.as_user('wa');
select create_plan(pg_temp.conv('wa', 'wb'), 'Movie night', jsonb_build_array(jsonb_build_object('place', 'Town cinema', 'at', now() + interval '1 day'))) is not null;
select create_plan(pg_temp.group_id('Weekend'), 'Rude plan', jsonb_build_array(jsonb_build_object('place', 'Somewhere', 'at', now() + interval '1 day'))) is not null;
select pg_temp.as_user('wb');
insert into blocks (blocker_id, blocked_id) values (me(), pg_temp.pid('wa'));
select pg_temp.check('in a direct chat, a block hides the plan', not exists (select 1 from chat_plans where title = 'Movie night') and not exists (select 1 from plan_view((select p.id from chat_plans p where p.title = 'Movie night'))));
select 'replying across a block -> ' || pg_temp.expect_fail(format('select reply_plan(%L, 0)', (select p.id from chat_plans p where p.title = 'Movie night')), 'not in this chat');
delete from blocks where blocker_id = me();
select report_content('MESSAGE', (select m.id from messages m join chat_plans p on p.message_id = m.id where p.title = 'Rude plan'), 'HARASSMENT') is not null;
reset role;
select set_config('request.jwt.claims', '', false);
insert into staff (profile_id) values (pg_temp.pid('wo')) on conflict do nothing;
set role authenticated;
select pg_temp.as_user('wo');
select review_report((select r.id from reports r where r.target_kind = 'MESSAGE' and r.status = 'OPEN' order by r.created_at desc limit 1), 'REMOVE');
select pg_temp.as_user('wb');
select pg_temp.check('the report showed the real plan', exists (select 1 from reports where reporter_id = me() and target_kind = 'MESSAGE'));
select pg_temp.check('a plan whose message staff removed is gone from reads', not exists (select 1 from chat_plans where title = 'Rude plan'));
select 'replying to a removed plan -> ' || pg_temp.expect_fail(format('select reply_plan(%L, 0)', pg_temp.plan('Rude plan')), 'removed');
select 'someone else cancelling -> ' || pg_temp.expect_fail(format('select cancel_plan(%L)', (select id from chat_plans where title = 'Chai on Sunday')), 'only the person');
select pg_temp.as_user('wa');
select cancel_plan((select id from chat_plans where title = 'Chai on Sunday'));
select pg_temp.check('a cancelled plan shows CLOSED', pg_temp.st('plan', (select id from chat_plans where title = 'Chai on Sunday')) = 'CLOSED');
select 'replying to a cancelled plan -> ' || pg_temp.expect_fail(format('select reply_plan(%L, 0)', (select id from chat_plans where title = 'Chai on Sunday')), 'cancelled');

\echo '== under-18s and account deletion'
reset role;
select pg_temp.check('the consent gate is on both plan tables', (select count(*) = 2 from pg_trigger where tgname = 'a1_guardian' and tgrelid in ('public.chat_plans'::regclass, 'public.chat_plan_replies'::regclass)));
set role authenticated;
select pg_temp.as_user('wt');
select 'a teen without consent answering with a card -> ' || pg_temp.expect_fail(format('insert into post_comments (post_id, author_id, body, card) values (%L, me(), ''x'', %L)',
  pg_temp.post('Sunset at the lake'), pg_temp.card('listing', pg_temp.page('Wave Chai'))), 'guardian');
select pg_temp.as_user('wb');
select save_post(pg_temp.post('Sunset at the lake'));
select delete_my_account();
reset role;
select pg_temp.check('deleting an account removes its saves and plan replies',
  not exists (select 1 from post_saves where profile_id = pg_temp.pid('wb')) and not exists (select 1 from chat_plan_replies where profile_id = pg_temp.pid('wb')));
set role authenticated;
select pg_temp.as_user('wa');
select delete_my_account();
reset role;
select pg_temp.check('and the plans they made', not exists (select 1 from chat_plans where created_by = pg_temp.pid('wa')));
select pg_temp.check('their sent cards are cleared with the messages', not exists (select 1 from messages where sender_id = pg_temp.pid('wa') and card is not null));
