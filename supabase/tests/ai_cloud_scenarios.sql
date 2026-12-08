\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- ai_cloud.sql: the cloud assistant's switch, consent, adults only, the daily quota (5 free, 50 with an active licence), counting only
-- answered questions, places held by questions in flight, the global spend cap, and who may call what.
create or replace function pg_temp.as_phone(u text, ph text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'phone_number', ph)::text, false) $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
-- Begin and finish one question as user u (finish runs as the service role, as the function does).
create or replace function pg_temp.ask(u text, ok boolean) returns text language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.as_user(u); set local role authenticated; r := public.ai_begin(); reset role;
  if r->>'status' = 'ok' then
    set local role service_role;
    perform public.ai_finish((r->>'call_id')::uuid, case when ok then 'OK' else 'FAILED' end, 1000, 200, 3000, 0, 2, '{search_bucks}', 0.0045);
    reset role;
  end if;
  return r->>'status';
end $$;
create or replace function pg_temp.lite(u text) returns text language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.as_user(u); set local role authenticated; r := public.ai_begin('lite'); reset role;
  if r->>'status' = 'ok' then
    set local role service_role;
    perform public.ai_finish((r->>'call_id')::uuid, 'OK', 400, 60, 0, 0, 1, '{}', 0.0003);
    reset role;
  end if;
  return coalesce(r->>'provider', r->>'status');
end $$;
create or replace function pg_temp.begin_id(u text) returns uuid language plpgsql as $$
declare r jsonb;
begin perform pg_temp.as_user(u); set local role authenticated; r := public.ai_begin(); reset role; return (r->>'call_id')::uuid; end $$;

set role authenticated;
select pg_temp.as_phone('free', '9000000701'); select (public.ensure_profile('Free Farah', '9000000701')).id is not null;
select pg_temp.as_phone('pro', '9000000702');  select (public.ensure_profile('Pro Prakash', '9000000702')).id is not null;
select pg_temp.as_phone('kid', '9000000703');  select (public.ensure_profile('Teen Tara', '9000000703')).id is not null;
reset role;
insert into profile_safety (profile_id, birth_date, age_band) values (pg_temp.pid('kid'), current_date - 15 * 365, 'TEEN')
  on conflict (profile_id) do update set age_band = 'TEEN', birth_date = excluded.birth_date;

\echo '== 1. Off by default; the rows exist'
select pg_temp.check('settings rows', (select count(*) from settings where key in ('ai_cloud_enabled', 'ai_free_daily', 'ai_pro_daily', 'ai_cloud_model', 'ai_consent_version', 'ai_daily_usd_cap', 'rate_assistant_per_hour', 'ai_gemini_enabled', 'ai_gemini_model', 'ai_route_vernacular', 'rate_assistant_lite_per_hour')) = 11);
select pg_temp.check('gemini model row', (select provider from ai_models where code = setting('ai_gemini_model')::int) = 'gemini');
select pg_temp.check('off by default', setting('ai_cloud_enabled') = 0);
select pg_temp.check('model 1 is Sonnet 5.5', (select model from ai_models where code = setting('ai_cloud_model')::int) = 'claude-sonnet-5-5');
select pg_temp.check('switch off -> off', pg_temp.ask('free', true) = 'off');
update settings set value = 1 where key = 'ai_cloud_enabled';

\echo '== 2. Consent first, adults only'
select pg_temp.check('no consent -> consent', pg_temp.ask('free', true) = 'consent');
select pg_temp.as_user('free'); set role authenticated;
select pg_temp.check('quota before consent: 5 left, not consented', (public.ai_quota()->>'remaining')::int = 5 and not (public.ai_quota()->>'consented')::boolean);
select pg_temp.expect_fail('select public.ai_consent_give(0)', 'notice has changed');
select pg_temp.check('consent given', (public.ai_consent_give(1)->>'consented')::boolean);
reset role;
select pg_temp.as_user('kid'); set role authenticated;
select pg_temp.expect_fail('select public.ai_consent_give(1)', 'adults');
reset role;
insert into ai_consents (profile_id, version) values (pg_temp.pid('kid'), 1);
select pg_temp.check('a minor is refused even with a consent row', pg_temp.ask('kid', true) = 'minor');

\echo '== 3. Five a day free; only answered questions count'
select pg_temp.check('a failed call is not counted', pg_temp.ask('free', false) = 'ok' and (select coalesce(sum(count), 0) from ai_usage where profile_id = pg_temp.pid('free')) = 0);
select pg_temp.check('five answered', (select bool_and(pg_temp.ask('free', true) = 'ok') from generate_series(1, 5)));
select pg_temp.check('the sixth -> quota', pg_temp.ask('free', true) = 'quota');
select pg_temp.as_user('free'); set role authenticated;
select pg_temp.check('quota shows 0 of 5', (public.ai_quota()->>'remaining')::int = 0 and (public.ai_quota()->>'limit')::int = 5);
select pg_temp.check('a person reads their own usage row only', (select count(*) from ai_usage) = 1);
reset role;
select pg_temp.check('call log has usage and cost, no text column', (select count(*) from ai_calls where profile_id = pg_temp.pid('free') and status = 'OK' and cost_usd > 0) = 5
                     and not exists (select 1 from information_schema.columns where table_name = 'ai_calls' and column_name in ('text', 'question', 'answer', 'prompt')));

\echo '== 3b. Gemini (lite): off by default; when on, it answers past the quota and is never counted'
select pg_temp.check('lite off by default', pg_temp.lite('free') = 'off');
update settings set value = 1 where key = 'ai_gemini_enabled';
select pg_temp.check('lite answers with quota used up', pg_temp.lite('free') = 'gemini');
select pg_temp.as_user('free'); set role authenticated;
select pg_temp.check('a reason question past the quota moves to Gemini, flagged', (select r->>'route' = 'lite' and (r->>'quota_out')::boolean from (select public.ai_begin('reason') r) x));
reset role;
update ai_calls set status = 'FAILED' where profile_id = pg_temp.pid('free') and status = 'PENDING';
select pg_temp.check('lite not counted', (select count from ai_usage where profile_id = pg_temp.pid('free') and day = ai_today()) = 5
                     and (select count(*) from ai_calls where profile_id = pg_temp.pid('free') and route = 'lite' and status = 'OK') = 1);
update settings set value = 0 where key = 'ai_gemini_enabled';
select pg_temp.check('Gemini off: reason past the quota -> quota', pg_temp.ask('free', true) = 'quota');
update settings set value = 1 where key = 'ai_gemini_enabled';
select pg_temp.check('lite needs consent too', pg_temp.lite('pro') = 'consent');
select pg_temp.check('lite refuses minors', pg_temp.lite('kid') = 'minor');
select pg_temp.as_user('free'); select pg_temp.expect_fail('select public.ai_begin(''other'')', 'bad route');

\echo '== 3c. The vernacular switch'
update ai_usage set count = 0 where profile_id = pg_temp.pid('free') and day = ai_today();
select pg_temp.as_user('free'); set role authenticated;
select pg_temp.check('switch 1: an Indian-language question goes to Claude', public.ai_begin('reason', true)->>'provider' = 'anthropic');
reset role;
update settings set value = 2 where key = 'ai_route_vernacular';
select pg_temp.as_user('free'); set role authenticated;
select pg_temp.check('switch 2: it goes to Gemini', public.ai_begin('reason', true)->>'provider' = 'gemini');
select pg_temp.check('switch 2: an English question still goes to Claude', public.ai_begin('reason', false)->>'provider' = 'anthropic');
reset role;
update settings set value = 1 where key = 'ai_route_vernacular';
update ai_calls set status = 'FAILED' where profile_id = pg_temp.pid('free') and status = 'PENDING';
update ai_usage set count = 5 where profile_id = pg_temp.pid('free') and day = ai_today();

\echo '== 4. Tomorrow (IST) starts again'
update ai_usage set day = day - 1 where profile_id = pg_temp.pid('free');
update ai_calls set day = day - 1 where profile_id = pg_temp.pid('free');
select pg_temp.check('new day -> ok', pg_temp.ask('free', true) = 'ok');

\echo '== 5. An active licence lifts the cap to 50; a paused or lapsed one does not'
select pg_temp.as_phone('pro', '9000000702'); set role authenticated; select (public.ai_consent_give(1)->>'consented')::boolean; reset role;
insert into billing_licences (code, owner_id, plan_code, valid_till) values ('SKAAAAAA', pg_temp.pid('pro'), 'SKILL', now() + interval '20 days');
select pg_temp.as_user('pro'); set role authenticated;
select pg_temp.check('pro limit 50', (public.ai_quota()->>'limit')::int = 50 and (public.ai_quota()->>'pro')::boolean);
reset role;
update billing_licences set held = true where code = 'SKAAAAAA';
select pg_temp.as_user('pro'); set role authenticated; select pg_temp.check('paused licence -> 5', (public.ai_quota()->>'limit')::int = 5); reset role;
update billing_licences set held = false, valid_till = now() - interval '1 day' where code = 'SKAAAAAA';
select pg_temp.as_user('pro'); set role authenticated; select pg_temp.check('lapsed licence -> 5', (public.ai_quota()->>'limit')::int = 5); reset role;

\echo '== 6. Questions in flight hold a place'
update settings set value = 0 where key = 'ai_gemini_enabled';   -- with Gemini on, a question past the quota moves to it (3b)
update ai_usage set count = 4 where profile_id = pg_temp.pid('free') and day = ai_today();
select pg_temp.as_user('free'); set role authenticated;
select pg_temp.check('last place taken', public.ai_begin()->>'status' = 'ok');
select pg_temp.check('a parallel question -> quota', public.ai_begin()->>'status' = 'quota');
reset role;
update ai_calls set started_at = now() - interval '5 minutes' where profile_id = pg_temp.pid('free') and status = 'PENDING';
select pg_temp.check('an abandoned call frees its place', pg_temp.ask('free', true) = 'ok');

\echo '== 7. Global spend cap'
update settings set value = 0.001 where key = 'ai_daily_usd_cap';
select pg_temp.check('over the day''s spend -> busy', pg_temp.ask('pro', true) = 'busy');
update settings set value = 25 where key = 'ai_daily_usd_cap';

\echo '== 8. Finishing twice counts once; withdrawal'
select set_config('ai.call', pg_temp.begin_id('pro')::text, false) is not null;
set role service_role;
select (public.ai_finish(current_setting('ai.call')::uuid, 'OK', 1, 1, 0, 0, 1, '{}', 0.001)) is not null;
select (public.ai_finish(current_setting('ai.call')::uuid, 'OK', 1, 1, 0, 0, 1, '{}', 0.001)) is not null;
reset role;
select pg_temp.check('counted once', (select count from ai_usage where profile_id = pg_temp.pid('pro') and day = ai_today()) = 1);
select pg_temp.as_user('pro'); set role authenticated;
select pg_temp.check('withdrawn', not (public.ai_consent_withdraw()->>'consented')::boolean);
select pg_temp.check('after withdrawal -> consent', public.ai_begin()->>'status' = 'consent');

\echo '== 9. Who may call what'
select pg_temp.expect_fail('select public.ai_finish(gen_random_uuid(), ''OK'', 0, 0, 0, 0, 0, ''{}'', 0)', 'permission denied');
select pg_temp.expect_fail('select public.ai_screen(''x'')', 'permission denied');
select pg_temp.expect_fail('select * from public.ai_calls', 'permission denied');
select pg_temp.expect_fail('select * from public.ai_consents', 'permission denied');
select pg_temp.expect_fail('select * from public.ai_models', 'permission denied');
select pg_temp.expect_fail('insert into public.ai_usage (profile_id, day, count) values (me(), ai_today(), 0)', 'permission denied');
reset role;
set role anon;
select pg_temp.expect_fail('select public.ai_quota()', 'permission denied');
select pg_temp.expect_fail('select public.ai_begin()', 'permission denied');
reset role;

\echo '== 10. The content filter is reachable by the service role'
insert into content_screen_terms (term, how, scope) values ('zzscreentest', 'WORD', 'ALL') on conflict do nothing;
set role service_role;
select pg_temp.check('screen hit', public.ai_screen('where can I buy zzscreentest near me'));
select pg_temp.check('screen miss', not public.ai_screen('veg biryani under 200'));
reset role;
