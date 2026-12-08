-- Ask Bucks live voice (docs/VOICE_LIVE.md; function supabase/functions/voice-live).
--
-- Live voice streams the person's speech to a speech-to-text service (Sarvam Saaras) and streams the spoken answer back from a
-- text-to-speech service (Sarvam Bulbul). Every turn in between is an ordinary call to the `assistant` gateway with voice = true, so
-- ai_begin (ai_cloud.sql) still decides the model, the Claude quota, the consent to cloud AI and the spend cap for that turn. This file
-- adds only what audio needs on top:
--   * its own consent (audio leaves the phone only here), adults only, on top of the cloud AI consent;
--   * a daily allowance in seconds of open session (free / with an active licence);
--   * a daily cap in rupees on speech-to-text + text-to-speech, all users together;
--   * one row per session with seconds, characters, turns, barge-ins and cost. Never audio, never a transcript.
--
-- Switches (public.settings, numeric):
--   voice_live_enabled          0  kill switch. 0 = voice_begin answers 'off' and the apps keep the on-device hands-free mode.
--   voice_consent_version       1  the live voice notice; raise it when the notice changes and everyone is asked again.
--   voice_free_daily_seconds  300  live voice a day for everyone (5 minutes of open session).
--   voice_pro_daily_seconds  1800  ... with an active provider licence (ai_is_pro).
--   voice_session_max_seconds 300  one connection; the app reconnects for more (the Edge Function wall clock is 400 s on paid plans).
--   voice_daily_inr_cap      1000  all users together, speech services only (models are capped by ai_daily_usd_cap): past it, 'busy'.
--   voice_stt_paise_per_min    49  Sarvam speech-to-text, pay as you go (₹0.49 a minute of audio sent, billed per second).
--   voice_tts_paise_per_kchar 200  Sarvam text-to-speech per 1,000 characters (Bulbul v4 Flash ₹2; Bulbul v3 is ₹3: set 300).
--   rate_voice_live_per_hour   20  rate_hit('voice_live'): new sessions per person per hour.
--
-- The day resets at midnight Asia/Kolkata (ai_today). A session that is open (in flight, or never finished because the function was
-- killed) counts as its full planned length, so two phones can't both use the last minutes.
--
-- Run after ai_cloud.sql. Re-runnable.

insert into public.settings (key, value) values
  ('voice_live_enabled', 0), ('voice_consent_version', 1), ('voice_free_daily_seconds', 300), ('voice_pro_daily_seconds', 1800),
  ('voice_session_max_seconds', 300), ('voice_daily_inr_cap', 1000), ('voice_stt_paise_per_min', 49), ('voice_tts_paise_per_kchar', 200),
  ('rate_voice_live_per_hour', 20)
on conflict (key) do nothing;

-- ---------- consent ----------
create table if not exists public.ai_voice_consents (
  profile_id uuid primary key references public.profiles on delete cascade,
  version    int not null,
  given_at   timestamptz not null default now()
);
alter table public.ai_voice_consents enable row level security;
revoke all on public.ai_voice_consents from public, anon, authenticated;

-- ---------- one row per session: amounts and cost, never audio or text ----------
create table if not exists public.ai_voice_sessions (
  id             uuid primary key default gen_random_uuid(),
  profile_id     uuid not null references public.profiles on delete cascade,
  day            date not null,
  started_at     timestamptz not null default now(),
  finished_at    timestamptz,
  status         text not null default 'OPEN' check (status in ('OPEN', 'DONE', 'FAILED')),
  pro            boolean not null default false,
  lang           text,                                   -- the language hint (kn-IN, hi-IN, ...), not what was said
  planned_s      int not null,                           -- what this session may use (held while it is open)
  open_s         int not null default 0,                 -- wall-clock seconds the session was open: what the allowance counts
  stt_s          numeric(10, 2) not null default 0,      -- seconds of audio sent to speech-to-text
  tts_chars      int not null default 0,                 -- characters sent to text-to-speech
  turns          int not null default 0,
  barge_ins      int not null default 0,
  cost_paise     int not null default 0
);
create index if not exists ai_voice_sessions_profile_day_idx on public.ai_voice_sessions (profile_id, day);
create index if not exists ai_voice_sessions_day_idx on public.ai_voice_sessions (day);
alter table public.ai_voice_sessions enable row level security;
revoke all on public.ai_voice_sessions from public, anon, authenticated;

-- ---------- helpers ----------
create or replace function public.voice_limit_for(p uuid) returns int language sql stable security definer set search_path = public, extensions as $$
  select (case when ai_is_pro(p) then coalesce(setting('voice_pro_daily_seconds'), 1800) else coalesce(setting('voice_free_daily_seconds'), 300) end)::int
$$;

-- Seconds used today: finished sessions by what they used; open ones (in flight, or never finished because the function was killed)
-- by what they were allowed.
create or replace function public.voice_used_today(p uuid) returns int language sql stable security definer set search_path = public, extensions as $$
  select coalesce(sum(case when s.status = 'OPEN' then s.planned_s else s.open_s end), 0)::int
    from ai_voice_sessions s where s.profile_id = p and s.day = ai_today()
$$;

revoke execute on function public.voice_limit_for(uuid), public.voice_used_today(uuid) from public, anon, authenticated;

-- ---------- what the app reads ----------
-- The live voice button ("4 min left today"), the voice consent screen and the upgrade prompt.
create or replace function public.voice_quota() returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare my uuid := me(); lim int; used int;
begin
  if my is null then return jsonb_build_object('enabled', false, 'signed_in', false); end if;
  lim := voice_limit_for(my); used := least(voice_used_today(my), lim);
  return jsonb_build_object(
    'enabled', coalesce(setting('voice_live_enabled'), 0) >= 1 and coalesce(setting('ai_cloud_enabled'), 0) >= 1,
    'signed_in', true,
    'adult', not is_minor(my),
    'ai_consented', exists (select 1 from ai_consents c where c.profile_id = my and c.version >= coalesce(setting('ai_consent_version'), 1)),
    'consent_version', coalesce(setting('voice_consent_version'), 1)::int,
    'consented', exists (select 1 from ai_voice_consents c where c.profile_id = my and c.version >= coalesce(setting('voice_consent_version'), 1)),
    'pro', ai_is_pro(my),
    'limit_s', lim, 'used_s', used, 'remaining_s', greatest(lim - used, 0),
    'resets_at', ((ai_today() + 1)::timestamp at time zone 'Asia/Kolkata'));
end $$;

-- The person agrees to the live voice notice. Adults only. The cloud AI notice is separate (ai_consent_give) and also needed.
create or replace function public.voice_consent_give(p_version int) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me();
begin
  if my is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if is_minor(my) then raise exception 'live voice is for adults (18+)' using errcode = 'P0001'; end if;
  if p_version is null or p_version < coalesce(setting('voice_consent_version'), 1) then
    raise exception 'this notice has changed; read the new one' using errcode = 'P0001';
  end if;
  insert into ai_voice_consents (profile_id, version) values (my, p_version)
  on conflict (profile_id) do update set version = excluded.version, given_at = now();
  return voice_quota();
end $$;

-- Withdrawal: one tap. Open sessions end at their next check (the function stops when voice_check says so).
create or replace function public.voice_consent_withdraw() returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me();
begin
  if my is null then raise exception 'sign in first' using errcode = '42501'; end if;
  delete from ai_voice_consents where profile_id = my;
  return voice_quota();
end $$;

revoke execute on function public.voice_quota(), public.voice_consent_give(int), public.voice_consent_withdraw() from public, anon;
grant execute on function public.voice_quota(), public.voice_consent_give(int), public.voice_consent_withdraw() to authenticated;

-- ---------- what the voice-live function calls ----------
-- With the person's own token (me(), rate_hit): every check, then a session is opened and its seconds are held.
-- Returns {status: ok | off | ai_consent | consent | minor | quota | busy, ...}; only 'ok' carries a session id and the seconds allowed.
-- The model side of each turn is checked again by ai_begin inside the assistant gateway (quota, ai consent, model spend cap).
create or replace function public.voice_begin(p_lang text default null) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me(); d date := ai_today(); lim int; used int; plan int; sid uuid; pro boolean;
        cap_paise numeric := coalesce(setting('voice_daily_inr_cap'), 1000) * 100;
begin
  if my is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if coalesce(setting('voice_live_enabled'), 0) < 1 or coalesce(setting('ai_cloud_enabled'), 0) < 1 then return jsonb_build_object('status', 'off'); end if;
  if is_minor(my) then return jsonb_build_object('status', 'minor'); end if;
  if not exists (select 1 from ai_consents c where c.profile_id = my and c.version >= coalesce(setting('ai_consent_version'), 1)) then
    return jsonb_build_object('status', 'ai_consent', 'consent_version', coalesce(setting('ai_consent_version'), 1)::int);
  end if;
  if not exists (select 1 from ai_voice_consents c where c.profile_id = my and c.version >= coalesce(setting('voice_consent_version'), 1)) then
    return jsonb_build_object('status', 'consent', 'consent_version', coalesce(setting('voice_consent_version'), 1)::int);
  end if;
  -- One session start at a time per person decides the last seconds: lock today's ai_usage row (ai_cloud.sql), as ai_begin does.
  insert into ai_usage (profile_id, day) values (my, d) on conflict do nothing;
  perform 1 from ai_usage where profile_id = my and day = d for update;
  pro := ai_is_pro(my); lim := voice_limit_for(my); used := voice_used_today(my);
  if used >= lim then
    return jsonb_build_object('status', 'quota', 'limit_s', lim, 'used_s', least(used, lim), 'remaining_s', 0, 'pro', pro,
                              'resets_at', ((d + 1)::timestamp at time zone 'Asia/Kolkata'));
  end if;
  perform rate_hit('voice_live');
  if (select coalesce(sum(cost_paise), 0) from ai_voice_sessions where day = d) >= cap_paise then
    return jsonb_build_object('status', 'busy');
  end if;
  plan := least(lim - used, coalesce(setting('voice_session_max_seconds'), 300)::int);
  insert into ai_voice_sessions (profile_id, day, pro, lang, planned_s)
  values (my, d, pro, left(nullif(p_lang, ''), 12), plan) returning id into sid;
  return jsonb_build_object('status', 'ok', 'session_id', sid, 'seconds', plan, 'pro', pro, 'limit_s', lim,
                            'remaining_after_s', greatest(lim - used - plan, 0),
                            'stt_paise_per_min', coalesce(setting('voice_stt_paise_per_min'), 49),
                            'tts_paise_per_kchar', coalesce(setting('voice_tts_paise_per_kchar'), 200),
                            'resets_at', ((d + 1)::timestamp at time zone 'Asia/Kolkata'));
end $$;
revoke execute on function public.voice_begin(text) from public, anon;
grant execute on function public.voice_begin(text) to authenticated;

-- With the service role, every ~30 s while a session is open: may it go on? (kill switch, consent withdrawn, global cap).
create or replace function public.voice_check(p_session uuid) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (
    select 1 from ai_voice_sessions s
     where s.id = p_session and s.status = 'OPEN'
       and coalesce(setting('voice_live_enabled'), 0) >= 1 and coalesce(setting('ai_cloud_enabled'), 0) >= 1
       and exists (select 1 from ai_voice_consents c where c.profile_id = s.profile_id and c.version >= coalesce(setting('voice_consent_version'), 1))
       and (select coalesce(sum(cost_paise), 0) from ai_voice_sessions where day = s.day) < coalesce(setting('voice_daily_inr_cap'), 1000) * 100)
$$;

-- With the service role, when the session ends: what it used. Finishing twice changes nothing. open_s never exceeds the plan.
create or replace function public.voice_finish(p_session uuid, p_status text, p_open_s int, p_stt_s numeric, p_tts_chars int,
                                               p_turns int, p_barge_ins int, p_cost_paise int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare s ai_voice_sessions; lim int;
begin
  if p_status not in ('DONE', 'FAILED') then raise exception 'bad status %', p_status; end if;
  update ai_voice_sessions set status = p_status, finished_at = now(),
         open_s = least(greatest(coalesce(p_open_s, 0), 0), planned_s), stt_s = greatest(coalesce(p_stt_s, 0), 0),
         tts_chars = greatest(coalesce(p_tts_chars, 0), 0), turns = greatest(coalesce(p_turns, 0), 0),
         barge_ins = greatest(coalesce(p_barge_ins, 0), 0), cost_paise = greatest(coalesce(p_cost_paise, 0), 0)
   where id = p_session and status = 'OPEN' returning * into s;
  if s.id is null then select * into s from ai_voice_sessions where id = p_session; if s.id is null then raise exception 'no such session'; end if; end if;
  lim := voice_limit_for(s.profile_id);
  return jsonb_build_object('limit_s', lim, 'remaining_s', greatest(lim - voice_used_today(s.profile_id), 0));
end $$;

revoke execute on function public.voice_check(uuid), public.voice_finish(uuid, text, int, numeric, int, int, int, int) from public, anon, authenticated;
grant execute on function public.voice_check(uuid), public.voice_finish(uuid, text, int, numeric, int, int, int, int) to service_role;

-- Minutes and cost per day, for the owner (SQL editor):
--   select day, count(*) sessions, round(sum(open_s) / 60.0, 1) minutes, sum(turns) turns, sum(barge_ins) barge_ins,
--          round(sum(cost_paise) / 100.0, 2) rupees, round(sum(cost_paise) / 100.0 / nullif(sum(open_s) / 60.0, 0), 2) rupees_per_min
--   from public.ai_voice_sessions group by day order by day desc;
