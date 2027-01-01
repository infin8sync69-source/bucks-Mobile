-- post_recommenders.sql: who recommended a post. Only adults I sync with are named. Every line prints ok or FAIL.
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$ select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.post(b text) returns uuid language sql security definer as $$ select id from public.posts where body = b $$;

insert into settings (key, value) values ('pilot_skip_checks', 1) on conflict (key) do update set value = 1;

set role authenticated;
select pg_temp.as_user('rv1'); select (ensure_profile('Asha Viewer', '9000002101')).id is not null; select set_birth_date((current_date - interval '30 years')::date);
select pg_temp.as_user('rv2'); select (ensure_profile('Bala Friend', '9000002102')).id is not null; select set_birth_date((current_date - interval '31 years')::date);
select pg_temp.as_user('rv3'); select (ensure_profile('Chitra Friend', '9000002103')).id is not null; select set_birth_date((current_date - interval '32 years')::date);
select pg_temp.as_user('rv4'); select (ensure_profile('Dev Stranger', '9000002104')).id is not null; select set_birth_date((current_date - interval '33 years')::date);
select pg_temp.as_user('rv5'); select (ensure_profile('Esha Author', '9000002105')).id is not null; select set_birth_date((current_date - interval '34 years')::date);
select pg_temp.as_user('rv6'); select (ensure_profile('Tina Teen', '9000002106')).id is not null; select set_birth_date((current_date - interval '15 years')::date);
reset role;
insert into guardian_consents (profile_id, guardian_name, guardian_phone, relation) values (pg_temp.pid('rv6'), 'Parent Tina', '9000002199', 'PARENT');
-- Asha syncs with Bala, Chitra and Tina; not with Dev.
insert into syncs (requester_id, addressee_id, status) values
  (pg_temp.pid('rv1'), pg_temp.pid('rv2'), 'ACCEPTED'), (pg_temp.pid('rv1'), pg_temp.pid('rv3'), 'ACCEPTED'), (pg_temp.pid('rv1'), pg_temp.pid('rv6'), 'ACCEPTED');
set role authenticated;

select pg_temp.as_user('rv5');
insert into posts (author_id, body, visibility) values (me(), 'Esha public post', 'PUBLIC');
insert into posts (author_id, body, visibility) values (me(), 'Esha synced-only post', 'SYNCED');
select pg_temp.as_user('rv2'); insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Esha public post'), me(), 1);
select pg_temp.as_user('rv3'); insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Esha public post'), me(), -1);
select pg_temp.as_user('rv4'); insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Esha public post'), me(), 1);
select pg_temp.as_user('rv6'); insert into post_votes (post_id, profile_id, vote) values (pg_temp.post('Esha public post'), me(), 1);

select pg_temp.as_user('rv1');
select pg_temp.check('a synced adult who voted up is named', exists (select 1 from post_recommenders(pg_temp.post('Esha public post')) where name = 'Bala Friend'));
select pg_temp.check('a down vote is not a recommendation', not exists (select 1 from post_recommenders(pg_temp.post('Esha public post')) where name = 'Chitra Friend'));
select pg_temp.check('someone I do not sync with is not named', not exists (select 1 from post_recommenders(pg_temp.post('Esha public post')) where name = 'Dev Stranger'));
select pg_temp.check('a synced minor is not named', not exists (select 1 from post_recommenders(pg_temp.post('Esha public post')) where name = 'Tina Teen'));
select pg_temp.check('exactly one name', (select count(*) = 1 from post_recommenders(pg_temp.post('Esha public post'))));
select pg_temp.check('nothing for a post I cannot see', not exists (select 1 from post_recommenders(pg_temp.post('Esha synced-only post'))));

select pg_temp.as_user('rv6');
select pg_temp.check('an under-18 viewer gets no names', not exists (select 1 from post_recommenders(pg_temp.post('Esha public post'))));
select pg_temp.as_user('rv1');
insert into blocks (blocker_id, blocked_id) values (me(), pg_temp.pid('rv2'));
select pg_temp.check('someone I blocked is not named', not exists (select 1 from post_recommenders(pg_temp.post('Esha public post'))));

select set_config('request.jwt.claims', '', false);
select pg_temp.check('nothing when signed out', not exists (select 1 from post_recommenders(pg_temp.post('Esha public post'))));
reset role;
select pg_temp.check('anon cannot call it', not has_function_privilege('anon', 'public.post_recommenders(uuid, integer)', 'execute'));
