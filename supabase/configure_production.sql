-- Bucks production configuration for Supabase project lboxctryrktwdsvywfqp.
-- Safe to re-run in the Supabase SQL Editor or via psql ($DATABASE_URL).
--
-- Prerequisites already recorded as applied (docs/backend/APPLIED_2026-12-02.md):
--   Phase 0 (trust_phase0, discovery_log, discovery_phase0)
--   Phase 1b (social_phase1b, discovery_phase1b)
--   Phase 2 (fleet_phase2)
--   Global (global_countries; IN only enabled)
--
-- After running this script, deploy the updated Edge Function:
--   supabase functions deploy notify --no-verify-jwt

set search_path = public, extensions;

-- 1. Enable Phase 1b, Phase 2 and Global client feature switches (1 = on, 0 = off).
--    `app_countries` / `ios_global` are safe while `countries` only has `IN` enabled.
insert into public.settings (key, value) values
  ('app_feed_v2', 1),
  ('app_explore_v2', 1),
  ('app_search_v2', 1),
  ('app_social_prefs', 1),
  ('app_page_sync', 1),
  ('app_person_trust', 1),
  ('app_bookings', 1),
  ('app_fleet', 1),
  ('app_countries', 1),
  ('ios_feed_v2', 1),
  ('ios_explore_v2', 1),
  ('ios_search_v2', 1),
  ('ios_sync_v2', 1),
  ('ios_person_trust', 1),
  ('ios_bookings', 1),
  ('ios_fleet', 1),
  ('ios_global', 1)
on conflict (key) do update set value = excluded.value;

-- 2. Liquid Glass UI rollout (0..100 percent of profiles, deterministic by profile id).
insert into public.settings (key, value) values
  ('glass_ui_android', 100),
  ('glass_ui_ios', 100)
on conflict (key) do update set value = excluded.value;

-- 3. Ensure pilot bypasses remain off for production traffic.
insert into public.settings (key, value) values
  ('pilot_skip_checks', 0)
on conflict (key) do update set value = excluded.value;

-- Note on feed_legacy_public:
--   Leave at 1 until older client builds have upgraded, then switch old builds to synced-only Feed:
--   update public.settings set value = 0 where key = 'feed_legacy_public';

-- 4. Push notifications for Phase 1b, Phase 2 & resilience/billing notices.
--    Filtered strictly to explicit kinds so existing triggers on messages/orders/tasks/syncs never double-send.
drop trigger if exists push_notifications_v2 on public.notifications;
create trigger push_notifications_v2
  after insert on public.notifications
  for each row
  when (new.kind in (
    'SYNC_AUTO',
    'PAGE_SYNC_REQUEST',
    'PAGE_SYNC_ACCEPTED',
    'BOOKING_OFFER',
    'BOOKING_DECLINED',
    'BOOKING_CONFIRMED',
    'BOOKING_COMPLETED',
    'BOOKING_CANCELLED',
    'ORDER_REMIND',
    'ORDER_READY',
    'ORDER_RESILIENCE',
    'LISTING_PAUSED',
    'RIDE_WAVE',
    'TASK_NUDGE',
    'PRO',
    'ASK',            -- social_wave.sql: opt-in, at most one a day
    'MOMENT_SHARE',   -- social_wave.sql
    'CHAT_MEDIA_BAN'  -- nudity_flags.sql
  ))
  execute function public.push_notify();

-- 5. Post-configuration verification snapshot (read-only).
select key, value
from public.settings
where key in (
  'glass_ui_android', 'glass_ui_ios',
  'app_feed_v2', 'app_explore_v2', 'app_search_v2', 'app_social_prefs',
  'app_page_sync', 'app_person_trust', 'app_bookings', 'app_fleet', 'app_countries',
  'ios_feed_v2', 'ios_explore_v2', 'ios_search_v2', 'ios_sync_v2',
  'ios_person_trust', 'ios_bookings', 'ios_fleet', 'ios_global',
  'feed_legacy_public', 'golive_gate', 'pilot_skip_checks'
)
order by key;

select code, name, currency, enabled from public.countries where enabled order by code;
