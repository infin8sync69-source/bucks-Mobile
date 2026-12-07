\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- Scenarios for migrations/reports.sql: filing reports, what the reporter stops seeing, holds after several people report, the staff
-- queue and its decisions (dismiss, take down, ban), what everyone is told, and retention. Every printed line starts with "ok" or "FAIL".
-- Run in a throw-away copy of a database built with apply_all.sh (supabase/tests/run_all.sh does).
--
-- ann is the author of everything reported; bob, cy, dee and eve report; stf is Bucks staff.

create or replace function pg_temp.as_user(u text) returns setof text language plpgsql as $$ begin perform set_config('request.jwt.claims', json_build_object('sub', u)::text, false); return; end $$;
create or replace function pg_temp.check(ok boolean, what text) returns text language sql as $$ select case when coalesce(ok, false) then 'ok, ' || what else 'FAIL ' || what end $$;
create or replace function pg_temp.eq(actual text, want text, what text) returns text language sql as $$
  select case when actual is not distinct from want then 'ok, ' || what else 'FAIL ' || what || ' (got: ' || left(coalesce(actual, '<null>'), 90) || ', want: ' || left(coalesce(want, '<null>'), 90) || ')' end $$;
create or replace function pg_temp.blocked(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'no error';
exception when others then return case when sqlerrm ilike '%' || want || '%' then 'refused' else 'other error: ' || sqlerrm end; end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql security definer as $$ select id from public.profiles where auth_uid = u $$;
-- Reads as the superuser: the tables are closed to the app.
create or replace function pg_temp.sq(sql text) returns text language plpgsql security definer as $$ declare r text; begin execute sql into r; return coalesce(r, '<null>'); exception when others then return 'ERR: ' || sqlerrm; end $$;
create or replace function pg_temp.mkuser(p_u text) returns uuid language plpgsql security definer as $$
declare pr uuid;
begin
  insert into public.profiles (auth_uid, name) values (p_u, initcap(p_u)) returning id into pr;
  insert into public.profile_private (profile_id, phone) values (pr, '97' || lpad((abs(hashtext(p_u)) % 100000000)::text, 8, '0'));
  return pr;
end $$;
create or replace function pg_temp.notes(u text, t text) returns text language sql security definer as $$
  select count(*)::text from public.notifications where profile_id = pg_temp.pid(u) and kind = 'REPORT' and title = t $$;

-- ---------- fixtures (as the superuser) ----------
select count(pg_temp.mkuser(u)) = 6 as fixture from unnest(array['ann', 'bob', 'cy', 'dee', 'eve', 'stf']) u \gset
insert into public.staff (profile_id) values (pg_temp.pid('stf'));
insert into public.syncs (requester_id, addressee_id, status) values (pg_temp.pid('ann'), pg_temp.pid('bob'), 'ACCEPTED');
insert into public.listings (kind, owner_id, title, category, area, location) values ('BUSINESS', pg_temp.pid('ann'), 'Ann Stores', 'Grocery', 'Jayanagar', public.geo(12.925, 77.593));
update public.listings set status = 'LIVE', online = true where title = 'Ann Stores';
select id as shop from public.listings where title = 'Ann Stores' \gset
insert into public.listings (kind, owner_id, title, category, area, location) values ('BUSINESS', pg_temp.pid('ann'), 'Ann Second', 'Grocery', 'Jayanagar', public.geo(12.925, 77.593));
update public.listings set status = 'LIVE', online = true where title = 'Ann Second';
select id as shop2 from public.listings where title = 'Ann Second' \gset
insert into public.posts (author_id, body, visibility, media) values (pg_temp.pid('ann'), 'buy my followers', 'PUBLIC', '[{"path": "x/p1.jpg", "mime": "image/jpeg"}]') returning id as post \gset
insert into public.posts (author_id, body, visibility) values (pg_temp.pid('ann'), 'second post', 'PUBLIC') returning id as post2 \gset
insert into public.post_comments (post_id, author_id, body) values (:'post2', pg_temp.pid('ann'), 'a nasty comment') returning id as cmt \gset
insert into public.moments (author_id, media_path, audience) values (pg_temp.pid('ann'), 'x/m1.jpg', 'SYNCED') returning id as mom \gset
insert into public.reviews (listing_id, author_id, vote, comment) values (:'shop', pg_temp.pid('bob'), 1, 'fake praise') returning id as rev \gset
update public.listings set trust_up = 1 where id = :'shop';
insert into public.jobs (listing_id, title, description, pay, created_by) values (:'shop', 'Helper', 'Evenings', '10000', pg_temp.pid('ann')) returning id as job \gset
insert into public.conversations (kind, direct_key, created_by) values ('DIRECT', pg_temp.pid('ann')::text || ':' || pg_temp.pid('bob')::text, pg_temp.pid('ann')) returning id as conv \gset
insert into public.conversation_members (conversation_id, profile_id) values (:'conv', pg_temp.pid('ann')), (:'conv', pg_temp.pid('bob'));
insert into public.messages (conversation_id, sender_id, body, attachment) values (:'conv', pg_temp.pid('ann'), 'pay me first', '{"path": "c/a.pdf", "name": "a.pdf", "mime": "application/pdf", "size": 10}') returning id as msg \gset

set role authenticated;

-- ---------- what can be reported, by whom ----------
select pg_temp.as_user('nobody');
select pg_temp.eq(pg_temp.blocked(format($$select report('POST', %L, 'SPAM')$$, :'post'), 'not signed in'), 'refused', 'signed out: cannot report');
select pg_temp.as_user('bob');
select pg_temp.eq(pg_temp.blocked(format($$select report('THING', %L, 'SPAM')$$, :'post'), 'cannot be reported'), 'refused', 'an unknown type is refused');
select pg_temp.eq(pg_temp.blocked(format($$select report('POST', %L, 'MEH')$$, :'post'), 'choose a reason'), 'refused', 'an unknown reason is refused');
select pg_temp.eq(pg_temp.blocked(format($$select report('POST', %L, 'OTHER', '  ')$$, :'post'), 'tell us'), 'refused', 'OTHER needs a note');
select pg_temp.eq(pg_temp.blocked(format($$select report('POST', %L, 'SPAM')$$, gen_random_uuid()), 'no longer on Bucks'), 'refused', 'a post that does not exist cannot be reported');
select pg_temp.as_user('ann');
select pg_temp.eq(pg_temp.blocked(format($$select report('POST', %L, 'SPAM')$$, :'post'), 'your own post'), 'refused', 'nobody reports their own post');
select pg_temp.eq(pg_temp.blocked(format($$select report('LISTING', %L, 'SCAM')$$, :'shop'), 'your own listing'), 'refused', 'nobody reports their own listing');
select pg_temp.eq(pg_temp.blocked(format($$select report('JOB', %L, 'SCAM')$$, :'job'), 'own listing'), 'refused', 'nobody reports their own listing''s job');
select pg_temp.as_user('eve');
select pg_temp.eq(pg_temp.blocked(format($$select report('MESSAGE', %L, 'SCAM')$$, :'msg'), 'no longer on Bucks'), 'refused', 'a message in a chat I am not in cannot be reported');
select pg_temp.eq(pg_temp.blocked(format($$select report('MOMENT', %L, 'SPAM')$$, :'mom'), 'no longer on Bucks'), 'refused', 'a Moment I cannot see cannot be reported');

-- ---------- filing: the reporter stops seeing it ----------
select pg_temp.as_user('bob');
select report('POST', :'post', 'SPAM', 'selling fake followers') as r1 \gset
select pg_temp.eq((select count(*)::text from posts where id = :'post'), '0', 'the reporter no longer sees the post they reported');
select pg_temp.as_user('cy');
select pg_temp.eq((select count(*)::text from posts where id = :'post'), '1', 'others still see it');
select pg_temp.as_user('bob');
select report('POST', :'post', 'SCAM') as r1again \gset
select pg_temp.eq(:'r1again', :'r1', 'reporting the same post again returns the same report');
select pg_temp.eq(pg_temp.sq(format($$select reason || '|' || note from reports where id = %L$$, :'r1')), 'SCAM|selling fake followers', 'and takes the new reason, keeping the note');
select pg_temp.eq(pg_temp.notes('bob', 'We got your report'), '1', 'the reporter is told their report arrived');
select pg_temp.eq(pg_temp.sq(format($$select media::text from reports where id = %L$$, :'r1')), '{posts/x/p1.jpg}', 'the report keeps the paths of the post''s files');
select pg_temp.eq(pg_temp.sq(format($$select snapshot->>'body' from reports where id = %L$$, :'r1')), 'buy my followers', 'and a copy of the text');
select pg_temp.eq(pg_temp.blocked($$select count(*) from reports$$, 'permission denied'), 'refused', 'the reports table is closed to the app');
select pg_temp.eq((select count(*)::text from my_reports()), '1', 'my_reports lists my report');
select pg_temp.eq((select summary from my_reports() limit 1), 'buy my followers', 'with what it was about');

select report('MOMENT', :'mom', 'SEXUAL') is not null as ok \gset
select pg_temp.eq((select count(*)::text from moments where id = :'mom'), '0', 'a reported Moment is gone for the reporter');
select report('MESSAGE', :'msg', 'SCAM') is not null as ok \gset
select pg_temp.eq(pg_temp.sq(format($$select media::text from reports where target_id = %L$$, :'msg')), '{chat/c/a.pdf}', 'a reported message keeps its attachment path');

-- ---------- holds: three different people hide a post until staff decide ----------
select pg_temp.as_user('dee');
select report('COMMENT', :'cmt', 'CHILD_SAFETY') is not null as ok \gset
select pg_temp.eq((select count(*)::text from post_comments where id = :'cmt'), '0', 'a reported comment is gone for the reporter');
select pg_temp.as_user('cy');
select pg_temp.eq((select count(*)::text from post_comments where id = :'cmt'), '1', 'others still see the comment');
select report('POST', :'post', 'SPAM') is not null as ok \gset
select pg_temp.eq(pg_temp.sq(format($$select count(*) from content_holds where target_id = %L$$, :'post')), '0', 'two reporters: no hold yet');
select pg_temp.as_user('dee');
select report('POST', :'post', 'SPAM') is not null as ok \gset
select pg_temp.eq(pg_temp.sq(format($$select count(*) from content_holds where target_id = %L$$, :'post')), '1', 'the third reporter puts the post on hold');
select pg_temp.eq(pg_temp.sq(format($$select action || ':' || reports from moderation_actions where target_id = %L$$, :'post')), 'HOLD:3', 'the hold is logged');
select pg_temp.as_user('eve');
select pg_temp.eq((select count(*)::text from posts where id = :'post'), '0', 'a post on hold is hidden from everyone else');
select pg_temp.as_user('ann');
select pg_temp.eq((select count(*)::text from posts where id = :'post'), '1', 'but not from its author');
-- profiles are never held by reports alone
select pg_temp.as_user('bob'); select report('PROFILE', pg_temp.pid('ann'), 'IMPERSONATION') is not null as ok \gset
select pg_temp.as_user('cy');  select report('PROFILE', pg_temp.pid('ann'), 'IMPERSONATION') is not null as ok \gset
select pg_temp.as_user('dee'); select report('PROFILE', pg_temp.pid('ann'), 'IMPERSONATION') is not null as ok \gset
select pg_temp.eq(pg_temp.sq(format($$select count(*) from content_holds where target_id = %L$$, pg_temp.pid('ann'))), '0', 'three reports do not hold a profile');
-- the review, the job and the listing
select pg_temp.as_user('cy');  select report('REVIEW', :'rev', 'SPAM') is not null as ok \gset
select pg_temp.as_user('eve'); select report('JOB', :'job', 'SCAM') is not null as ok \gset
select pg_temp.as_user('eve'); select report('LISTING', :'shop2', 'SCAM') is not null as ok \gset
select pg_temp.as_user('bob');
select pg_temp.eq(pg_temp.blocked(format($$select report('REVIEW', %L, 'SPAM')$$, :'rev'), 'your own review'), 'refused', 'nobody reports their own review');

-- ---------- rate limit ----------
reset role; update settings set value = 1 where key = 'reports_per_day'; set role authenticated;
select pg_temp.as_user('eve');
select pg_temp.eq(pg_temp.blocked(format($$select report('POST', %L, 'SPAM')$$, :'post2'), 'a lot of reports'), 'refused', 'past reports_per_day, a new report is refused');
select pg_temp.eq((select count(*)::text from my_reports() where target_id = :'job'), '1', 'but reporting what I already reported still answers');
reset role; update settings set value = 20 where key = 'reports_per_day'; set role authenticated;

-- ---------- the staff queue ----------
select pg_temp.as_user('bob');
select pg_temp.eq((select count(*)::text from reports_to_review()), '0', 'non-staff see an empty queue');
select pg_temp.eq(pg_temp.blocked(format($$select resolve_report('POST', %L, 'REMOVE')$$, :'post'), 'only Bucks staff'), 'refused', 'non-staff cannot decide');
select pg_temp.eq(pg_temp.blocked(format($$select staff_unban(%L)$$, pg_temp.pid('ann')), 'only Bucks staff'), 'refused', 'non-staff cannot lift a ban');
select pg_temp.as_user('stf');
select pg_temp.eq((select count(*)::text from reports_to_review()), '8', 'staff see one row per reported thing');
select pg_temp.eq((select target_type || ':' || priority from reports_to_review() limit 1), 'COMMENT:3', 'a child at risk comes first');
select pg_temp.eq((select target_type from reports_to_review() limit 1 offset 1), 'MOMENT', 'then sexual content');
select pg_temp.eq((select reports || ':' || held || ':' || array_to_string(notes, ',') from reports_to_review() where target_id = :'post'), '3:true:selling fake followers', 'with the count, the hold and the notes');
select pg_temp.eq((select author_name from reports_to_review() where target_id = :'rev'), 'Bob', 'and whose content it is');

-- ---------- decisions ----------
select pg_temp.eq(pg_temp.blocked(format($$select resolve_report('PROFILE', %L, 'REMOVE')$$, pg_temp.pid('ann')), 'dismissed or banned'), 'refused', 'a profile is not removed, it is banned or left');
select pg_temp.eq(pg_temp.blocked(format($$select resolve_report('LISTING', %L, 'BAN')$$, :'shop2'), 'suspend the listing'), 'refused', 'a listing is suspended, not banned');
select pg_temp.eq(pg_temp.blocked(format($$select resolve_report('POST', %L, 'DELETE')$$, :'post'), 'choose dismiss'), 'refused', 'an unknown action is refused');

select pg_temp.eq(resolve_report('POST', :'post', 'REMOVE', 'paid engagement')::text, '3', 'removing the post closes its three reports');
select pg_temp.eq(pg_temp.sq(format($$select (deleted_at is not null)::text from posts where id = %L$$, :'post')), 'true', 'the post is taken down');
select pg_temp.eq(pg_temp.sq(format($$select count(*) from content_holds where target_id = %L$$, :'post')), '0', 'its hold is lifted');
select pg_temp.eq(pg_temp.notes('cy', 'We acted on your report') || pg_temp.notes('dee', 'We acted on your report'), '11', 'each reporter is told');
select pg_temp.eq(pg_temp.notes('ann', 'We removed your post'), '1', 'the author is told what was removed');
select pg_temp.eq(pg_temp.sq($$select body from notifications where profile_id = (select id from profiles where auth_uid = 'ann') and title = 'We removed your post'$$),
  'People reported it for spam, and Bucks found it breaks the rules. paid engagement If you think this is a mistake, contact Bucks support.', 'and why');
select pg_temp.eq(pg_temp.blocked(format($$select resolve_report('POST', %L, 'REMOVE')$$, :'post'), 'no open reports'), 'refused', 'a decided report cannot be decided again');
select pg_temp.as_user('bob');
select pg_temp.eq((select status || ':' || outcome from my_reports() where target_id = :'post'), 'ACTIONED:We removed this post. Thanks for telling us.', 'my_reports shows what was decided');
select pg_temp.eq(report('POST', :'post', 'SPAM')::text, :'r1', 'reporting a decided post again returns the decided report');
select pg_temp.eq(pg_temp.sq(format($$select status from reports where id = %L$$, :'r1')), 'ACTIONED', 'and does not reopen it');

select pg_temp.as_user('stf');
select pg_temp.eq(resolve_report('REVIEW', :'rev', 'REMOVE')::text, '1', 'removing a review');
select pg_temp.eq(pg_temp.sq(format($$select count(*) from reviews where id = %L$$, :'rev')), '0', 'deletes it');
select pg_temp.eq(pg_temp.sq(format($$select trust_up from listings where id = %L$$, :'shop')), '0', 'and takes its vote off the listing''s trust');
select pg_temp.eq(resolve_report('JOB', :'job', 'DISMISS')::text, '1', 'dismissing a job report');
select pg_temp.eq(pg_temp.sq(format($$select open::text from jobs where id = %L$$, :'job')), 'true', 'leaves the job open');
select pg_temp.eq(pg_temp.notes('eve', 'We reviewed your report'), '1', 'and the reporter is told it stays');
select pg_temp.eq(pg_temp.notes('ann', 'We removed your job'), '0', 'the author hears nothing about a dismissed report');
select pg_temp.eq(resolve_report('LISTING', :'shop2', 'REMOVE')::text, '1', 'removing a listing');
select pg_temp.eq(pg_temp.sq(format($$select status || ':' || online from listings where id = %L$$, :'shop2')), 'SUSPENDED:false', 'suspends it');
select pg_temp.eq(pg_temp.notes('ann', 'Your listing is suspended'), '1', 'and its owner is told');

-- ---------- a ban ----------
select pg_temp.eq(resolve_report('MESSAGE', :'msg', 'BAN', '')::text, '1', 'banning the author of a message');
select pg_temp.eq(pg_temp.sq(format($$select (deleted_at is not null)::text from messages where id = %L$$, :'msg')), 'true', 'takes the message down');
select pg_temp.eq(pg_temp.sq($$select status from profiles where auth_uid = 'ann'$$), 'BANNED', 'bans its author');
select pg_temp.eq(pg_temp.sq(format($$select status from listings where id = %L$$, :'shop')), 'SUSPENDED', 'suspends their listings');
select pg_temp.eq(pg_temp.notes('ann', 'Your Bucks account is banned'), '1', 'and tells them');
select pg_temp.as_user('cy');
select pg_temp.eq((select count(*)::text from posts where id = :'post2'), '0', 'a banned person''s posts are hidden');
select pg_temp.eq((select count(*)::text from post_comments where id = :'cmt'), '0', 'and their comments');
select pg_temp.as_user('ann');
select pg_temp.eq(pg_temp.blocked(format($$select report('POST', %L, 'SPAM')$$, :'post2'), 'not signed in'), 'refused', 'a banned person can no longer report');
select pg_temp.as_user('stf');
select pg_temp.eq(pg_temp.blocked(format($$select staff_unban(%L)$$, pg_temp.pid('bob')), 'not banned'), 'refused', 'unbanning someone not banned is refused');
select staff_unban(pg_temp.pid('ann'), 'appeal accepted');
select pg_temp.eq(pg_temp.sq($$select status from profiles where auth_uid = 'ann'$$), 'ACTIVE', 'staff can lift a ban');
select pg_temp.eq(pg_temp.sq(format($$select status from listings where id = %L$$, :'shop')), 'SUSPENDED', 'listings stay paused after an unban');
select pg_temp.eq(pg_temp.sq($$select string_agg(action, ',' order by created_at) from moderation_actions$$), 'HOLD,REMOVE,REMOVE,DISMISS,REMOVE,BAN,UNBAN', 'every decision is logged');
select pg_temp.as_user('cy');
select pg_temp.eq((select count(*)::text from posts where id = :'post2'), '1', 'after the unban their posts are back');

-- ---------- grants, files, retention ----------
reset role;
select pg_temp.check(not has_function_privilege('authenticated', 'public.purge_reports()', 'execute'), 'the app cannot purge reports');
select pg_temp.check(not has_function_privilege('authenticated', 'public.report_note(uuid, text, text)', 'execute'), 'the app cannot send report notifications');
select pg_temp.check(not has_function_privilege('anon', 'public.report(text, uuid, text, text)', 'execute'), 'anon cannot report');
select pg_temp.check(has_function_privilege('authenticated', 'public.report(text, uuid, text, text)', 'execute'), 'signed-in people can report');
select pg_temp.check(not has_table_privilege('authenticated', 'public.moderation_actions', 'select'), 'the moderation log is closed to the app');
select pg_temp.check(to_regclass('storage.objects') is null or exists (select 1 from pg_policies where schemaname = 'storage' and policyname = 'bucks_reported_read'),
  'staff can open the files of an open report');
update reports set resolved_at = now() - interval '181 days' where target_id = :'post';
select pg_temp.eq(purge_reports()::text, '3', 'resolved reports older than report_keep_days are deleted');
select pg_temp.eq((select count(*)::text from reports where status = 'OPEN'), '5', 'open reports are kept');
-- a reporter who deletes their account: their reports stay, without them
select pg_temp.check(exists (select 1 from pg_proc where proname = 'delete_my_account' and prosrc like '%update reports set reporter_id = null%'), 'delete_my_account detaches the reporter');
