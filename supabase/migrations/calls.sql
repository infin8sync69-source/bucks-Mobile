-- In-app 1:1 audio & video calling signaling for Bucks Mobile (LiveKit rooms).
-- Safe to run more than once. Apply after delivery_2wheeler_pricing.sql (supabase/apply_all.sh does).
set search_path = public, extensions;

create table if not exists public.calls (
  id              uuid primary key default public.uuid_v7(),
  conversation_id uuid not null references public.conversations on delete cascade,
  caller_id       uuid not null references public.profiles on delete cascade,
  callee_id       uuid not null references public.profiles on delete cascade,
  kind            text not null default 'AUDIO' check (kind in ('AUDIO', 'VIDEO')),
  room_name       text not null unique,
  status          text not null default 'RINGING'
                  check (status in ('RINGING', 'ANSWERED', 'DECLINED', 'MISSED', 'ENDED', 'BUSY')),
  created_at      timestamptz not null default now(),
  answered_at     timestamptz,
  ended_at        timestamptz,
  check (caller_id <> callee_id)
);

create index if not exists calls_callee_ring_idx on public.calls (callee_id, status, created_at desc);
create index if not exists calls_caller_idx on public.calls (caller_id, created_at desc);

alter table public.calls enable row level security;
revoke all on public.calls from public, anon;

drop policy if exists calls_read on public.calls;
create policy calls_read on public.calls for select to authenticated
  using (caller_id = public.me() or callee_id = public.me());

-- All writes go through SECURITY DEFINER RPCs so block / membership / safety rules are enforced.
revoke insert, update, delete on public.calls from authenticated;

-- Ensure Realtime delivers call inserts/updates to both participants.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'calls') then
    alter publication supabase_realtime add table public.calls;
  end if;
end $$;

-- Start a 1:1 call inside an existing conversation (DIRECT synced chat or active LISTING chat).
create or replace function public.start_call(p_conversation uuid, p_kind text default 'AUDIO')
returns public.calls
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  k text := upper(coalesce(p_kind, 'AUDIO'));
  other uuid;
  c public.calls;
begin
  if my is null then raise exception 'not signed in'; end if;
  if k not in ('AUDIO', 'VIDEO') then raise exception 'invalid call kind'; end if;
  if not exists (select 1 from conversation_members where conversation_id = p_conversation and profile_id = my) then
    raise exception 'conversation not found';
  end if;
  select profile_id into other
    from conversation_members
   where conversation_id = p_conversation and profile_id <> my
   order by case when role = 'ADMIN' then 0 else 1 end
   limit 1;
  if other is null then raise exception 'no recipient found in this conversation'; end if;
  if exists (select 1 from blocks where (blocker_id = my and blocked_id = other) or (blocker_id = other and blocked_id = my)) then
    raise exception 'you cannot call this person';
  end if;

  -- Close stale ringing attempts from this caller older than 60s.
  update calls set status = 'MISSED', ended_at = now()
   where caller_id = my and status = 'RINGING' and created_at < now() - interval '60 seconds';

  insert into calls (conversation_id, caller_id, callee_id, kind, room_name, status)
  values (p_conversation, my, other, k, 'bucks-' || replace(public.uuid_v7()::text, '-', ''), 'RINGING')
  returning * into c;
  return c;
end $$;

create or replace function public.answer_call(p_call uuid)
returns public.calls
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  c public.calls;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into c from calls where id = p_call for update;
  if not found or c.callee_id <> my then raise exception 'call not found'; end if;
  if c.status <> 'RINGING' then raise exception 'call is already %', lower(c.status); end if;
  update calls set status = 'ANSWERED', answered_at = now() where id = p_call returning * into c;
  return c;
end $$;

create or replace function public.end_call(p_call uuid, p_status text default 'ENDED')
returns public.calls
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  st text := upper(coalesce(p_status, 'ENDED'));
  c public.calls;
begin
  if my is null then raise exception 'not signed in'; end if;
  if st not in ('DECLINED', 'MISSED', 'ENDED', 'BUSY') then st := 'ENDED'; end if;
  select * into c from calls where id = p_call for update;
  if not found or (c.caller_id <> my and c.callee_id <> my) then raise exception 'call not found'; end if;
  if c.status in ('DECLINED', 'MISSED', 'ENDED', 'BUSY') then return c; end if;
  update calls set status = st, ended_at = now() where id = p_call returning * into c;
  return c;
end $$;

revoke execute on function public.start_call(uuid, text), public.answer_call(uuid), public.end_call(uuid, text) from public, anon;
grant execute on function public.start_call(uuid, text), public.answer_call(uuid), public.end_call(uuid, text) to authenticated;
