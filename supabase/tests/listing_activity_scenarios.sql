\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- The Studio's Activity section (listing_activity.sql, QA BUG-075): what needs me on every page I run, and what happened lately.
-- Every check prints "ok, ..." or "FAIL ...".
create or replace function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u)::text, false) $$;
create or replace function pg_temp.pid(u text) returns uuid language sql as $$ select id from public.profiles where auth_uid = u $$;
create or replace function pg_temp.check(ok boolean, what text) returns text language sql as $$ select case when coalesce(ok, false) then 'ok, ' || what else 'FAIL ' || what end $$;
create or replace function pg_temp.shop(t text) returns uuid language sql as $$ select id from public.listings where title = t $$;

set role authenticated;
select pg_temp.as_user('la_owner'); select (public.ensure_profile('Meena (owner)', '9000000401')).id is not null;
select pg_temp.as_user('la_admin'); select (public.ensure_profile('Ravi (admin)', '9000000402')).id is not null;
select pg_temp.as_user('la_buyer'); select (public.ensure_profile('Deepa (customer)', '9000000403')).id is not null;
select pg_temp.as_user('la_other'); select (public.ensure_profile('Kiran (nobody)', '9000000404')).id is not null;

select pg_temp.as_user('la_owner');
insert into listings (kind, owner_id, title, category, area, location, service) values ('BUSINESS', me(), 'Meena Meals', 'Restaurant', 'Jayanagar', geo(12.9250, 77.5938), 'FOOD');
insert into listings (kind, owner_id, title, category, area, location, service) values ('BUSINESS', me(), 'Meena Stores', 'Grocery', 'Jayanagar', geo(12.9252, 77.5940), 'GROCERY');
insert into listings (kind, owner_id, title, category, area, location) values ('SKILL', me(), 'Meena tutoring', 'Tutor', 'Jayanagar', geo(12.9252, 77.5940));

reset role;
update listings set status = 'LIVE' where owner_id = pg_temp.pid('la_owner');
insert into listing_members (listing_id, profile_id, role) values (pg_temp.shop('Meena Stores'), pg_temp.pid('la_admin'), 'ADMIN') on conflict do nothing;
insert into orders (listing_id, buyer_id, lines, subtotal, status, created_at, accept_by, delivery_mode, payment) select l, b, j::jsonb, sub, st, c, exp, 'PICKUP', 'UPI' from (values
  (pg_temp.shop('Meena Stores'), pg_temp.pid('la_buyer'), '[]', 300, 'PLACED', now() - interval '5 minutes', now() + interval '10 minutes'),
  (pg_temp.shop('Meena Stores'), pg_temp.pid('la_buyer'), '[]', 450, 'PLACED', now() - interval '2 minutes', now() + interval '10 minutes'),
  (pg_temp.shop('Meena Stores'), pg_temp.pid('la_buyer'), '[]', 150, 'PLACED', now() - interval '30 minutes', now() - interval '5 minutes'),
  (pg_temp.shop('Meena Stores'), pg_temp.pid('la_buyer'), '[]', 200, 'ACCEPTED', now() - interval '1 hour', now() + interval '10 minutes'),
  (pg_temp.shop('Meena Stores'), pg_temp.pid('la_buyer'), '[]', 500, 'DELIVERED', now() - interval '2 days', now() + interval '10 minutes'),
  (pg_temp.shop('Meena Stores'), pg_temp.pid('la_buyer'), '[]', 900, 'DELIVERED', now() - interval '20 days', now() + interval '10 minutes'),
  (pg_temp.shop('Meena Stores'), pg_temp.pid('la_buyer'), '[]', 100, 'CANCELLED', now() - interval '1 day', now() + interval '10 minutes')) v(l, b, j, sub, st, c, exp);
update orders set cancelled_by = 'BUYER' where status = 'CANCELLED';
update orders set delivered_at = created_at where status = 'DELIVERED';
insert into jobs (listing_id, created_by, title) values (pg_temp.shop('Meena Meals'), pg_temp.pid('la_owner'), 'Cook');
select pg_temp.as_user('la_buyer');
insert into applications (job_id, applicant_id) select id, pg_temp.pid('la_buyer') from jobs where title = 'Cook';
insert into recommendations (listing_id, recommender_id, at_location) values (pg_temp.shop('Meena Meals'), pg_temp.pid('la_buyer'), geo(12.9250, 77.5938));
insert into reviews (listing_id, author_id, vote, comment) values (pg_temp.shop('Meena Meals'), pg_temp.pid('la_buyer'), 1, 'Lovely meals');
insert into reviews (listing_id, author_id, vote, comment) values (pg_temp.shop('Meena Stores'), pg_temp.pid('la_other'), -1, 'Late');
insert into listing_sync_requests (listing_id, profile_id) values (pg_temp.shop('Meena tutoring'), pg_temp.pid('la_other'));
set role authenticated;

\echo '== 1. The owner sees every page, the busiest first'
select pg_temp.as_user('la_owner');
select pg_temp.check((select count(*) from my_listings_activity()) = 3, 'three pages');
select pg_temp.check((select title from my_listings_activity() limit 1) = 'Meena Stores', 'the page with two orders waiting comes first');
select pg_temp.check((select orders_waiting = 2 and orders_active = 1 and orders_week = 5 and sales_week = 500 from my_listings_activity() where title = 'Meena Stores'),
  'Stores: 2 waiting (expired one ignored), 1 on the way, 5 orders this week (not the cancelled one), 500 delivered this week (not the one 20 days ago)');
select pg_temp.check((select applications_new = 1 and recs_week = 1 and reviews_up_week = 1 from my_listings_activity() where title = 'Meena Meals'), 'Meals: a new application, a recommendation, a good review');
select pg_temp.check((select reviews_down_week from my_listings_activity() where title = 'Meena Stores') = 1, 'Stores: a bad review');
select pg_temp.check((select follow_requests from my_listings_activity() where title = 'Meena tutoring') = 1, 'tutoring: a follow request');
select pg_temp.check((select docs_attention from my_listings_activity() where title = 'Meena Meals') >= 1, 'Meals: the owner''s ID is missing');

\echo '== 2. The feed: newest first, every kind, nothing from others'' pages'
select pg_temp.check((select count(distinct kind) from my_listings_feed()) = 5, 'orders, reviews, recommendations, applications and follow requests: ' || (select string_agg(distinct kind, ',') from my_listings_feed()));
select pg_temp.check((select amount from my_listings_feed() where kind = 'ORDER' limit 1) = 450, 'the newest order first: the one placed two minutes ago');
select pg_temp.check((select bool_and(a >= b) from (select at a, lead(at) over (order by at desc) b from my_listings_feed()) x where b is not null), 'newest first throughout');
select pg_temp.check(not exists (select 1 from my_listings_feed() where kind = 'ORDER' and detail = 'CANCELLED'), 'a customer''s own cancellation is left out');
select pg_temp.check((select count(*) from my_listings_feed(2)) = 2, 'lim is kept');

\echo '== 3. An admin sees only the page they help run; others see nothing'
select pg_temp.as_user('la_admin');
select pg_temp.check((select string_agg(title, ',') from my_listings_activity()) = 'Meena Stores', 'the admin sees Meena Stores only');
select pg_temp.check(not exists (select 1 from my_listings_feed() where listing_title <> 'Meena Stores'), 'and only its activity');
select pg_temp.as_user('la_other');
select pg_temp.check((select count(*) from my_listings_activity()) = 0 and (select count(*) from my_listings_feed()) = 0, 'someone with no pages sees nothing');
