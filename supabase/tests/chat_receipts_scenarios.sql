\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- schema.sql "Receipts": sent, delivered (mark_chats_delivered), read (mark_read), read receipts switched off, message info for groups,
-- and nobody outside a chat learns anything about it.
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.conv() returns uuid language sql as $$ select current_setting('t.conv')::uuid $$;
create or replace function pg_temp.grp() returns uuid language sql as $$ select current_setting('t.grp')::uuid $$;
create or replace function pg_temp.last_msg() returns timestamptz language sql as $$ select current_setting('t.msg_at')::timestamptz $$;

set role authenticated;
select pg_temp.as_user('rx_asha'); select (public.ensure_profile('Asha', '9000000801')).id is not null;
select pg_temp.as_user('rx_bilal'); select (public.ensure_profile('Bilal', '9000000802')).id is not null;
select pg_temp.as_user('rx_chitra'); select (public.ensure_profile('Chitra', '9000000803')).id is not null;
select pg_temp.as_user('rx_outsider'); select (public.ensure_profile('Outsider', '9000000804')).id is not null;
select pg_temp.as_user('rx_asha'); select request_sync(pg_temp.pid('rx_bilal')) is not null; select request_sync(pg_temp.pid('rx_chitra')) is not null;
select pg_temp.as_user('rx_bilal'); select request_sync(pg_temp.pid('rx_asha')) is not null;
select pg_temp.as_user('rx_chitra'); select request_sync(pg_temp.pid('rx_asha')) is not null;

\echo '== 1. Direct chat: sent, then delivered, then read'
select pg_temp.as_user('rx_asha');
select set_config('t.conv', start_direct(pg_temp.pid('rx_bilal'))::text, false) is not null;
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv(), me(), 'Are you open today?');
select set_config('t.msg_at', (select max(created_at)::text from messages where conversation_id = pg_temp.conv() and sender_id = me()), false) is not null;
select pg_temp.check('sent, not yet delivered', (select delivered_up_to < pg_temp.last_msg() from chat_receipts(pg_temp.conv())));
select pg_temp.check('not seen yet', (select seen_up_to is null or seen_up_to < pg_temp.last_msg() from chat_receipts(pg_temp.conv())));
select pg_temp.check('the sender''s own row counts the message as delivered and read', (select last_delivered_at >= pg_temp.last_msg() and last_read_at >= pg_temp.last_msg() from conversation_members where conversation_id = pg_temp.conv() and profile_id = me()));
select pg_temp.as_user('rx_bilal'); select mark_chats_delivered();
select pg_temp.as_user('rx_asha');
select pg_temp.check('delivered once Bilal''s phone fetched it', (select delivered_up_to >= pg_temp.last_msg() from chat_receipts(pg_temp.conv())));
select pg_temp.check('delivered is not read', (select seen_up_to is null or seen_up_to < pg_temp.last_msg() from chat_receipts(pg_temp.conv())));
select pg_temp.as_user('rx_bilal'); select mark_read(pg_temp.conv());
select pg_temp.as_user('rx_asha');
select pg_temp.check('read after Bilal opens the chat', (select seen_up_to >= pg_temp.last_msg() from chat_receipts(pg_temp.conv())));
select pg_temp.check('message info: Bilal delivered and read', (select bool_and(delivered and read) and count(*) = 1 from message_receipts((select id from messages where conversation_id = pg_temp.conv() order by created_at desc limit 1))));

\echo '== 2. Reading delivers too; mark_chats_delivered only moves forward and only for my chats'
select pg_temp.as_user('rx_asha');
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv(), me(), 'See you at 6');
select set_config('t.msg_at', (select max(created_at)::text from messages where conversation_id = pg_temp.conv() and sender_id = me()), false) is not null;
select pg_temp.as_user('rx_bilal'); select mark_read(pg_temp.conv());
select pg_temp.as_user('rx_asha');
select pg_temp.check('mark_read alone gives both ticks', (select delivered_up_to >= pg_temp.last_msg() and seen_up_to >= pg_temp.last_msg() from chat_receipts(pg_temp.conv())));
select pg_temp.as_user('rx_outsider'); select mark_chats_delivered();
select pg_temp.check('an outsider gets no receipts for a chat they are not in', (select count(*) = 0 from chat_receipts(pg_temp.conv())));
select pg_temp.check('an outsider gets no message info', (select count(*) = 0 from message_receipts((select id from messages where conversation_id = pg_temp.conv() limit 1))));

\echo '== 3. Read receipts off: delivered still shows, read does not'
select pg_temp.as_user('rx_bilal');
insert into user_settings (profile_id, read_receipts) values (me(), false) on conflict (profile_id) do update set read_receipts = false;
select pg_temp.as_user('rx_asha');
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv(), me(), 'Bring the menu');
select set_config('t.msg_at', (select max(created_at)::text from messages where conversation_id = pg_temp.conv() and sender_id = me()), false) is not null;
select pg_temp.as_user('rx_bilal'); select mark_read(pg_temp.conv());
select pg_temp.as_user('rx_asha');
select pg_temp.check('delivered shows with receipts off', (select delivered_up_to >= pg_temp.last_msg() from chat_receipts(pg_temp.conv())));
select pg_temp.check('read stays hidden', (select seen_up_to is null from chat_receipts(pg_temp.conv())));
select pg_temp.check('message info hides read for Bilal', (select read is null and delivered from message_receipts((select id from messages where conversation_id = pg_temp.conv() order by created_at desc limit 1))));
select pg_temp.as_user('rx_bilal');
select pg_temp.check('only the sender gets message info', (select count(*) = 0 from message_receipts((select id from messages where conversation_id = pg_temp.conv() order by created_at desc limit 1))));
update user_settings set read_receipts = true where profile_id = me();

\echo '== 4. Group: delivered and read follow the slowest member; message info lists each member'
select pg_temp.as_user('rx_asha');
select set_config('t.grp', create_group('Plans', array[pg_temp.pid('rx_bilal'), pg_temp.pid('rx_chitra')])::text, false) is not null;
insert into messages (conversation_id, sender_id, body) values (pg_temp.grp(), me(), 'Dinner on Friday?');
select set_config('t.msg_at', (select max(created_at)::text from messages where conversation_id = pg_temp.grp() and sender_id = me()), false) is not null;
select pg_temp.as_user('rx_bilal'); select mark_read(pg_temp.grp());
select pg_temp.as_user('rx_asha');
select pg_temp.check('not delivered to everyone while Chitra has not fetched it', (select delivered_up_to < pg_temp.last_msg() from chat_receipts(pg_temp.grp())));
select pg_temp.check('message info: Bilal read, Chitra waiting', (select string_agg(case when read then 'read' when delivered then 'delivered' else 'sent' end, ',' order by profile_id = pg_temp.pid('rx_bilal') desc) = 'read,sent'
  from message_receipts((select id from messages where conversation_id = pg_temp.grp() order by created_at desc limit 1))));
select pg_temp.as_user('rx_chitra'); select mark_chats_delivered();
select pg_temp.as_user('rx_asha');
select pg_temp.check('delivered to everyone once Chitra fetched it', (select delivered_up_to >= pg_temp.last_msg() from chat_receipts(pg_temp.grp())));
select pg_temp.check('read by everyone is still no', (select seen_up_to < pg_temp.last_msg() from chat_receipts(pg_temp.grp())));
select pg_temp.as_user('rx_chitra'); select mark_read(pg_temp.grp());
select pg_temp.as_user('rx_asha');
select pg_temp.check('read by everyone once Chitra opens it', (select seen_up_to >= pg_temp.last_msg() from chat_receipts(pg_temp.grp())));

\echo '== 5. A member may move only their own delivered time'
select pg_temp.as_user('rx_chitra');
update conversation_members set last_delivered_at = now() where conversation_id = pg_temp.grp() and profile_id = me();
select pg_temp.check('a member may set their own delivered time', (select last_delivered_at >= pg_temp.last_msg() from conversation_members where conversation_id = pg_temp.grp() and profile_id = me()));
reset role;
