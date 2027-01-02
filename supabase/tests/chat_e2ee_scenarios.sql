-- chat_e2ee.sql: encrypted direct chats, Phase E1 (docs/E2EE_ARCHITECTURE.md §3.3). Every line prints ok or FAIL.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
-- Like expect_fail, but matches the error's DETAIL (BK_… codes the apps act on).
create or replace function pg_temp.expect_detail(sql text, want text) returns text language plpgsql as $$
declare d text;
begin execute sql; return 'FAIL (no error): ' || want;
exception when others then get stacked diagnostics d = pg_exception_detail;
  return case when d = want then 'ok, refused with ' || want else 'FAIL wrong error: ' || sqlerrm || ' / ' || coalesce(d, '') end; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql security definer as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.dev(u text) returns uuid language sql security definer as $$ select d.id from public.e2ee_devices d where d.profile_id = pg_temp.pid(u) order by d.updated_at desc limit 1 $$;
create or replace function pg_temp.conv(a text, b text) returns uuid language sql security definer as $$
  select c.id from public.conversations c where c.kind = 'DIRECT'
    and exists (select 1 from public.conversation_members m where m.conversation_id = c.id and m.profile_id = pg_temp.pid(a))
    and exists (select 1 from public.conversation_members m where m.conversation_id = c.id and m.profile_id = pg_temp.pid(b)) limit 1 $$;
create or replace function pg_temp.epoch(c uuid) returns int language sql security definer as $$ select epoch from public.conversation_e2ee where conversation_id = c $$;
create or replace function pg_temp.body(c uuid) returns text language sql security definer as $$ select body from public.messages where conversation_id = c order by created_at desc limit 1 $$;
-- Stand-ins for the phones' base64 (the server never parses MLS; it only stores and orders it).
create or replace function pg_temp.b64(s text) returns text language sql as $$ select replace(encode(convert_to(s || repeat('.', 24), 'UTF8'), 'base64'), E'\n', '') $$;

insert into settings (key, value) values ('pilot_skip_checks', 1) on conflict (key) do update set value = 1;

set role authenticated;
select pg_temp.as_user('ea'); select (ensure_profile('Esha Enc', '9000003101')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('eb'); select (ensure_profile('Bilal Enc', '9000003102')).id is not null; select set_birth_date((current_date - interval '31 years')::date);
select pg_temp.as_user('ec'); select (ensure_profile('Chandra Enc', '9000003103')).id is not null; select set_birth_date((current_date - interval '32 years')::date);
select pg_temp.as_user('eo'); select (ensure_profile('Old Build', '9000003104')).id is not null; select set_birth_date((current_date - interval '33 years')::date);
reset role;
select set_config('request.jwt.claims', '', false);
insert into syncs (requester_id, addressee_id, status) values
  (pg_temp.pid('ea'), pg_temp.pid('eb'), 'ACCEPTED'), (pg_temp.pid('ea'), pg_temp.pid('ec'), 'ACCEPTED'), (pg_temp.pid('ea'), pg_temp.pid('eo'), 'ACCEPTED')
on conflict do nothing;

set role authenticated;
select pg_temp.as_user('ea');
select start_direct(pg_temp.pid('eb')) is not null; select start_direct(pg_temp.pid('ec')) is not null; select start_direct(pg_temp.pid('eo')) is not null;
select create_group('Enc group', array[pg_temp.pid('eb'), pg_temp.pid('ec')]) is not null;

-- ---------- off until the switch ----------
select pg_temp.check('the switch row exists and is 0', (select value from settings where key = 'chat_e2ee_on') = 0);
select pg_temp.expect_detail($$select e2ee_register_device('QUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUE=', repeat('K', 96), 'Pixel')$$, 'BK_FEATURE_OFF');
-- While off, nothing changes for chats: readable text goes through.
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'plain while off');
select pg_temp.check('readable text while the switch is off', pg_temp.body(pg_temp.conv('ea', 'eb')) = 'plain while off');
-- An envelope outside an encrypted chat is refused, switch or not.
select pg_temp.expect_detail(format($$insert into messages (conversation_id, sender_id, body) values (%L, %L, %L)$$, pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'mls1:' || pg_temp.b64('x')), 'BK_E2EE_NOT_ON');
reset role;
update settings set value = 1 where key = 'chat_e2ee_on';
set role authenticated;

-- ---------- devices ----------
select pg_temp.as_user('ea');
select pg_temp.check('Esha registers her phone', e2ee_register_device('QUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUE=', repeat('K', 96), 'Pixel') is not null);
select pg_temp.as_user('eb');
select pg_temp.check('Bilal registers his phone', e2ee_register_device('QkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkI=', repeat('L', 96), 'iPhone') is not null);
select pg_temp.as_user('ec');
select pg_temp.check('Chandra registers her phone', e2ee_register_device('Q0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0M=', repeat('M', 96), '') is not null);
select pg_temp.as_user('ea');
select pg_temp.check('a member sees only her own device rows', (select count(*) from e2ee_devices) = 1);
select pg_temp.check('the directory hands out Bilal''s key package', (select count(*) from fetch_e2ee_key_packages(array[pg_temp.pid('eb')])) = 1);

-- ---------- starting a direct chat's group ----------
select pg_temp.expect_detail(format($$select e2ee_start_group(%L, %L, 'R3JvdXBJZDE=', %L, array[%L]::uuid[])$$,
  pg_temp.conv('ea', 'eo'), pg_temp.dev('ea'), pg_temp.b64('welcome'), pg_temp.dev('eb')), 'BK_E2EE_PEER');
select pg_temp.expect_fail(format($$select e2ee_start_group(%L, %L, 'R3JvdXBJZDE=', %L, array[%L]::uuid[])$$,
  pg_temp.conv('ea', 'eb'), pg_temp.dev('ea'), pg_temp.b64('welcome'), pg_temp.dev('ec')), 'not in this chat');
select pg_temp.expect_detail(format($$select e2ee_start_group((select id from conversations where title = 'Enc group'), %L, 'R3JvdXBJZDE=', %L, array[%L, %L]::uuid[])$$,
  pg_temp.dev('ea'), pg_temp.b64('welcome'), pg_temp.dev('eb'), pg_temp.dev('ec')), 'BK_FEATURE_OFF');
select pg_temp.expect_fail(format($$select e2ee_start_group(%L, %L, 'R3JvdXBJZDE=', %L, array[%L]::uuid[])$$,
  pg_temp.conv('ea', 'eb'), pg_temp.dev('eb'), pg_temp.b64('welcome'), pg_temp.dev('ea')), 'register this phone');
select pg_temp.check('Esha starts the Esha–Bilal group at epoch 1',
  e2ee_start_group(pg_temp.conv('ea', 'eb'), pg_temp.dev('ea'), 'R3JvdXBJZDE=', pg_temp.b64('welcome for bilal'), array[pg_temp.dev('eb')]) = 1);
select pg_temp.check('the chat is encrypted', e2ee_active(pg_temp.conv('ea', 'eb')));
select pg_temp.check('the server knows both devices are in it',
  (select mls_devices @> array[pg_temp.dev('ea'), pg_temp.dev('eb')] from conversation_e2ee where conversation_id = pg_temp.conv('ea', 'eb')));
select pg_temp.as_user('eb');
select pg_temp.expect_detail(format($$select e2ee_start_group(%L, %L, 'R3JvdXBJZDI=', %L, array[%L]::uuid[])$$,
  pg_temp.conv('ea', 'eb'), pg_temp.dev('eb'), pg_temp.b64('welcome'), pg_temp.dev('ea')), 'BK_E2EE_EXISTS');
select pg_temp.check('Bilal sees the Welcome naming his phone', (select count(*) from e2ee_handshakes where kind = 'WELCOME' and conversation_id = pg_temp.conv('ea', 'eb')) = 1);
select pg_temp.as_user('ec');
select pg_temp.check('Chandra sees nothing of a chat she is not in', (select count(*) from e2ee_handshakes) = 0 and (select count(*) from conversation_e2ee) = 0);

-- ---------- messages in an encrypted chat ----------
select pg_temp.as_user('ea');
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'mls1:' || pg_temp.b64('ciphertext one'));
select pg_temp.check('an envelope goes into an encrypted chat', pg_temp.body(pg_temp.conv('ea', 'eb')) like 'mls1:%');
select pg_temp.expect_detail(format($$insert into messages (conversation_id, sender_id, body) values (%L, %L, 'hello in the clear')$$, pg_temp.conv('ea', 'eb'), pg_temp.pid('ea')), 'BK_E2EE_REQUIRED');
select pg_temp.expect_fail(format($$insert into messages (conversation_id, sender_id, body, card) values (%L, %L, %L, '{"kind":"post","id":"0190a1b2-0000-7000-8000-000000000001"}')$$,
  pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'mls1:' || pg_temp.b64('with a card column')), 'inside the encrypted message');
select pg_temp.expect_fail(format($$insert into messages (conversation_id, sender_id, body, attachment) values (%L, %L, %L, '{"path":"x/y.jpg","name":"y.jpg","mime":"image/jpeg","size":1}')$$,
  pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'mls1:' || pg_temp.b64('with an attachment column')), 'inside the encrypted message');
select pg_temp.expect_fail(format($$insert into messages (conversation_id, sender_id, body) values (%L, %L, %L)$$, pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'mls1:not base64!'), 'end-to-end encrypted');
-- A long envelope fits (the text inside is at most 8000 bytes; base64 and MLS framing make it longer).
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'mls1:' || repeat('QUJD', 3000));
select pg_temp.check('a 12000-character envelope is accepted', length(pg_temp.body(pg_temp.conv('ea', 'eb'))) = 12005);
select pg_temp.expect_fail(format($$insert into messages (conversation_id, sender_id, body) values (%L, %L, %L)$$, pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'mls1:' || repeat('QUJD', 4100)), 'messages_body_len');
-- Editing an encrypted message is refused; deleting it works.
select pg_temp.expect_fail(format($$update messages set body = %L where id = (select id from messages where conversation_id = %L and body like 'mls1:%%' order by created_at limit 1)$$,
  'mls1:' || pg_temp.b64('edited'), pg_temp.conv('ea', 'eb')), 'can''t be edited');
update messages set deleted_at = now() where id = (select id from messages where conversation_id = pg_temp.conv('ea', 'eb') and length(body) = 12005);
select pg_temp.check('an encrypted message can be deleted', (select deleted_at is not null and body = '' from messages where conversation_id = pg_temp.conv('ea', 'eb') order by created_at desc limit 1));
-- The server's own cards (a plan, a call) still go in, readable.
reset role;
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'Missed call');
select pg_temp.check('a server-written message passes the guard', pg_temp.body(pg_temp.conv('ea', 'eb')) = 'Missed call');
-- Kill switch: back to 0, phones send readable text again even here.
update settings set value = 0 where key = 'chat_e2ee_on';
set role authenticated;
select pg_temp.as_user('eb');
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv('ea', 'eb'), pg_temp.pid('eb'), 'readable again');
select pg_temp.check('with the switch at 0, readable text goes into an encrypted chat', pg_temp.body(pg_temp.conv('ea', 'eb')) = 'readable again');
reset role;
update settings set value = 1 where key = 'chat_e2ee_on';
set role authenticated;

-- ---------- commits: one per epoch ----------
select pg_temp.as_user('eb');
select pg_temp.check('Bilal''s key rotation moves the group to epoch 2',
  e2ee_commit(pg_temp.conv('ea', 'eb'), pg_temp.dev('eb'), 'R3JvdXBJZDE=', 1, pg_temp.b64('commit from bilal')) = 2);
select pg_temp.as_user('ea');
select pg_temp.expect_detail(format($$select e2ee_commit(%L, %L, 'R3JvdXBJZDE=', 1, %L)$$, pg_temp.conv('ea', 'eb'), pg_temp.dev('ea'), pg_temp.b64('late commit from esha')), 'BK_E2EE_EPOCH');
select pg_temp.expect_detail(format($$select e2ee_commit(%L, %L, 'T3RoZXJHcm91cA==', 2, %L)$$, pg_temp.conv('ea', 'eb'), pg_temp.dev('ea'), pg_temp.b64('wrong group')), 'BK_E2EE_EPOCH');
select pg_temp.expect_fail(format($$select e2ee_commit(%L, %L, 'R3JvdXBJZDE=', 2, %L, %L, array[%L]::uuid[])$$,
  pg_temp.conv('ea', 'eb'), pg_temp.dev('ea'), pg_temp.b64('adds a stranger'), pg_temp.b64('welcome'), pg_temp.dev('ec')), 'not in this chat');
select pg_temp.expect_fail(format($$select e2ee_commit(%L, %L, 'R3JvdXBJZDE=', 2, %L, %L)$$,
  pg_temp.conv('ea', 'eb'), pg_temp.dev('ea'), pg_temp.b64('welcome without adds'), pg_temp.b64('welcome')), 'only then');
select pg_temp.check('the log holds one commit per epoch', (select count(*) from e2ee_handshakes where kind = 'COMMIT' and conversation_id = pg_temp.conv('ea', 'eb')) = 1);
select pg_temp.check('the epoch is 2', pg_temp.epoch(pg_temp.conv('ea', 'eb')) = 2);

-- ---------- a new phone: the old one is retired and the other side adds the new one ----------
select pg_temp.as_user('eb');
select e2ee_register_device('QkJCQk5FV05FV05FV05FV05FV05FV05FV05FV05FV04=', repeat('N', 96), 'new iPhone') is not null;
select pg_temp.check('registering a new phone retires the old one', (select count(*) from e2ee_devices) = 1);
select pg_temp.expect_detail(format($$select e2ee_commit(%L, %L, 'R3JvdXBJZDE=', 2, %L)$$, pg_temp.conv('ea', 'eb'), pg_temp.dev('eb'), pg_temp.b64('new phone tries to commit')), 'BK_E2EE_NOT_IN');
select pg_temp.as_user('ea');
select pg_temp.check('Esha adds Bilal''s new phone (and removes the old) at epoch 2',
  e2ee_commit(pg_temp.conv('ea', 'eb'), pg_temp.dev('ea'), 'R3JvdXBJZDE=', 2, pg_temp.b64('swap bilal phone'), pg_temp.b64('welcome new phone'),
              array[pg_temp.dev('eb')], (select array_agg(x) from unnest((select mls_devices from conversation_e2ee where conversation_id = pg_temp.conv('ea', 'eb'))) x
                                          where x not in (pg_temp.dev('ea'), pg_temp.dev('eb')))) = 3);
select pg_temp.as_user('eb');
select pg_temp.check('the new phone sees its Welcome at epoch 3',
  (select count(*) from e2ee_handshakes where kind = 'WELCOME' and epoch = 3 and pg_temp.dev('eb') = any(recipients)) = 1);
select pg_temp.check('the server''s device list is Esha''s and the new phone',
  (select mls_devices @> array[pg_temp.dev('ea'), pg_temp.dev('eb')] and cardinality(mls_devices) = 2 from conversation_e2ee where conversation_id = pg_temp.conv('ea', 'eb')));

-- ---------- reports carry the reporter's decrypted text ----------
select pg_temp.as_user('ea');
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv('ea', 'eb'), pg_temp.pid('ea'), 'mls1:' || pg_temp.b64('something to report'));
select pg_temp.as_user('eb');
select report_content('MESSAGE', (select id from messages where conversation_id = pg_temp.conv('ea', 'eb') and body like 'mls1:%' and deleted_at is null order by created_at desc limit 1), 'SPAM', '') is not null;
select e2ee_attach_report_text((select id from reports where reporter_id = pg_temp.pid('eb') order by created_at desc limit 1), 'send me your OTP');
reset role;
select pg_temp.check('the snapshot is the reporter''s decrypted text',
  (select snapshot = 'Decrypted on the reporter''s phone: send me your OTP' and e2ee_original like 'mls1:%' from reports where reporter_id = pg_temp.pid('eb') order by created_at desc limit 1));
set role authenticated;
select pg_temp.as_user('eb');
select pg_temp.expect_fail($$select e2ee_attach_report_text((select id from reports where reporter_id = pg_temp.pid('eb') order by created_at desc limit 1), 'changed my mind')$$, 'already has its text');
select pg_temp.as_user('ea');
select pg_temp.expect_fail($$select e2ee_attach_report_text((select id from reports order by created_at desc limit 1), 'not mine')$$, 'report not found');

-- ---------- a chat media ban (nudity_flags.sql) also stops encrypted files ----------
reset role;
insert into settings (key, value) values ('nudity_flags_on', 1) on conflict (key) do update set value = 1;
set role authenticated;
select pg_temp.as_user('ea');
insert into storage.objects (bucket_id, name, owner) values ('chat-e2ee', pg_temp.conv('ea', 'eb')::text || '/before-ban.bin', 'ea');
select pg_temp.check('an encrypted upload works with no ban', exists (select 1 from storage.objects where name like '%/before-ban.bin'));
reset role;
insert into chat_media_bans (profile_id, ends_at, days) values (pg_temp.pid('ea'), now() + interval '7 days', 7);
set role authenticated;
select pg_temp.as_user('ea');
select 'a banned person can''t upload an encrypted file -> ' || pg_temp.expect_fail(format('insert into storage.objects (bucket_id, name, owner) values (''chat-e2ee'', %L, ''ea'')',
  pg_temp.conv('ea', 'eb')::text || '/banned.bin'), 'row-level security');
select pg_temp.as_user('eb');
insert into storage.objects (bucket_id, name, owner) values ('chat-e2ee', pg_temp.conv('ea', 'eb')::text || '/other-side.bin', 'eb');
select pg_temp.check('the other person can still upload', exists (select 1 from storage.objects where name like '%/other-side.bin'));
reset role;
update settings set value = 0 where key = 'nudity_flags_on';
set role authenticated;
select pg_temp.as_user('ea');
insert into storage.objects (bucket_id, name, owner) values ('chat-e2ee', pg_temp.conv('ea', 'eb')::text || '/switch-off.bin', 'ea');
select pg_temp.check('with nudity_flags_on at 0 the ban is not enforced', exists (select 1 from storage.objects where name like '%/switch-off.bin'));
reset role;
delete from chat_media_bans where profile_id = pg_temp.pid('ea');
set role authenticated;
select pg_temp.as_user('ea');

-- ---------- the key directory's LISTING rule still holds ----------
select pg_temp.check('e2ee_active is false for a chat that never started a group', not e2ee_active(pg_temp.conv('ea', 'ec')));

-- ---------- deleting an account removes its phones ----------
reset role;
create temp table gone as select pg_temp.pid('ec') as id;
insert into e2ee_handshakes (conversation_id, group_id, kind, epoch, sender_id, payload)
  values (pg_temp.conv('ea', 'ec'), 'R3JvdXBJZDM=', 'COMMIT', 5, pg_temp.pid('ec'), pg_temp.b64('old commit'));
set role authenticated;
select pg_temp.as_user('ec');
select delete_my_account();
reset role;
select pg_temp.check('a deleted account leaves the key directory', (select id from gone) is not null and not exists (select 1 from e2ee_devices where profile_id = (select id from gone)));
select pg_temp.check('the deleted account''s handshake rows stay, unnamed',
  exists (select 1 from e2ee_handshakes where group_id = 'R3JvdXBJZDM=' and sender_id is null) and not exists (select 1 from e2ee_handshakes where sender_id = (select id from gone)));
