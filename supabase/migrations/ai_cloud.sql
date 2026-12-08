-- Ask Bucks, Tier 2: Claude in the cloud, behind consent and a daily quota (docs/ai/README.md "Status", supabase/functions/assistant).
--
-- The assistant runs rules first, then the on-device model (intent_tier1.sql), and asks the `assistant` Edge Function only for questions,
-- multi-step or data-dependent requests, or when the local tiers are unsure. Only those Claude calls count against the quota.
--
-- Switches (public.settings, numeric like every other row):
--   ai_cloud_enabled        0  kill switch: 0 = the function answers "off" and the apps stay on the local tiers. Off by default.
--   ai_free_daily           5  Claude questions a day for everyone (adults who agreed to the notice).
--   ai_pro_daily           50  ... for anyone holding at least one active provider licence (billing.sql: VALID TILL ahead, not paused).
--   ai_cloud_model          1  which row of ai_models the function uses (1 = claude-sonnet-5-5). Change the model without a release:
--                                insert into public.ai_models (code, model, usd_in_per_mtok, usd_out_per_mtok, usd_cache_read_per_mtok, usd_cache_write_per_mtok)
--                                values (2, 'claude-...', ...);  update public.settings set value = 2 where key = 'ai_cloud_model';
--   ai_consent_version      1  the notice people agreed to; raise it when the notice changes and everyone is asked again.
--   ai_daily_usd_cap       25  all users together: past this many US dollars of model cost today (IST), every call answers "busy".
--   rate_assistant_per_hour 30 rate_hit('assistant'): cloud questions per person per hour, whatever their quota.
--   ai_gemini_enabled       0  Gemini (ai_models row ai_gemini_model) for the 'lite' route: one command or a short help reply, and the
--                              fallback when Claude is out of quota. Free for the person: never counted. Needs GEMINI_API_KEY on the function.
--   ai_gemini_model        10  which ai_models row the lite route uses (10 = gemini-flash-latest).
--   ai_route_vernacular     1  who answers questions written in an Indian language (or Hinglish): 1 = Claude (counted), 2 = Gemini (free).
--   rate_assistant_lite_per_hour 60  rate_hit('assistant_lite'): Gemini calls per person per hour.
--
-- Routes (the app's gate picks one, the function may move a question from 'reason' to 'lite'):
--   reason  Claude: questions, several steps, price or time limits. Counted, quota-checked.
--   lite    Gemini: lines the phone could not place (most often Indian-language lines), short help. Not counted.
--
-- The day resets at midnight Asia/Kolkata. A question counts only when Claude answered it (ai_finish with ok = true): a failed,
-- refused, screened or timed-out call costs the person nothing. Questions in flight (started in the last 3 minutes, not finished)
-- hold a place, so two parallel questions can't both use the last one.
--
-- What is kept: per call the model, token counts, cost, which tools ran and the outcome; never the question or the answer
-- (ai_calls has no text column). Consent: profile, notice version, when.
--
-- Run after intent_tier1.sql (needs billing.sql, social_safety.sql, security_hardening.sql, content_screen.sql). Re-runnable.

insert into public.settings (key, value) values
  ('ai_cloud_enabled', 0), ('ai_free_daily', 5), ('ai_pro_daily', 50), ('ai_cloud_model', 1), ('ai_consent_version', 1),
  ('ai_daily_usd_cap', 25), ('rate_assistant_per_hour', 30),
  ('ai_gemini_enabled', 0), ('ai_gemini_model', 10), ('ai_route_vernacular', 1), ('rate_assistant_lite_per_hour', 60)
on conflict (key) do nothing;

-- ---------- models and prices ----------
create table if not exists public.ai_models (
  code                      int primary key,
  provider                  text not null default 'anthropic' check (provider in ('anthropic', 'gemini')),
  model                     text not null,
  usd_in_per_mtok           numeric not null,
  usd_out_per_mtok          numeric not null,
  usd_cache_read_per_mtok   numeric not null,
  usd_cache_write_per_mtok  numeric not null   -- 5-minute cache writes (1.25 x input)
);
alter table public.ai_models enable row level security;
revoke all on public.ai_models from public, anon, authenticated;
-- Claude Sonnet 5.5 list prices (Anthropic, cached 2026-11-03): $2 in, $10 out, $0.10 cache read per million tokens.
insert into public.ai_models (code, provider, model, usd_in_per_mtok, usd_out_per_mtok, usd_cache_read_per_mtok, usd_cache_write_per_mtok)
values (1, 'anthropic', 'claude-sonnet-5-5', 2, 10, 0.10, 2.50) on conflict (code) do nothing;
-- Gemini Flash: Google's list price for the Flash tier at the time of writing ($0.30 in, $2.50 out per million tokens; no cache use
-- here). Check it against Google's pricing page and update this row: the cost log and the daily cap use it.
insert into public.ai_models (code, provider, model, usd_in_per_mtok, usd_out_per_mtok, usd_cache_read_per_mtok, usd_cache_write_per_mtok)
values (10, 'gemini', 'gemini-flash-latest', 0.30, 2.50, 0.03, 0.30) on conflict (code) do nothing;

-- ---------- consent ----------
create table if not exists public.ai_consents (
  profile_id uuid primary key references public.profiles on delete cascade,
  version    int not null,
  given_at   timestamptz not null default now()
);
alter table public.ai_consents enable row level security;
revoke all on public.ai_consents from public, anon, authenticated;

-- ---------- daily count ----------
create table if not exists public.ai_usage (
  profile_id uuid not null references public.profiles on delete cascade,
  day        date not null,
  count      int not null default 0 check (count >= 0),
  primary key (profile_id, day)
);
alter table public.ai_usage enable row level security;
revoke all on public.ai_usage from public, anon, authenticated;
grant select on public.ai_usage to authenticated;
drop policy if exists ai_usage_own on public.ai_usage;
create policy ai_usage_own on public.ai_usage for select to authenticated using (profile_id = public.me());

-- ---------- one row per cloud call: usage and cost, never text ----------
create table if not exists public.ai_calls (
  id                 uuid primary key default gen_random_uuid(),
  profile_id         uuid not null references public.profiles on delete cascade,
  day                date not null,
  started_at         timestamptz not null default now(),
  finished_at        timestamptz,
  status             text not null default 'PENDING' check (status in ('PENDING', 'OK', 'FAILED', 'REFUSED', 'SCREENED')),
  route              text not null default 'reason' check (route in ('reason', 'lite')),
  provider           text not null default 'anthropic',
  model              text not null,
  pro                boolean not null default false,
  input_tokens       int not null default 0,
  output_tokens      int not null default 0,
  cache_read_tokens  int not null default 0,
  cache_write_tokens int not null default 0,
  rounds             int not null default 0,
  tools              text[] not null default '{}',
  cost_usd           numeric(12, 6) not null default 0
);
create index if not exists ai_calls_profile_day_idx on public.ai_calls (profile_id, day);
create index if not exists ai_calls_day_idx on public.ai_calls (day);
alter table public.ai_calls enable row level security;
revoke all on public.ai_calls from public, anon, authenticated;

-- ---------- helpers ----------
create or replace function public.ai_today() returns date language sql stable set search_path = public, extensions as $$
  select (now() at time zone 'Asia/Kolkata')::date
$$;

-- True when the person holds at least one licence that is valid today (VALID TILL ahead and not paused for not renewing).
-- False while billing.sql is not applied (the live project had no billing tables on 2026-12-08): everyone gets the free count.
create or replace function public.ai_is_pro(p uuid) returns boolean language plpgsql stable security definer set search_path = public, extensions as $$
declare r boolean;
begin
  if to_regclass('public.billing_licences') is null then return false; end if;
  execute 'select exists (select 1 from public.billing_licences b where b.owner_id = $1 and b.valid_till > now() and not b.held)' into r using p;
  return r;
end $$;

create or replace function public.ai_limit_for(p uuid) returns int language sql stable security definer set search_path = public, extensions as $$
  select (case when ai_is_pro(p) then coalesce(setting('ai_pro_daily'), 50) else coalesce(setting('ai_free_daily'), 5) end)::int
$$;

-- Questions used today plus those in flight (started in the last 3 minutes and not finished).
create or replace function public.ai_used_today(p uuid) returns int language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select count from ai_usage where profile_id = p and day = ai_today()), 0)
       + (select count(*)::int from ai_calls where profile_id = p and day = ai_today() and route = 'reason' and status = 'PENDING'
            and started_at > now() - interval '3 minutes')
$$;

revoke execute on function public.ai_today(), public.ai_is_pro(uuid), public.ai_limit_for(uuid), public.ai_used_today(uuid) from public, anon, authenticated;

-- ---------- what the app reads ----------
-- The assistant's indicator ("3 of 5 left today"), the consent screen and the upgrade prompt.
create or replace function public.ai_quota() returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare my uuid := me(); lim int; used int;
begin
  if my is null then return jsonb_build_object('enabled', false, 'signed_in', false); end if;
  lim := ai_limit_for(my); used := least(ai_used_today(my), lim);
  return jsonb_build_object(
    'enabled', coalesce(setting('ai_cloud_enabled'), 0) >= 1,
    'gemini', coalesce(setting('ai_gemini_enabled'), 0) >= 1,
    'signed_in', true,
    'adult', not is_minor(my),
    'consent_version', coalesce(setting('ai_consent_version'), 1)::int,
    'consented', exists (select 1 from ai_consents c where c.profile_id = my and c.version >= coalesce(setting('ai_consent_version'), 1)),
    'pro', ai_is_pro(my),
    'limit', lim, 'used', used, 'remaining', greatest(lim - used, 0),
    'resets_at', ((ai_today() + 1)::timestamp at time zone 'Asia/Kolkata'));
end $$;

-- The person agrees to the cloud AI notice (version = the one they were shown). Adults only.
create or replace function public.ai_consent_give(p_version int) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me();
begin
  if my is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if is_minor(my) then raise exception 'cloud AI is for adults (18+)' using errcode = 'P0001'; end if;
  if p_version is null or p_version < coalesce(setting('ai_consent_version'), 1) then
    raise exception 'this notice has changed; read the new one' using errcode = 'P0001';
  end if;
  insert into ai_consents (profile_id, version) values (my, p_version)
  on conflict (profile_id) do update set version = excluded.version, given_at = now();
  return ai_quota();
end $$;

-- Withdrawal: as easy as giving it. The count and call log stay (they hold no text) and go with the account.
create or replace function public.ai_consent_withdraw() returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me();
begin
  if my is null then raise exception 'sign in first' using errcode = '42501'; end if;
  delete from ai_consents where profile_id = my;
  return ai_quota();
end $$;

revoke execute on function public.ai_quota(), public.ai_consent_give(int), public.ai_consent_withdraw() from public, anon;
grant execute on function public.ai_quota(), public.ai_consent_give(int), public.ai_consent_withdraw() to authenticated;

-- ---------- what the assistant function calls ----------
-- With the person's own token (so me() and rate_hit apply): every check, then a place is held for this question.
-- The route decides the model (and whether it counts):
--   p_route 'reason' -> Claude, quota-checked, counted when answered. Moved to 'lite' (Gemini, free) when the question is in an Indian
--                       language (p_vernacular) and ai_route_vernacular = 2, or when today's questions are used up (quota_out = true).
--   p_route 'lite'   -> Gemini, never counted; its own hourly rate limit.
-- Returns {status: ok | off | consent | minor | quota | busy, ...}; only 'ok' carries a call id, the route, the provider and the model.
create or replace function public.ai_begin(p_route text default 'reason', p_vernacular boolean default false) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me(); lim int; used int; m ai_models; call_id uuid; pro boolean; d date := ai_today();
        route text := coalesce(p_route, 'reason'); gemini boolean := coalesce(setting('ai_gemini_enabled'), 0) >= 1; quota_out boolean := false;
begin
  if my is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if route not in ('reason', 'lite') then raise exception 'bad route %', route using errcode = '22023'; end if;
  if coalesce(setting('ai_cloud_enabled'), 0) < 1 then return jsonb_build_object('status', 'off'); end if;
  if is_minor(my) then return jsonb_build_object('status', 'minor'); end if;
  if not exists (select 1 from ai_consents c where c.profile_id = my and c.version >= coalesce(setting('ai_consent_version'), 1)) then
    return jsonb_build_object('status', 'consent', 'consent_version', coalesce(setting('ai_consent_version'), 1)::int);
  end if;
  if route = 'reason' and coalesce(p_vernacular, false) and gemini and coalesce(setting('ai_route_vernacular'), 1) = 2 then route := 'lite'; end if;
  -- One question at a time per person decides the last place: lock today's row.
  insert into ai_usage (profile_id, day) values (my, d) on conflict do nothing;
  perform 1 from ai_usage where profile_id = my and day = d for update;
  pro := ai_is_pro(my); lim := ai_limit_for(my); used := ai_used_today(my);
  if route = 'reason' and used >= lim then
    if not gemini then
      return jsonb_build_object('status', 'quota', 'limit', lim, 'used', least(used, lim), 'remaining', 0, 'pro', pro,
                                'resets_at', ((d + 1)::timestamp at time zone 'Asia/Kolkata'));
    end if;
    route := 'lite'; quota_out := true;
  end if;
  if route = 'lite' and not gemini then return jsonb_build_object('status', 'off', 'route', route); end if;
  perform rate_hit(case when route = 'lite' then 'assistant_lite' else 'assistant' end);
  if (select coalesce(sum(cost_usd), 0) from ai_calls where day = d) >= coalesce(setting('ai_daily_usd_cap'), 25) then
    return jsonb_build_object('status', 'busy');
  end if;
  select * into m from ai_models
   where code = coalesce(setting(case when route = 'lite' then 'ai_gemini_model' else 'ai_cloud_model' end), case when route = 'lite' then 10 else 1 end)::int;
  if m.code is null then
    select * into m from ai_models where provider = case when route = 'lite' then 'gemini' else 'anthropic' end order by code limit 1;
  end if;
  if m.code is null then return jsonb_build_object('status', 'off', 'route', route); end if;
  insert into ai_calls (profile_id, day, route, provider, model, pro) values (my, d, route, m.provider, m.model, pro) returning id into call_id;
  return jsonb_build_object('status', 'ok', 'call_id', call_id, 'route', route, 'provider', m.provider, 'model', m.model, 'pro', pro,
                            'limit', lim, 'quota_out', quota_out,
                            'remaining_after', case when route = 'reason' then greatest(lim - used - 1, 0) else greatest(lim - used, 0) end,
                            'resets_at', ((d + 1)::timestamp at time zone 'Asia/Kolkata'),
                            'price', jsonb_build_object('in', m.usd_in_per_mtok, 'out', m.usd_out_per_mtok,
                                                        'cache_read', m.usd_cache_read_per_mtok, 'cache_write', m.usd_cache_write_per_mtok));
end $$;
revoke execute on function public.ai_begin(text, boolean) from public, anon;
grant execute on function public.ai_begin(text, boolean) to authenticated;

-- With the service role, after the model answered (or didn't): records usage and cost, and counts the question only when a 'reason'
-- (Claude) call ends 'OK'. Gemini ('lite') calls are logged and costed but never counted.
-- Finishing a call twice changes nothing. Returns what is left today.
create or replace function public.ai_finish(p_call uuid, p_status text, p_input int, p_output int, p_cache_read int, p_cache_write int,
                                            p_rounds int, p_tools text[], p_cost numeric) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare c ai_calls; lim int;
begin
  if p_status not in ('OK', 'FAILED', 'REFUSED', 'SCREENED') then raise exception 'bad status %', p_status; end if;
  update ai_calls set status = p_status, finished_at = now(), input_tokens = coalesce(p_input, 0), output_tokens = coalesce(p_output, 0),
         cache_read_tokens = coalesce(p_cache_read, 0), cache_write_tokens = coalesce(p_cache_write, 0), rounds = coalesce(p_rounds, 0),
         tools = coalesce(p_tools, '{}'), cost_usd = greatest(coalesce(p_cost, 0), 0)
   where id = p_call and status = 'PENDING' returning * into c;
  if c.id is null then select * into c from ai_calls where id = p_call; if c.id is null then raise exception 'no such call'; end if;
  elsif p_status = 'OK' and c.route = 'reason' then
    insert into ai_usage (profile_id, day, count) values (c.profile_id, c.day, 1)
    on conflict (profile_id, day) do update set count = ai_usage.count + 1;
  end if;
  lim := ai_limit_for(c.profile_id);
  return jsonb_build_object('limit', lim, 'remaining', greatest(lim - ai_used_today(c.profile_id), 0), 'pro', ai_is_pro(c.profile_id));
end $$;

-- With the service role: the live content filter (content_screen.sql) on a question or an answer.
create or replace function public.ai_screen(p_text text) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select screen_hit(p_text, 'ALL')
$$;

revoke execute on function public.ai_finish(uuid, text, int, int, int, int, int, text[], numeric), public.ai_screen(text) from public, anon, authenticated;
grant execute on function public.ai_finish(uuid, text, int, int, int, int, int, text[], numeric), public.ai_screen(text) to service_role;

-- Cost per day, for the owner (SQL editor):
--   select day, count(*) filter (where status = 'OK') answered, round(sum(cost_usd), 4) usd,
--          round(sum(cost_usd) / nullif(count(*) filter (where status = 'OK'), 0), 5) usd_per_answer
--   from public.ai_calls group by day order by day desc;
