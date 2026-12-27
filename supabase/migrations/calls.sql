-- In-app 1:1 audio & video calling signaling for Bucks Mobile (LiveKit rooms).
-- Includes push_calls alert trigger, busy check, missed-call notifications, and chat Call Card messages.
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

-- Allow structured Call Card payloads alongside regular file attachments in messages.attachment (messages_attachment_ok).
create or replace function public.attachment_ok(j jsonb) returns boolean
language sql immutable set search_path = public, extensions as $$
  select j is null or coalesce(
    (
      jsonb_typeof(j) = 'object'
      and jsonb_typeof(j -> 'path') = 'string' and length(j ->> 'path') between 1 and 300
      and jsonb_typeof(j -> 'name') = 'string' and length(j ->> 'name') <= 300
      and jsonb_typeof(j -> 'mime') = 'string' and length(j ->> 'mime') <= 100
      and jsonb_typeof(j -> 'size') = 'number'
      and (jsonb_typeof(j -> 'width') is null or jsonb_typeof(j -> 'width') = 'number')
      and (jsonb_typeof(j -> 'height') is null or jsonb_typeof(j -> 'height') = 'number')
    )
    or (
      jsonb_typeof(j) = 'object'
      and j ->> 'type' = 'call'
      and jsonb_typeof(j -> 'call_id') = 'string' and length(j ->> 'call_id') between 1 and 80
      and (j ->> 'kind') in ('AUDIO', 'VIDEO')
      and (j ->> 'status') in ('ENDED', 'MISSED', 'DECLINED', 'BUSY')
      and case when jsonb_typeof(j -> 'duration_sec') = 'number' then (j ->> 'duration_sec')::numeric >= 0 else false end
      and jsonb_typeof(j -> 'caller_id') = 'string' and length(j ->> 'caller_id') between 1 and 80
    ), false)
$$;

-- Record a finished call as a structured Call Card message in its conversation (once per call).
create or replace function public.log_call_message(p_call public.calls, p_status text, p_ended timestamptz)
returns void
language plpgsql security definer set search_path = public, extensions as $$
declare
  is_video boolean := p_call.kind = 'VIDEO';
  kind_lbl text := case when is_video then 'Video call' else 'Voice call' end;
  kind_low text := case when is_video then 'video call' else 'voice call' end;
  dur int := case when p_status = 'ENDED' and p_call.answered_at is not null
                  then greatest(0, extract(epoch from (p_ended - p_call.answered_at))::int)
                  else 0 end;
  summary text;
  caller_name text;
begin
  summary := case p_status
    when 'ENDED' then kind_lbl || ' · ' || (dur / 60)::text || ':' || lpad((dur % 60)::text, 2, '0')
    when 'MISSED' then 'Missed ' || kind_low
    when 'DECLINED' then 'Declined ' || kind_low
    when 'BUSY' then 'Line busy · ' || kind_low
    else kind_lbl
  end;

  insert into public.messages (conversation_id, sender_id, body, attachment)
  values (
    p_call.conversation_id,
    p_call.caller_id,
    summary,
    jsonb_build_object(
      'type', 'call',
      'call_id', p_call.id,
      'kind', p_call.kind,
      'status', p_status,
      'duration_sec', dur,
      'caller_id', p_call.caller_id
    )
  );

  if p_status = 'MISSED' then
    select coalesce(nullif(btrim(name), ''), 'Someone') into caller_name
      from public.profiles where id = p_call.caller_id;
    insert into public.notifications (profile_id, kind, title, body, route)
    values (
      p_call.callee_id,
      'CALL',
      'Missed ' || kind_low,
      'From ' || coalesce(caller_name, 'Someone') || '. Tap to call back.',
      'chat/' || p_call.conversation_id
    );
  end if;
end $$;
revoke execute on function public.log_call_message(public.calls, text, timestamptz) from public, anon, authenticated;

-- Start a 1:1 call inside an existing conversation (DIRECT synced chat or active LISTING chat).
create or replace function public.start_call(p_conversation uuid, p_kind text default 'AUDIO')
returns public.calls
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  k text := upper(coalesce(p_kind, 'AUDIO'));
  other uuid;
  stale public.calls;
  c public.calls;
  now_ts timestamptz := now();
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

  -- Close stale ringing attempts involving either participant older than 60s (emitting MISSED call cards).
  for stale in
    update calls
       set status = 'MISSED', ended_at = now_ts
     where status = 'RINGING'
       and created_at < now_ts - interval '60 seconds'
       and (caller_id in (my, other) or callee_id in (my, other))
     returning *
  loop
    perform public.log_call_message(stale, 'MISSED', now_ts);
  end loop;

  -- Close abandoned ANSWERED calls (> 2h) involving either participant, or an older answered call between these same two people (> 15s),
  -- so a crashed/swiped-away app can never deadlock future calls with "busy on another call".
  for stale in
    update calls
       set status = 'ENDED', ended_at = now_ts
     where status = 'ANSWERED'
       and (
         ((caller_id in (my, other) or callee_id in (my, other)) and coalesce(answered_at, created_at) < now_ts - interval '2 hours')
         or (((caller_id = my and callee_id = other) or (caller_id = other and callee_id = my)) and coalesce(answered_at, created_at) < now_ts - interval '15 seconds')
       )
     returning *
  loop
    perform public.log_call_message(stale, 'ENDED', now_ts);
  end loop;

  -- Busy guard: don't ring someone who is already on another live call (excluding any call with the caller).
  if exists (
    select 1 from calls
     where (caller_id = other or callee_id = other)
       and caller_id <> my and callee_id <> my
       and (
         (status = 'ANSWERED' and coalesce(answered_at, created_at) >= now_ts - interval '2 hours')
         or (status = 'RINGING' and created_at >= now_ts - interval '60 seconds')
       )
  ) then
    raise exception 'This person is busy on another call.';
  end if;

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
  if c.status = 'ANSWERED' then return c; end if;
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
  end_ts timestamptz := now();
begin
  if my is null then raise exception 'not signed in'; end if;
  if st not in ('DECLINED', 'MISSED', 'ENDED', 'BUSY') then st := 'ENDED'; end if;
  select * into c from calls where id = p_call for update;
  if not found or (c.caller_id <> my and c.callee_id <> my) then raise exception 'call not found'; end if;
  if c.status in ('DECLINED', 'MISSED', 'ENDED', 'BUSY') then return c; end if;

  -- Unanswered hang-ups count as MISSED (never a 0:00 answered call).
  if c.answered_at is null and st = 'ENDED' then
    st := 'MISSED';
  end if;

  update calls set status = st, ended_at = end_ts where id = p_call returning * into c;
  perform public.log_call_message(c, st, end_ts);
  return c;
end $$;

-- Push notification trigger for incoming ringing & missed calls (supabase/functions/notify).
drop trigger if exists push_calls on public.calls;
create trigger push_calls after insert or update of status on public.calls
  for each row execute function public.push_notify();

revoke execute on function public.start_call(uuid, text), public.answer_call(uuid), public.end_call(uuid, text) from public, anon;
grant execute on function public.start_call(uuid, text), public.answer_call(uuid), public.end_call(uuid, text) to authenticated;
