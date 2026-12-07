\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- Scenarios for migrations/consent.sql: what legal_status says before and after accepting, only the current version can be accepted,
-- a new version asks again. Every printed line starts with "ok" or "FAIL". Run in a throw-away copy of a database built with
-- apply_all.sh (supabase/tests/run_all.sh does).

create or replace function pg_temp.as_user(u text) returns setof text language plpgsql as $$ begin perform set_config('request.jwt.claims', json_build_object('sub', u)::text, false); return; end $$;
create or replace function pg_temp.check(ok boolean, what text) returns text language sql as $$ select case when coalesce(ok, false) then 'ok, ' || what else 'FAIL ' || what end $$;
create or replace function pg_temp.eq(actual text, want text, what text) returns text language sql as $$
  select case when actual is not distinct from want then 'ok, ' || what else 'FAIL ' || what || ' (got: ' || left(coalesce(actual, '<null>'), 90) || ', want: ' || left(coalesce(want, '<null>'), 90) || ')' end $$;
create or replace function pg_temp.blocked(sql text, want text) returns text language plpgsql as $$
begin execute sql; return 'no error';
exception when others then return case when sqlerrm ilike '%' || want || '%' then 'refused' else 'other error: ' || sqlerrm end; end $$;

insert into public.profiles (auth_uid, name) values ('cara', 'Cara'), ('dev', 'Dev');
set role authenticated;

select pg_temp.as_user('nobody');
select pg_temp.eq((select count(*)::text from legal_status()), '0', 'signed out: no status');
select pg_temp.eq(pg_temp.blocked($$select accept_legal(1)$$, 'not signed in'), 'refused', 'signed out: cannot accept');

select pg_temp.as_user('cara');
select pg_temp.eq((select required || ':' || accepted from legal_status()), '1:0', 'a new person has accepted nothing');
select pg_temp.eq(pg_temp.blocked($$select accept_legal(2)$$, 'terms have changed'), 'refused', 'only the current version can be accepted');
select pg_temp.eq(pg_temp.blocked($$select accept_legal(null)$$, 'terms have changed'), 'refused', 'a missing version is refused');
select accept_legal(1);
select accept_legal(1);
select pg_temp.eq((select required || ':' || accepted from legal_status()), '1:1', 'after accepting, the status says so (and accepting twice is fine)');
select pg_temp.eq(pg_temp.blocked($$select count(*) from consents$$, 'permission denied'), 'refused', 'the consents table is closed to the app');
select pg_temp.as_user('dev');
select pg_temp.eq((select accepted::text from legal_status()), '0', 'someone else''s consent is not mine');

reset role; update settings set value = 2 where key = 'legal_version'; set role authenticated;
select pg_temp.as_user('cara');
select pg_temp.eq((select required || ':' || accepted from legal_status()), '2:1', 'a new version asks again');
select pg_temp.eq(pg_temp.blocked($$select accept_legal(1)$$, 'terms have changed'), 'refused', 'the old version can no longer be accepted');
select accept_legal(2);
select pg_temp.eq((select accepted::text from legal_status()), '2', 'the new version is accepted');
reset role;
select pg_temp.eq((select count(*)::text from consents where profile_id = (select id from profiles where auth_uid = 'cara')), '2', 'both consents are kept as the record');
update settings set value = 1 where key = 'legal_version';
select pg_temp.check(not has_function_privilege('anon', 'public.accept_legal(int)', 'execute'), 'anon cannot accept');
