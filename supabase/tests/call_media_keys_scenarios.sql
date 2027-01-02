-- Scenario tests for call_media_keys.sql: call encryption keys (phase 1). The switch is off by default, only the call's two people can
-- read its key, the callee's app signals support by answering with answer_call_e2ee, and the key goes when the call ends or after 24 hours.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;

-- Two keys in the shape the apps send (32 bytes, standard base64).
\set k1 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8='
\set k2 'ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8='

select pg_temp.as_user('ck_alice'); select (public.ensure_profile('Alice CK', '9000013001')).id as a \gset
select pg_temp.as_user('ck_bob'); select (public.ensure_profile('Bob CK', '9000013002')).id as b \gset
select pg_temp.as_user('ck_carol'); select (public.ensure_profile('Carol CK', '9000013003')).id as c \gset
insert into public.syncs (requester_id, addressee_id, status) values (:'a', :'b', 'ACCEPTED'), (:'a', :'c', 'ACCEPTED') on conflict do nothing;
select pg_temp.as_user('ck_alice'); select public.start_direct(:'b') as conv \gset

\echo '== The switch is off by default, and a missing row is off too'
select pg_temp.check('call_e2ee_on starts at 0', (select value from public.settings where key = 'call_e2ee_on') = 0);
select pg_temp.check('switch reads as off', not public.call_e2ee_enabled());
select (public.start_call(:'conv', 'AUDIO')).id as call0 \gset
select pg_temp.check('offer refused while off', (public.offer_call_key(:'call0', :'k1') ->> 'stored')::boolean = false);
select pg_temp.check('no key stored while off', not exists (select 1 from public.call_media_keys where call_id = :'call0'));
delete from public.settings where key = 'call_e2ee_on';
select pg_temp.check('missing row reads as off', not public.call_e2ee_enabled());
select pg_temp.check('offer refused with no row', (public.offer_call_key(:'call0', :'k1') ->> 'stored')::boolean = false);
select pg_temp.as_user('ck_bob');
select pg_temp.check('answer without a key is a plain answer', (select r -> 'call' ->> 'status' = 'ANSWERED' and r ->> 'media_key' is null from public.answer_call_e2ee(:'call0') r));
select (public.end_call(:'call0')).status is not null;
insert into public.settings (key, value) values ('call_e2ee_on', 1);
select pg_temp.check('switch on', public.call_e2ee_enabled());

\echo '== The caller offers a key; only the two people on the call can read it'
select pg_temp.as_user('ck_alice'); select (public.start_call(:'conv', 'VIDEO')).id as call1 \gset
select 'bad key -> ' || pg_temp.expect_fail(format('select public.offer_call_key(%L, %L)', :'call1', 'not-a-key'), 'invalid call key');
select pg_temp.check('offer stored', (public.offer_call_key(:'call1', :'k1') ->> 'stored')::boolean);
select pg_temp.check('a second, different key is not stored', (public.offer_call_key(:'call1', :'k2') ->> 'stored')::boolean = false);
select pg_temp.check('the first key stays', (select media_key = :'k1' from public.call_media_keys where call_id = :'call1'));
select pg_temp.as_user('ck_bob');
select 'callee cannot offer -> ' || pg_temp.expect_fail(format('select public.offer_call_key(%L, %L)', :'call1', :'k2'), 'call not found');

set role authenticated;
select pg_temp.as_user('ck_carol');
select pg_temp.check('an outsider sees no key row', (select count(*) from public.call_media_keys) = 0);
select 'outsider cannot ask for the key -> ' || pg_temp.expect_fail(format('select public.call_media_key(%L)', :'call1'), 'call not found');
select 'outsider cannot answer -> ' || pg_temp.expect_fail(format('select public.answer_call_e2ee(%L)', :'call1'), 'call not found');
select 'nobody can write keys directly -> ' || pg_temp.expect_fail(format('insert into public.call_media_keys (call_id, media_key, offered_by) values (%L, %L, %L)', :'call1', :'k2', :'c'), 'permission denied');
select pg_temp.as_user('ck_alice');
select pg_temp.check('the caller sees its key row', (select count(*) from public.call_media_keys where call_id = :'call1') = 1);
select pg_temp.check('no key is in use before the answer', public.call_media_key(:'call1') ->> 'media_key' is null);

\echo '== A new build answers with answer_call_e2ee: both phones get the same key'
select pg_temp.as_user('ck_bob');
select pg_temp.check('the callee sees the key row', (select count(*) from public.call_media_keys where call_id = :'call1') = 1);
select pg_temp.check('answer returns the key', (select r -> 'call' ->> 'status' = 'ANSWERED' and r ->> 'media_key' = :'k1' from public.answer_call_e2ee(:'call1') r));
select pg_temp.check('answering again returns the same key', public.answer_call_e2ee(:'call1') ->> 'media_key' = :'k1');
select pg_temp.as_user('ck_alice');
select pg_temp.check('the caller reads the accepted key', public.call_media_key(:'call1') ->> 'media_key' = :'k1');
select 'encrypted call cannot become a group call -> ' || pg_temp.expect_fail(format('select public.promote_call_to_room(%L, array[%L]::uuid[])', :'call1', :'c'), 'encrypted call');
reset role;

\echo '== The key goes when the call ends'
select pg_temp.as_user('ck_alice'); select (public.end_call(:'call1')).status = 'ENDED';
select pg_temp.check('key deleted after the call', not exists (select 1 from public.call_media_keys where call_id = :'call1'));
select pg_temp.check('and nothing is returned for it', public.call_media_key(:'call1') ->> 'media_key' is null);

\echo '== Capability: an old build answers with answer_call, so the call stays unencrypted on both phones'
select (public.start_call(:'conv', 'AUDIO')).id as call2 \gset
select pg_temp.check('offer stored', (public.offer_call_key(:'call2', :'k2') ->> 'stored')::boolean);
select pg_temp.as_user('ck_bob'); select (public.answer_call(:'call2')).status = 'ANSWERED';
select pg_temp.as_user('ck_alice');
select pg_temp.check('caller gets no key after an old-build answer', public.call_media_key(:'call2') ->> 'media_key' is null);
select pg_temp.as_user('ck_bob');
select pg_temp.check('a later answer_call_e2ee never picks the key up', public.answer_call_e2ee(:'call2') ->> 'media_key' is null);
select pg_temp.as_user('ck_alice');
select pg_temp.check('an unencrypted call can still add people', (public.promote_call_to_room(:'call2', array[:'c']::uuid[])).id is not null);
select (public.end_call(:'call2')).status = 'ENDED';
select pg_temp.check('unused key deleted after the call', not exists (select 1 from public.call_media_keys where call_id = :'call2'));

\echo '== The switch turned off between offer and answer means no encryption'
select (public.start_call(:'conv', 'AUDIO')).id as call3 \gset
select pg_temp.check('offer stored', (public.offer_call_key(:'call3', :'k1') ->> 'stored')::boolean);
update public.settings set value = 0 where key = 'call_e2ee_on';
select pg_temp.as_user('ck_bob');
select pg_temp.check('answer gets no key once the switch is off', public.answer_call_e2ee(:'call3') ->> 'media_key' is null);
select (public.end_call(:'call3')).status = 'ENDED';
update public.settings set value = 1 where key = 'call_e2ee_on';

\echo '== 24 hours at the latest'
select pg_temp.as_user('ck_alice'); select (public.start_call(:'conv', 'AUDIO')).id as call4 \gset
select pg_temp.check('offer stored', (public.offer_call_key(:'call4', :'k1') ->> 'stored')::boolean);
select pg_temp.as_user('ck_bob');
select pg_temp.check('answer returns the key', public.answer_call_e2ee(:'call4') ->> 'media_key' = :'k1');
update public.call_media_keys set expires_at = now() - interval '1 second' where call_id = :'call4';
select pg_temp.check('an expired key is never returned', public.call_media_key(:'call4') ->> 'media_key' is null);
set role authenticated;
select pg_temp.check('an expired key row is hidden', (select count(*) from public.call_media_keys where call_id = :'call4') = 0);
reset role;
select pg_temp.check('purge deletes something', public.purge_call_media_keys() >= 1);
select pg_temp.check('the expired key is gone', not exists (select 1 from public.call_media_keys where call_id = :'call4'));
select (public.end_call(:'call4')).status = 'ENDED';

\echo '== Deleting an account deletes its call keys'
select pg_temp.as_user('ck_alice'); select (public.start_call(:'conv', 'AUDIO')).id as call5 \gset
select pg_temp.check('offer stored', (public.offer_call_key(:'call5', :'k2') ->> 'stored')::boolean);
select pg_temp.as_user('ck_bob'); select public.delete_my_account();
select pg_temp.check('key gone after the callee deletes the account', not exists (select 1 from public.call_media_keys where call_id = :'call5'));

\echo '== Grants'
select pg_temp.check('anon cannot ask for keys', not has_function_privilege('anon', 'public.call_media_key(uuid)', 'execute'));
select pg_temp.check('signed-in users cannot run the purge', not has_function_privilege('authenticated', 'public.purge_call_media_keys()', 'execute'));
select pg_temp.check('keys are not sent over Realtime', not exists (select 1 from pg_publication_tables where tablename = 'call_media_keys'));
