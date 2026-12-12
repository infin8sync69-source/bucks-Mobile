\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- voice_live.sql: live voice's switch (and the cloud AI switch under it), both consents, adults only, the daily seconds (300 free,
-- 1800 with an active licence), open sessions holding their seconds, the rupee cap, voice_check stopping a session, and who may call what.
create or replace function pg_temp.as_phone(u text, ph text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'phone_number', ph)::text, false) $$;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'FAIL (no error): ' || want; exception when others then return case when sqlerrm ilike '%' || want || '%' then 'ok, blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end; end $$;
-- voice_begin as user u; returns the whole answer.
create or replace function pg_temp.vb(u text) returns jsonb language plpgsql as $$
declare r jsonb;
begin perform pg_temp.as_user(u); set local role authenticated; r := public.voice_begin('kn-IN'); reset role; return r; end $$;
-- One whole session: begin, then finish having used `secs` seconds at `paise`.
create or replace function pg_temp.talk(u text, secs int, paise int) returns text language plpgsql as $$
declare r jsonb;
begin
  r := pg_temp.vb(u);
  if r->>'status' = 'ok' then
    set local role service_role;
    perform public.voice_finish((r->>'session_id')::uuid, 'DONE', secs, secs * 0.4, 300, 3, 1, paise);
    reset role;
  end if;
  return r->>'status';
end $$;

set role authenticated;
select pg_temp.as_phone('vfree', '9000000801'); select (public.ensure_profile('Voice Vani', '9000000801')).id is not null;
select pg_temp.as_phone('vpro', '9000000802');  select (public.ensure_profile('Voice Vikram', '9000000802')).id is not null;
select pg_temp.as_phone('vkid', '9000000803');  select (public.ensure_profile('Voice Veda', '9000000803')).id is not null;
reset role;
insert into profile_safety (profile_id, birth_date, age_band) values (pg_temp.pid('vkid'), current_date - 15 * 365, 'TEEN')
  on conflict (profile_id) do update set age_band = 'TEEN', birth_date = excluded.birth_date;

\echo '== 1. Off by default; needs the cloud AI switch too'
select pg_temp.check('settings rows', (select count(*) from settings where key in ('voice_live_enabled', 'voice_consent_version', 'voice_free_daily_seconds',
  'voice_pro_daily_seconds', 'voice_session_max_seconds', 'voice_daily_inr_cap', 'voice_stt_paise_per_min', 'voice_tts_paise_per_kchar', 'rate_voice_live_per_hour')) = 9);
select pg_temp.check('off by default', pg_temp.vb('vfree')->>'status' = 'off');
update settings set value = 1 where key = 'voice_live_enabled';
update settings set value = 0 where key = 'ai_cloud_enabled';
select pg_temp.check('voice on, cloud AI off -> off', pg_temp.vb('vfree')->>'status' = 'off');
update settings set value = 1 where key = 'ai_cloud_enabled';

\echo '== 2. Cloud AI consent, then voice consent; adults only'
select pg_temp.check('no AI consent -> ai_consent', pg_temp.vb('vfree')->>'status' = 'ai_consent');
select pg_temp.as_user('vfree'); set role authenticated;
select (public.ai_consent_give(1)->>'consented')::boolean;
reset role;
select pg_temp.check('no voice consent -> consent', pg_temp.vb('vfree')->>'status' = 'consent');
select pg_temp.as_user('vfree'); set role authenticated;
select pg_temp.check('quota before voice consent: 300 s, not consented', (public.voice_quota()->>'remaining_s')::int = 300 and not (public.voice_quota()->>'consented')::boolean
                     and (public.voice_quota()->>'ai_consented')::boolean);
select pg_temp.expect_fail('select public.voice_consent_give(0)', 'notice has changed');
select pg_temp.check('voice consent given', (public.voice_consent_give(1)->>'consented')::boolean);
reset role;
select pg_temp.as_user('vkid'); set role authenticated;
select pg_temp.expect_fail('select public.voice_consent_give(1)', 'adults');
reset role;
insert into ai_consents (profile_id, version) values (pg_temp.pid('vkid'), 1) on conflict do nothing;
insert into ai_voice_consents (profile_id, version) values (pg_temp.pid('vkid'), 1) on conflict do nothing;
select pg_temp.check('a minor is refused even with both consent rows', pg_temp.vb('vkid')->>'status' = 'minor');

\echo '== 3. 300 seconds a day; a session gets at most voice_session_max_seconds'
select pg_temp.check('first session planned at 300 s', (pg_temp.vb('vfree')->>'seconds')::int = 300);
select pg_temp.check('an open session holds its seconds -> quota', pg_temp.vb('vfree')->>'status' = 'quota');
update ai_voice_sessions set status = 'FAILED', open_s = 0 where profile_id = pg_temp.pid('vfree');
update settings set value = 120 where key = 'voice_session_max_seconds';
select pg_temp.check('used 100 s', pg_temp.talk('vfree', 100, 150) = 'ok');
select pg_temp.check('next session capped at 120 s', (pg_temp.vb('vfree')->>'seconds')::int = 120);
update ai_voice_sessions set status = 'FAILED', open_s = 0 where profile_id = pg_temp.pid('vfree') and status = 'OPEN';
select pg_temp.check('used 120 s more', pg_temp.talk('vfree', 120, 150) = 'ok');
select pg_temp.check('last 80 s', (pg_temp.vb('vfree')->>'seconds')::int = 80);
update ai_voice_sessions set status = 'FAILED', open_s = 0 where profile_id = pg_temp.pid('vfree') and status = 'OPEN';
select pg_temp.check('open_s never exceeds the plan', pg_temp.talk('vfree', 9999, 100) = 'ok'
                     and (select max(open_s) from ai_voice_sessions where profile_id = pg_temp.pid('vfree')) = 120);
select pg_temp.check('used up -> quota', pg_temp.vb('vfree')->>'status' = 'quota');
select pg_temp.check('session log has amounts, no text or audio column',
  not exists (select 1 from information_schema.columns where table_name = 'ai_voice_sessions' and column_name in ('text', 'transcript', 'audio', 'question', 'answer')));
update settings set value = 300 where key = 'voice_session_max_seconds';

\echo '== 4. Tomorrow (IST) starts again'
update ai_voice_sessions set day = day - 1 where profile_id = pg_temp.pid('vfree');
select pg_temp.check('new day -> ok', pg_temp.talk('vfree', 30, 40) = 'ok');

\echo '== 5. An active licence lifts it to 1800 s'
select pg_temp.as_phone('vpro', '9000000802'); set role authenticated;
select (public.ai_consent_give(1)->>'consented')::boolean; select (public.voice_consent_give(1)->>'consented')::boolean;
reset role;
insert into billing_licences (code, owner_id, plan_code, valid_till) values ('SKVVVVVV', pg_temp.pid('vpro'), 'SKILL', now() + interval '20 days');
select pg_temp.as_user('vpro'); set role authenticated;
select pg_temp.check('pro limit 1800', (public.voice_quota()->>'limit_s')::int = 1800 and (public.voice_quota()->>'pro')::boolean);
reset role;

\echo '== 6. voice_check: kill switch, withdrawal and the rupee cap end an open session'
select set_config('v.s', pg_temp.vb('vpro')->>'session_id', false) is not null;
set role service_role;
select pg_temp.check('open session may go on', public.voice_check(current_setting('v.s')::uuid));
reset role;
update settings set value = 0 where key = 'voice_live_enabled';
set role service_role; select pg_temp.check('switch off -> stop', not public.voice_check(current_setting('v.s')::uuid)); reset role;
update settings set value = 1 where key = 'voice_live_enabled';
update settings set value = 0.5 where key = 'voice_daily_inr_cap';   -- 50 paise; vfree's sessions today cost 40
update ai_voice_sessions set cost_paise = 60 where profile_id = pg_temp.pid('vfree') and day = ai_today();
set role service_role; select pg_temp.check('over the rupee cap -> stop', not public.voice_check(current_setting('v.s')::uuid)); reset role;
select pg_temp.check('over the rupee cap -> busy', pg_temp.vb('vpro')->>'status' = 'busy');
update settings set value = 1000 where key = 'voice_daily_inr_cap';
select pg_temp.as_user('vpro'); set role authenticated;
select pg_temp.check('withdrawn', not (public.voice_consent_withdraw()->>'consented')::boolean);
reset role;
set role service_role; select pg_temp.check('withdrawn -> stop', not public.voice_check(current_setting('v.s')::uuid)); reset role;
select pg_temp.check('withdrawn -> consent', pg_temp.vb('vpro')->>'status' = 'consent');

\echo '== 7. Finishing twice changes nothing'
set role service_role;
select (public.voice_finish(current_setting('v.s')::uuid, 'DONE', 50, 20, 100, 2, 0, 30)) is not null;
select (public.voice_finish(current_setting('v.s')::uuid, 'DONE', 250, 90, 900, 9, 4, 300)) is not null;
reset role;
select pg_temp.check('first finish kept', (select open_s = 50 and cost_paise = 30 from ai_voice_sessions where id = current_setting('v.s')::uuid));

\echo '== 8. Who may call what'
select pg_temp.as_user('vpro'); set role authenticated;
select pg_temp.expect_fail('select public.voice_finish(gen_random_uuid(), ''DONE'', 0, 0, 0, 0, 0, 0)', 'permission denied');
select pg_temp.expect_fail('select public.voice_check(gen_random_uuid())', 'permission denied');
select pg_temp.expect_fail('select * from public.ai_voice_sessions', 'permission denied');
select pg_temp.expect_fail('select * from public.ai_voice_consents', 'permission denied');
select pg_temp.expect_fail('select public.voice_used_today(me())', 'permission denied');
reset role;
set role anon;
select pg_temp.expect_fail('select public.voice_quota()', 'permission denied');
select pg_temp.expect_fail('select public.voice_begin(''kn-IN'')', 'permission denied');
reset role;
