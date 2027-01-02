-- nudity_flags.sql: nudity reports from recipients and chat media bans. Every line prints ok or FAIL.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql security definer as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.conv(t text) returns uuid language sql security definer as $$ select id from public.conversations where title = t $$;
-- A photo (or another file) from the signed-in person into a chat; returns the message id.
create or replace function pg_temp.send_file(c uuid, label text, mime text default 'image/jpeg', ext text default 'jpg') returns uuid language sql as $$
  insert into public.messages (conversation_id, sender_id, body, attachment)
  values (c, public.me(), label, jsonb_build_object('path', c::text || '/' || md5(label) || '.' || ext, 'name', label || '.' || ext, 'mime', mime, 'size', 1000))
  returning id $$;
create or replace function pg_temp.msg(label text) returns uuid language sql security definer as $$ select id from public.messages where body = label $$;
create or replace function pg_temp.bans(u text) returns int language sql security definer as $$ select count(*)::int from public.chat_media_bans where profile_id = pg_temp.pid(u) $$;
create or replace function pg_temp.active_days(u text) returns int language sql security definer as $$
  select days from public.chat_media_bans where profile_id = pg_temp.pid(u) and lifted_at is null and ends_at > now() order by ends_at desc limit 1 $$;
create or replace function pg_temp.counted(u text) returns int language sql security definer as $$ select count(*)::int from public.nudity_reports where sender_id = pg_temp.pid(u) and counts $$;
create or replace function pg_temp.why(reporter text, label text) returns text language sql security definer as $$
  select coalesce(why_not, 'COUNTS') from public.nudity_reports where reporter_id = pg_temp.pid(reporter) and message_id = pg_temp.msg(label) $$;
-- Time travel for the suite: move a person's reports and ban end into the past.
create or replace function pg_temp.age_reports(u text, d int) returns void language sql security definer as $$
  update public.nudity_reports set created_at = created_at - make_interval(days => d) where sender_id = pg_temp.pid(u) $$;
create or replace function pg_temp.end_ban(u text) returns void language sql security definer as $$
  update public.chat_media_bans set ends_at = now() - interval '1 minute', starts_at = least(starts_at, now() - interval '2 minutes')
   where profile_id = pg_temp.pid(u) and lifted_at is null and ends_at > now() $$;

insert into settings (key, value) values ('pilot_skip_checks', 1) on conflict (key) do update set value = 1;

set role authenticated;
select pg_temp.as_user('ns'); select (ensure_profile('Sid Sender', '9000003101')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('n1'); select (ensure_profile('Neha One', '9000003102')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('n2'); select (ensure_profile('Nadia Two', '9000003103')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('n3'); select (ensure_profile('Nora Three', '9000003104')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('n4'); select (ensure_profile('Nila Four', '9000003105')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('n5'); select (ensure_profile('Nina Five', '9000003106')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('n6'); select (ensure_profile('Neel Six', '9000003107')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('nx'); select (ensure_profile('Xavi Outsider', '9000003108')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('nstaff'); select (ensure_profile('Bucks Staff', '9000003109')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('nshop'); select (ensure_profile('Shop Owner', '9000003110')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
reset role;
select set_config('request.jwt.claims', '', false);
insert into staff (profile_id) values (pg_temp.pid('nstaff')) on conflict do nothing;
insert into conversations (kind, title, created_by) values ('GROUP', 'Nudity group', pg_temp.pid('ns')), ('DIRECT', 'Nudity direct', pg_temp.pid('ns'));
insert into conversation_members (conversation_id, profile_id)
  select pg_temp.conv('Nudity group'), pg_temp.pid(u) from unnest(array['ns', 'n1', 'n2', 'n3', 'n4', 'n5', 'n6']) u
  union all select pg_temp.conv('Nudity direct'), pg_temp.pid(u) from unnest(array['ns', 'n1']) u;
insert into listings (kind, owner_id, title, category, area, location, status) values ('BUSINESS', pg_temp.pid('nshop'), 'Nudity Test Shop', 'Shop', 'Ponnampet', geo(12.14, 75.94), 'LIVE');
insert into conversations (kind, title, listing_id, created_by) values ('LISTING', 'Nudity shop chat', (select id from listings where title = 'Nudity Test Shop'), pg_temp.pid('ns'));
insert into conversation_members (conversation_id, profile_id) values (pg_temp.conv('Nudity shop chat'), pg_temp.pid('ns')), (pg_temp.conv('Nudity shop chat'), pg_temp.pid('nshop'));
set role authenticated;

\echo '== switch off: no reports, no bans'
select pg_temp.as_user('ns'); select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo off') is not null;
select pg_temp.as_user('n1');
select 'report while off -> ' || pg_temp.expect_fail(format('select report_nudity(%L)', pg_temp.msg('photo off')), 'not switched on');
select pg_temp.check('my_chat_media_ban is null while off', my_chat_media_ban() is null);
reset role; update settings set value = 1 where key = 'nudity_flags_on'; set role authenticated;

\echo '== who can report'
select pg_temp.as_user('ns');
select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo a') is not null;
select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo b') is not null;
select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo c') is not null;
select pg_temp.send_file(pg_temp.conv('Nudity group'), 'doc d', 'application/pdf', 'pdf') is not null;
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv('Nudity group'), me(), 'text only e');
select 'the sender reporting themselves -> ' || pg_temp.expect_fail(format('select report_nudity(%L)', pg_temp.msg('photo a')), 'yourself');
select pg_temp.as_user('nx');
select 'a non-member -> ' || pg_temp.expect_fail(format('select report_nudity(%L)', pg_temp.msg('photo a')), 'can''t see it');
select pg_temp.as_user('n1');
select 'a text message -> ' || pg_temp.expect_fail(format('select report_nudity(%L)', pg_temp.msg('text only e')), 'photos and videos');
select 'a pdf -> ' || pg_temp.expect_fail(format('select report_nudity(%L)', pg_temp.msg('doc d')), 'photos and videos');
select 'a path from another chat -> ' || pg_temp.expect_fail(format('select report_nudity(%L, %L)', pg_temp.msg('photo a'), pg_temp.conv('Nudity direct')::text || '/x.jpg'), 'not from this chat');
select pg_temp.check('no counting reports yet', pg_temp.counted('ns') = 0);

\echo '== the same reporter three times does not ban'
select pg_temp.as_user('n1');
select report_nudity(pg_temp.msg('photo a'), pg_temp.conv('Nudity group')::text || '/' || md5('photo a') || '.jpg');
select report_nudity(pg_temp.msg('photo a'));
select report_nudity(pg_temp.msg('photo b'));
select report_nudity(pg_temp.msg('photo c'));
select pg_temp.check('one counting report from one reporter', pg_temp.counted('ns') = 1);
select pg_temp.check('the second message by the same reporter does not count (90 days)', pg_temp.why('n1', 'photo b') = 'SAME_SENDER_90D');
select pg_temp.check('no ban from one reporter', pg_temp.bans('ns') = 0);
select pg_temp.check('the staff queue has a NUDITY report with the phone''s path and no body',
  exists (select 1 from reports where reporter_id = me() and target_id = pg_temp.msg('photo a') and reason = 'NUDITY' and snapshot like '%[media: %' and snapshot not like '%photo a%'));

\echo '== three different reporters: 7 days'
select pg_temp.as_user('n2'); select report_nudity(pg_temp.msg('photo a'));
select pg_temp.check('two reporters, still no ban', pg_temp.bans('ns') = 0);
select pg_temp.as_user('n3'); select report_nudity(pg_temp.msg('photo b'));
select pg_temp.check('three different reporters start a 7-day ban', pg_temp.active_days('ns') = 7);
reset role;
select pg_temp.check('a CHAT_MEDIA_BAN notice reached the sender', exists (select 1 from notifications where profile_id = pg_temp.pid('ns') and kind = 'CHAT_MEDIA_BAN'));
select pg_temp.check('the notice never names a reporter', not exists (select 1 from notifications where profile_id = pg_temp.pid('ns') and kind = 'CHAT_MEDIA_BAN'
  and (body ilike '%Neha%' or body ilike '%Nadia%' or body ilike '%Nora%' or title ilike '%Neha%' or title ilike '%Nadia%' or title ilike '%Nora%')));
set role authenticated;

\echo '== during the ban'
select pg_temp.as_user('ns');
select pg_temp.check('my_chat_media_ban shows the end date', my_chat_media_ban() > now() + interval '6 days');
select 'a photo in the group -> ' || pg_temp.expect_fail(format('select pg_temp.send_file(%L, ''banned photo'')', pg_temp.conv('Nudity group')), 'can''t send photos or videos in chats until');
select 'a video in the direct chat -> ' || pg_temp.expect_fail(format('select pg_temp.send_file(%L, ''banned video'', ''video/mp4'', ''mp4'')', pg_temp.conv('Nudity direct')), 'until');
select 'a pdf in the direct chat -> ' || pg_temp.expect_fail(format('select pg_temp.send_file(%L, ''banned pdf'', ''application/pdf'', ''pdf'')', pg_temp.conv('Nudity direct')), 'until');
do $$ declare d text; begin
  perform pg_temp.send_file(pg_temp.conv('Nudity group'), 'banned detail');
  raise notice 'FAIL no error';
exception when others then get stacked diagnostics d = pg_exception_detail; if d <> 'MEDIA_BANNED' then raise exception 'wrong detail %', d; end if; end $$;
select 'ok the refusal carries detail MEDIA_BANNED';
select 'swapping a photo into an old text -> ' || pg_temp.expect_fail(format('update messages set attachment = %L where id = %L',
  jsonb_build_object('path', pg_temp.conv('Nudity group')::text || '/swap.jpg', 'name', 'swap.jpg', 'mime', 'image/jpeg', 'size', 10), pg_temp.msg('text only e')), 'until');
insert into messages (conversation_id, sender_id, body) values (pg_temp.conv('Nudity group'), me(), 'text during ban');
select pg_temp.check('text still sends', pg_temp.msg('text during ban') is not null);
select pg_temp.check('a voice note still sends', pg_temp.send_file(pg_temp.conv('Nudity direct'), 'voice during ban', 'audio/mp4', 'm4a') is not null);
select pg_temp.check('a photo in a shop (LISTING) chat still sends', pg_temp.send_file(pg_temp.conv('Nudity shop chat'), 'shop photo during ban') is not null);
select 'an upload into the group folder -> ' || pg_temp.expect_fail(format('insert into storage.objects (bucket_id, name, owner) values (''chat'', %L, ''ns'')',
  pg_temp.conv('Nudity group')::text || '/up.jpg'), 'row-level security');
insert into storage.objects (bucket_id, name, owner) values ('chat', pg_temp.conv('Nudity group')::text || '/voice.m4a', 'ns');
insert into storage.objects (bucket_id, name, owner) values ('chat', pg_temp.conv('Nudity shop chat')::text || '/shop.jpg', 'ns');
select pg_temp.check('voice note and shop-chat uploads still work', (select count(*) from storage.objects where name like '%/voice.m4a' or name like '%/shop.jpg') = 2);
select pg_temp.as_user('n1');
select pg_temp.check('others can still send photos', pg_temp.send_file(pg_temp.conv('Nudity group'), 'n1 photo') is not null);
select pg_temp.as_user('n4'); select report_nudity(pg_temp.msg('photo c'));
select pg_temp.check('a report during a ban is kept but does not count', pg_temp.why('n4', 'photo c') = 'DURING_BAN');

\echo '== RLS: bans are the banned person''s, reports are nobody''s'
select pg_temp.as_user('ns');
select pg_temp.check('the sender sees their own ban', (select count(*) from chat_media_bans) = 1);
select 'the sender reads nudity_reports -> ' || pg_temp.expect_fail('select count(*) from nudity_reports', 'permission denied');
select 'the sender reads the media log -> ' || pg_temp.expect_fail('select count(*) from chat_media_log', 'permission denied');
select pg_temp.check('the sender sees no report filed about them', (select count(*) from reports) = 0);
select 'the sender lifts their own ban -> ' || pg_temp.expect_fail(format('select lift_chat_media_ban(%L)', pg_temp.pid('ns')), 'staff only');
select 'the sender edits their ban -> ' || pg_temp.expect_fail('update chat_media_bans set ends_at = now()', 'permission denied');
select pg_temp.as_user('n1');
select pg_temp.check('another person sees no ban', (select count(*) from chat_media_bans) = 0);
select pg_temp.check('another person gets null from my_chat_media_ban', my_chat_media_ban() is null);
select 'a reporter reads nudity_reports -> ' || pg_temp.expect_fail('select count(*) from nudity_reports', 'permission denied');
select pg_temp.check('a reporter sees only their own reports', (select count(*) from reports where reporter_id <> me()) = 0);

\echo '== after the 7 days: 365 days, counting only reports after the ban ended'
reset role; select pg_temp.end_ban('ns'); set role authenticated;
select pg_temp.as_user('ns');
select pg_temp.check('the ban is over: photos send again', pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo f') is not null);
select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo g') is not null;
reset role; update nudity_reports set created_at = now() - interval '10 days' where sender_id = pg_temp.pid('ns'); set role authenticated;
-- n1, n2 and n3 already counted within 90 days; n4, n5 and n6 are new voices.
select pg_temp.as_user('n4'); select report_nudity(pg_temp.msg('photo f'));
select pg_temp.as_user('n5'); select report_nudity(pg_temp.msg('photo f'));
select pg_temp.check('two new reporters after the ban: no ban yet', pg_temp.active_days('ns') is null);
select pg_temp.as_user('n6'); select report_nudity(pg_temp.msg('photo g'));
select pg_temp.check('three after the first ban ended: 365 days', pg_temp.active_days('ns') = 365);
reset role; select pg_temp.end_ban('ns');
update chat_media_bans set ends_at = now() - interval '200 days', starts_at = now() - interval '565 days' where profile_id = pg_temp.pid('ns');
update nudity_reports set created_at = now() - interval '190 days' where sender_id = pg_temp.pid('ns'); set role authenticated;

\echo '== the 90-day window'
select pg_temp.as_user('ns');
select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo h') is not null;
select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo i') is not null;
select pg_temp.as_user('n1'); select report_nudity(pg_temp.msg('photo h'));
select pg_temp.as_user('n2'); select report_nudity(pg_temp.msg('photo h'));
reset role; update nudity_reports set created_at = now() - interval '91 days' where message_id = pg_temp.msg('photo h'); set role authenticated;
select pg_temp.as_user('n3'); select report_nudity(pg_temp.msg('photo i'));
select pg_temp.check('reports older than 90 days don''t add up', pg_temp.active_days('ns') is null);
select pg_temp.check('the old reporters count again after 90 days', pg_temp.why('n3', 'photo i') = 'COUNTS');
select pg_temp.as_user('n4'); select report_nudity(pg_temp.msg('photo i'));
select pg_temp.as_user('n5'); select report_nudity(pg_temp.msg('photo i'));
select pg_temp.check('a later ban is 365 days too', pg_temp.active_days('ns') = 365);

\echo '== staff lift'
select pg_temp.as_user('n1');
select 'a member lifts a ban -> ' || pg_temp.expect_fail(format('select lift_chat_media_ban(%L)', pg_temp.pid('ns')), 'staff only');
select pg_temp.as_user('nstaff');
select pg_temp.check('staff lift the ban', lift_chat_media_ban(pg_temp.pid('ns'), 'appeal accepted') = 1);
select pg_temp.as_user('ns');
select pg_temp.check('photos send again after the lift', pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo after lift') is not null);
select pg_temp.check('my_chat_media_ban is null after the lift', my_chat_media_ban() is null);
select pg_temp.as_user('n6'); select report_nudity(pg_temp.msg('photo after lift'));
select pg_temp.check('reports before the lift don''t count again', pg_temp.active_days('ns') is null);

\echo '== blocks'
reset role; update nudity_reports set created_at = now() - interval '200 days' where sender_id = pg_temp.pid('ns'); set role authenticated;
select pg_temp.as_user('ns');
select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo j') is not null;
insert into blocks (blocker_id, blocked_id) values (me(), pg_temp.pid('n2'));
select pg_temp.as_user('n2'); select report_nudity(pg_temp.msg('photo j'));
select pg_temp.check('the sender blocked the reporter: does not count', pg_temp.why('n2', 'photo j') = 'SENDER_BLOCKED_REPORTER');
select pg_temp.as_user('n3'); insert into blocks (blocker_id, blocked_id) values (me(), pg_temp.pid('ns')); select report_nudity(pg_temp.msg('photo j'));
select pg_temp.check('the reporter blocked the sender right after: counts', pg_temp.why('n3', 'photo j') = 'COUNTS');
reset role; update messages set created_at = now() - interval '5 days' where id = pg_temp.msg('photo j');
set role authenticated;
select pg_temp.as_user('n4'); insert into blocks (blocker_id, blocked_id) values (me(), pg_temp.pid('ns')); select report_nudity(pg_temp.msg('photo j'));
select pg_temp.check('the reporter blocked days after the photo: does not count', pg_temp.why('n4', 'photo j') = 'LATE_BLOCK');

\echo '== a deleted message can still be reported (the media log)'
select pg_temp.as_user('ns');
select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo k') as k_id \gset
update messages set deleted_at = now() where id = :'k_id';
select pg_temp.as_user('n5'); select report_nudity(:'k_id');
reset role;
select pg_temp.check('a deleted photo''s report counts', exists (select 1 from nudity_reports where message_id = :'k_id' and counts));
set role authenticated;

\echo '== shop chats: no nudity reports, no bans'
select pg_temp.as_user('nshop');
select 'Report nudity in a shop chat -> ' || pg_temp.expect_fail(format('select report_nudity(%L)', pg_temp.msg('shop photo during ban')), 'shop chats');

\echo '== rate limit'
reset role; update settings set value = 1 where key = 'rate_limits_on'; update settings set value = 1 where key = 'rate_nudity_reports_per_hour'; set role authenticated;
select pg_temp.as_user('ns'); select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo l') is not null; select pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo m') is not null;
select pg_temp.as_user('n6'); select report_nudity(pg_temp.msg('photo l'));
select 'a second nudity report within the hour -> ' || pg_temp.expect_fail(format('select report_nudity(%L)', pg_temp.msg('photo m')), 'slow down');
reset role; update settings set value = 0 where key = 'rate_limits_on'; set role authenticated;

\echo '== switch off again: nothing enforced'
reset role;
insert into chat_media_bans (profile_id, ends_at, days) values (pg_temp.pid('ns'), now() + interval '7 days', 7);
update settings set value = 0 where key = 'nudity_flags_on';
set role authenticated;
select pg_temp.as_user('ns');
select pg_temp.check('with the switch off a banned person can send photos', pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo switch off') is not null);
select pg_temp.check('my_chat_media_ban is null while off', my_chat_media_ban() is null);
reset role; delete from settings where key = 'nudity_flags_on'; set role authenticated;
select pg_temp.check('a missing switch row is off', pg_temp.send_file(pg_temp.conv('Nudity group'), 'photo no row') is not null);
reset role; insert into settings (key, value) values ('nudity_flags_on', 1); set role authenticated;

\echo '== delete_my_account'
reset role; create temp table gone as select pg_temp.pid('ns') as sender, pg_temp.pid('n5') as reporter; grant select on gone to authenticated; set role authenticated;
select pg_temp.as_user('n5'); select delete_my_account();
select pg_temp.as_user('ns'); select delete_my_account();
reset role;
select pg_temp.check('the reporter''s nudity reports are gone', not exists (select 1 from nudity_reports where reporter_id = (select reporter from gone)));
select pg_temp.check('the sender''s bans and media log are gone', not exists (select 1 from chat_media_bans where profile_id = (select sender from gone))
  and not exists (select 1 from chat_media_log where sender_id = (select sender from gone)));
