-- Call media encryption, phase 1 (docs/E2EE_ARCHITECTURE.md §4): LiveKit frame encryption (SFrame, AES-GCM) for 1:1 calls, so the call
-- provider (LiveKit Cloud) can't read call audio or video.
--
-- The caller's phone makes a random 256-bit key for each call and hands it to the callee through call_media_keys, which only the two
-- people on that call can read. The Bucks server could in principle read the key, so this is NOT end-to-end encryption: phase 2 derives
-- the key on the phones from the MLS group exporter secret once encrypted chats exist. Nothing here reads or stores call media.
--
-- Capability: the callee's app says it can encrypt by answering with answer_call_e2ee (old builds answer with answer_call). The key is
-- accepted in the same transaction that moves the call to ANSWERED, and the caller's phone connects only after it sees ANSWERED, then
-- asks call_media_key: a key means both phones encrypt, no key means neither does. A call is never half encrypted.
--
-- Group rooms (call_rooms) are never encrypted in phase 1, and an encrypted 1:1 call can't be turned into one (anyone added could be on an
-- old build that can't decrypt). Off until settings.call_e2ee_on = 1; a missing row counts as off. Additive only: no existing function
-- changes. Safe to run more than once. Apply after calls.sql and group_calls.sql (supabase/apply_all.sh does).
set search_path = public, extensions;

insert into public.settings (key, value) values ('call_e2ee_on', 0) on conflict (key) do nothing;

create table if not exists public.call_media_keys (
  call_id     uuid primary key references public.calls on delete cascade,
  -- 32 random bytes, standard base64 (44 characters). LiveKit's key provider takes this string as its shared key.
  media_key   text not null check (media_key ~ '^[A-Za-z0-9+/]{43}=$'),
  offered_by  uuid not null references public.profiles on delete cascade,
  accepted_at timestamptz,
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null default now() + interval '24 hours'
);
create index if not exists call_media_keys_expires_idx on public.call_media_keys (expires_at);

-- Never published to Realtime: the key only travels in answers to the two participants' own requests.
alter table public.call_media_keys enable row level security;
revoke all on public.call_media_keys from public, anon;
revoke insert, update, delete on public.call_media_keys from authenticated;

drop policy if exists call_media_keys_read on public.call_media_keys;
create policy call_media_keys_read on public.call_media_keys for select to authenticated
  using (expires_at > now() and exists (
    select 1 from public.calls c
     where c.id = call_media_keys.call_id and public.me() in (c.caller_id, c.callee_id) and c.status in ('RINGING', 'ANSWERED')));

create or replace function public.call_e2ee_enabled() returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select value from public.settings where key = 'call_e2ee_on'), 0) >= 1
$$;

-- Deletes keys that are past 24 hours or whose call has ended. Runs hourly under pg_cron when it is there, and on every offer.
create or replace function public.purge_call_media_keys() returns int
language plpgsql security definer set search_path = public, extensions as $$
declare n int;
begin
  delete from public.call_media_keys k
   where k.expires_at <= now()
      or not exists (select 1 from public.calls c where c.id = k.call_id and c.status in ('RINGING', 'ANSWERED'));
  get diagnostics n = row_count;
  return n;
end $$;

-- The caller offers the key for a call it has just started. {"stored": true} only when the switch is on, the call is still ringing, it
-- hasn't become a group room and this exact key is the one stored. {"stored": false} means: connect without encryption now.
create or replace function public.offer_call_key(p_call uuid, p_key text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  c public.calls;
  k public.call_media_keys;
begin
  if my is null then raise exception 'not signed in'; end if;
  if p_key is null or p_key !~ '^[A-Za-z0-9+/]{43}=$' then raise exception 'invalid call key'; end if;
  perform public.purge_call_media_keys();
  select * into c from public.calls where id = p_call for update;
  if not found or c.caller_id <> my then raise exception 'call not found'; end if;
  if not public.call_e2ee_enabled() or c.status <> 'RINGING'
     or exists (select 1 from public.call_rooms r where r.source_call_id = p_call) then
    return jsonb_build_object('stored', false);
  end if;
  insert into public.call_media_keys (call_id, media_key, offered_by) values (p_call, p_key, my)
  on conflict (call_id) do nothing;
  select * into k from public.call_media_keys where call_id = p_call;
  return jsonb_build_object('stored', k.media_key = p_key);
end $$;

-- New builds answer with this instead of answer_call. It answers the call exactly as answer_call does and, in the same transaction,
-- accepts the caller's key when there is one (switch on, key not expired, the call not turned into a group room). Returns
-- {"call": <calls row>, "media_key": <key or null>}. Idempotent: answering again returns the same key, and a call that was already
-- answered some other way (an old build on another phone) never picks up a key.
create or replace function public.answer_call_e2ee(p_call uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  c public.calls;
  k public.call_media_keys;
begin
  if my is null then raise exception 'not signed in'; end if;
  -- Lock the call first so an old build answering at the same moment can't slip in between the checks and the accept.
  select * into c from public.calls where id = p_call for update;
  if not found or c.callee_id <> my then raise exception 'call not found'; end if;
  select * into k from public.call_media_keys where call_id = p_call for update;
  if found and k.accepted_at is null and c.status = 'RINGING' and k.expires_at > now() and public.call_e2ee_enabled()
     and not exists (select 1 from public.call_rooms r where r.source_call_id = p_call) then
    update public.call_media_keys set accepted_at = now() where call_id = p_call returning * into k;
  end if;
  c := public.answer_call(p_call);
  return jsonb_build_object(
    'call', to_jsonb(c),
    'media_key', case when k.accepted_at is not null and k.expires_at > now() then k.media_key end);
end $$;

-- Either participant: the key both phones must use, or null when this call is not encrypted. Only meaningful once the call is ANSWERED
-- (the accept happens together with the answer, so after that the answer never changes).
create or replace function public.call_media_key(p_call uuid) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  c public.calls;
  v_key text;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into c from public.calls where id = p_call;
  if not found or my not in (c.caller_id, c.callee_id) then raise exception 'call not found'; end if;
  select k.media_key into v_key from public.call_media_keys k
   where k.call_id = p_call and k.accepted_at is not null and k.expires_at > now() and c.status in ('RINGING', 'ANSWERED');
  return jsonb_build_object('media_key', v_key);
end $$;

-- The key goes as soon as the call ends, however it ends (end_call, a missed-call sweep in start_call, anything else).
create or replace function public.call_media_keys_on_end() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.status in ('DECLINED', 'MISSED', 'ENDED', 'BUSY') then
    delete from public.call_media_keys where call_id = new.id;
  end if;
  return new;
end $$;
drop trigger if exists call_media_keys_end on public.calls;
create trigger call_media_keys_end after update of status on public.calls
  for each row execute function public.call_media_keys_on_end();

-- An encrypted 1:1 call can't become a group room: people added to it could be on an old build and would only hear noise.
create or replace function public.call_media_keys_no_promote() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.source_call_id is not null and exists (
    select 1 from public.call_media_keys k where k.call_id = new.source_call_id and k.accepted_at is not null and k.expires_at > now()
  ) then
    raise exception 'You can''t add people to an encrypted call yet.' using detail = 'BK_CALL_ENCRYPTED';
  end if;
  return new;
end $$;
drop trigger if exists call_media_keys_no_promote on public.call_rooms;
create trigger call_media_keys_no_promote before insert on public.call_rooms
  for each row execute function public.call_media_keys_no_promote();

do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('bucks-call-media-keys', '17 * * * *', 'select public.purge_call_media_keys()');
  end if;
end $$;

revoke execute on function public.call_e2ee_enabled(), public.purge_call_media_keys(), public.call_media_keys_on_end(),
  public.call_media_keys_no_promote() from public, anon, authenticated;
revoke execute on function public.offer_call_key(uuid, text), public.answer_call_e2ee(uuid), public.call_media_key(uuid) from public, anon;
grant execute on function public.offer_call_key(uuid, text), public.answer_call_e2ee(uuid), public.call_media_key(uuid) to authenticated;
