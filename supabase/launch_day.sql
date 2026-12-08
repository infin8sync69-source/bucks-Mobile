-- Launch day: take the live project out of pilot mode, in one transaction. Run it when real users are invited, not before: it closes
-- services that do not yet have enough nearby providers, so testers will see fewer services afterwards.
--
--   psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f supabase/launch_day.sql
--   psql "$DATABASE_URL" -X -f supabase/launch_checklist.sql        -- every row must then say ok
--
-- What the pilot changed on bucks-app (read from the live project on 2026-12-08), and the launch values this puts back:
--   min_recommendations           1 -> 7   recommendations a page needs (where the go-live gate is on; see below)
--   recommender_min_account_days  0 -> 14  how old an account must be to recommend
--   vote_min_account_days         0 -> 3   how old an account must be to vote without an order or trip
--   service_rules.mode            every service forced ON -> AUTO (opens by itself once enough providers are nearby),
--                                 Parcel OFF (its booking flow is not built). These are the values services.sql and page_types.sql seed.
-- Not touched: golive_gate stays as it is (0 = pages go live without recommendations or documents: the owner decision of 2026-12-01 in
-- migrations/launch_open_listings.sql), and min_supply, which is already at the launch values.
begin;
update public.settings set value = '7'  where key = 'min_recommendations';
update public.settings set value = '14' where key = 'recommender_min_account_days';
update public.settings set value = '3'  where key = 'vote_min_account_days';
update public.service_rules set mode = case when key = 'PARCEL' then 'OFF' else 'AUTO' end, updated_at = now()
 where mode is distinct from case when key = 'PARCEL' then 'OFF' else 'AUTO' end;
select key, mode from public.service_rules order by sort;
commit;
