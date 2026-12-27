-- Multi-party group calls, 3-way order/delivery resolution calls, and Pro consultation rooms (LiveKit SFU).
-- Extends 1:1 calls.sql without changing existing 1:1 behavior: promote_call_to_room reuses the active LiveKit room_name
-- so nobody currently on the 1:1 call disconnects when adding another participant.
-- Safe to run more than once.
set search_path = public, extensions;

create table if not exists public.call_rooms (
  id               uuid primary key default public.uuid_v7(),
  conversation_id  uuid references public.conversations on delete set null,
  order_id         uuid references public.orders on delete set null,
  source_call_id   uuid references public.calls on delete set null,
  host_id          uuid not null references public.profiles on delete cascade,
  room_name        text not null unique,
  mode             text not null default 'GROUP' check (mode in ('GROUP', 'THREE_WAY', 'CONSULT', 'STAGE')),
  kind             text not null default 'AUDIO' check (kind in ('AUDIO', 'VIDEO')),
  title            text not null default '',
  status           text not null default 'LIVE' check (status in ('SCHEDULED', 'LIVE', 'ENDED')),
  waiting_room     boolean not null default false,
  join_code        text unique,
  max_participants int not null default 12 check (max_participants between 2 and 100),
  scheduled_at     timestamptz,
  created_at       timestamptz not null default now(),
  ended_at         timestamptz
);

create table if not exists public.call_participants (
  room_id      uuid not null references public.call_rooms on delete cascade,
  profile_id   uuid not null references public.profiles on delete cascade,
  role         text not null default 'SPEAKER' check (role in ('HOST', 'COHOST', 'SPEAKER', 'LISTENER')),
  state        text not null default 'INVITED' check (state in ('INVITED', 'WAITING', 'JOINED', 'LEFT', 'DECLINED', 'REMOVED')),
  hand_raised  boolean not null default false,
  invited_by   uuid references public.profiles on delete set null,
  joined_at    timestamptz,
  left_at      timestamptz,
  created_at   timestamptz not null default now(),
  primary key (room_id, profile_id)
);

create index if not exists call_rooms_conv_live_idx on public.call_rooms (conversation_id, status, created_at desc);
create index if not exists call_rooms_source_call_idx on public.call_rooms (source_call_id);
create index if not exists call_participants_profile_idx on public.call_participants (profile_id, state, created_at desc);

alter table public.call_rooms enable row level security;
alter table public.call_participants enable row level security;
revoke all on public.call_rooms, public.call_participants from public, anon;
revoke insert, update, delete on public.call_rooms, public.call_participants from authenticated;

create or replace function public.is_in_call_room(p_room uuid, p_profile uuid default public.me())
returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (
    select 1 from public.call_participants
     where room_id = p_room and profile_id = p_profile and state <> 'REMOVED'
  ) or exists (
    select 1 from public.call_rooms
     where id = p_room and host_id = p_profile
  );
$$;
revoke execute on function public.is_in_call_room(uuid, uuid) from public, anon;
grant execute on function public.is_in_call_room(uuid, uuid) to authenticated;

drop policy if exists call_rooms_read on public.call_rooms;
create policy call_rooms_read on public.call_rooms for select to authenticated
  using (public.is_in_call_room(id, public.me()));

drop policy if exists call_participants_read on public.call_participants;
create policy call_participants_read on public.call_participants for select to authenticated
  using (profile_id = public.me() or public.is_in_call_room(room_id, public.me()));

-- Realtime delivery for live invites, joins, hand raises, and room ends.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'call_rooms') then
      alter publication supabase_realtime add table public.call_rooms;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'call_participants') then
      alter publication supabase_realtime add table public.call_participants;
    end if;
  end if;
end $$;

create or replace function public.invite_to_call_room(p_room uuid, p_invitees uuid[])
returns int
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  r public.call_rooms;
  uid uuid;
  added int := 0;
  current_n int;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into r from public.call_rooms where id = p_room for update;
  if not found or r.status = 'ENDED' then raise exception 'call room not active'; end if;
  if not exists (
    select 1 from public.call_participants
     where room_id = p_room and profile_id = my and state in ('JOINED', 'INVITED') and role in ('HOST', 'COHOST', 'SPEAKER')
  ) and r.host_id <> my then
    raise exception 'not allowed to invite to this call';
  end if;

  select count(*) into current_n from public.call_participants where room_id = p_room and state in ('INVITED', 'WAITING', 'JOINED');

  foreach uid in array coalesce(p_invitees, '{}'::uuid[]) loop
    continue when uid is null or uid = my;
    continue when exists (
      select 1 from public.blocks
       where (blocker_id = my and blocked_id = uid) or (blocker_id = uid and blocked_id = my)
    );
    if current_n >= r.max_participants then exit; end if;
    insert into public.call_participants (room_id, profile_id, role, state, invited_by)
    values (p_room, uid, case when r.mode = 'STAGE' then 'LISTENER' else 'SPEAKER' end, 'INVITED', my)
    on conflict (room_id, profile_id) do update
      set state = case when call_participants.state in ('LEFT', 'DECLINED') then 'INVITED' else call_participants.state end,
          invited_by = my,
          left_at = null
      where call_participants.state in ('LEFT', 'DECLINED');
    if found then
      added := added + 1;
      current_n := current_n + 1;
    end if;
  end loop;
  return added;
end $$;

create or replace function public.create_call_room(
  p_conversation uuid default null,
  p_kind text default 'AUDIO',
  p_mode text default 'GROUP',
  p_title text default '',
  p_invitees uuid[] default '{}',
  p_order uuid default null,
  p_waiting_room boolean default false
)
returns public.call_rooms
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  k text := upper(coalesce(p_kind, 'AUDIO'));
  m text := upper(coalesce(p_mode, 'GROUP'));
  r public.call_rooms;
  invite_list uuid[] := coalesce(p_invitees, '{}'::uuid[]);
  conv_title text := '';
begin
  if my is null then raise exception 'not signed in'; end if;
  if k not in ('AUDIO', 'VIDEO') then raise exception 'invalid call kind'; end if;
  if m not in ('GROUP', 'THREE_WAY', 'CONSULT', 'STAGE') then raise exception 'invalid call mode'; end if;

  if p_conversation is not null then
    if not exists (select 1 from public.conversation_members where conversation_id = p_conversation and profile_id = my) then
      raise exception 'conversation not found';
    end if;
    select coalesce(nullif(btrim(title), ''), '') into conv_title from public.conversations where id = p_conversation;
    if array_length(invite_list, 1) is null then
      select coalesce(array_agg(profile_id), '{}'::uuid[]) into invite_list
        from public.conversation_members
       where conversation_id = p_conversation and profile_id <> my;
    end if;
  end if;

  insert into public.call_rooms (
    conversation_id, order_id, host_id, room_name, mode, kind, title, status, waiting_room, join_code, max_participants
  ) values (
    p_conversation,
    p_order,
    my,
    'bucks-grp-' || replace(public.uuid_v7()::text, '-', ''),
    m,
    k,
    left(coalesce(nullif(btrim(p_title), ''), nullif(conv_title, ''), case when m = 'THREE_WAY' then 'Order call' else 'Group call' end), 80),
    'LIVE',
    coalesce(p_waiting_room, false),
    substr(replace(gen_random_uuid()::text, '-', ''), 1, 10),
    case when m = 'STAGE' then 100 when m = 'THREE_WAY' then 6 else 12 end
  )
  returning * into r;

  insert into public.call_participants (room_id, profile_id, role, state, invited_by, joined_at)
  values (r.id, my, 'HOST', 'JOINED', my, now());

  perform public.invite_to_call_room(r.id, invite_list);
  return r;
end $$;

-- Seamlessly upgrade an active 1:1 call into a multi-party call room reusing the exact same LiveKit room_name.
create or replace function public.promote_call_to_room(p_call uuid, p_invitees uuid[])
returns public.call_rooms
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  c public.calls;
  r public.call_rooms;
  peer uuid;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into c from public.calls where id = p_call for update;
  if not found or (c.caller_id <> my and c.callee_id <> my) then raise exception 'call not found'; end if;
  if c.status not in ('RINGING', 'ANSWERED') then raise exception 'call has ended'; end if;

  select * into r from public.call_rooms where source_call_id = p_call and status = 'LIVE' limit 1;
  if not found then
    peer := case when c.caller_id = my then c.callee_id else c.caller_id end;
    insert into public.call_rooms (
      conversation_id, source_call_id, host_id, room_name, mode, kind, title, status, join_code, max_participants
    ) values (
      c.conversation_id,
      c.id,
      my,
      c.room_name,
      'THREE_WAY',
      c.kind,
      'Group call',
      'LIVE',
      substr(replace(gen_random_uuid()::text, '-', ''), 1, 10),
      12
    )
    on conflict (room_name) do update set status = 'LIVE'
    returning * into r;

    insert into public.call_participants (room_id, profile_id, role, state, invited_by, joined_at)
    values (r.id, my, 'HOST', 'JOINED', my, now())
    on conflict (room_id, profile_id) do update set state = 'JOINED', role = 'HOST';

    insert into public.call_participants (room_id, profile_id, role, state, invited_by, joined_at)
    values (r.id, peer, 'SPEAKER', case when c.status = 'ANSWERED' then 'JOINED' else 'INVITED' end, my, case when c.status = 'ANSWERED' then now() else null end)
    on conflict (room_id, profile_id) do nothing;
  end if;

  perform public.invite_to_call_room(r.id, p_invitees);
  return r;
end $$;

create or replace function public.respond_call_room(p_room uuid, p_state text)
returns public.call_participants
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  st text := upper(coalesce(p_state, 'JOINED'));
  r public.call_rooms;
  p public.call_participants;
  active_n int;
begin
  if my is null then raise exception 'not signed in'; end if;
  if st not in ('JOINED', 'LEFT', 'DECLINED') then raise exception 'invalid participant state'; end if;
  select * into r from public.call_rooms where id = p_room for update;
  if not found then raise exception 'call room not found'; end if;
  select * into p from public.call_participants where room_id = p_room and profile_id = my for update;
  if not found or p.state = 'REMOVED' then raise exception 'not invited to this call'; end if;

  if st = 'JOINED' and r.waiting_room and p.role not in ('HOST', 'COHOST') and p.state = 'INVITED' then
    st := 'WAITING';
  end if;

  update public.call_participants
     set state = st,
         joined_at = case when st = 'JOINED' then coalesce(joined_at, now()) else joined_at end,
         left_at = case when st in ('LEFT', 'DECLINED') then now() else null end,
         hand_raised = case when st in ('LEFT', 'DECLINED') then false else hand_raised end
   where room_id = p_room and profile_id = my
   returning * into p;

  if st in ('LEFT', 'DECLINED') and r.status = 'LIVE' then
    select count(*) into active_n from public.call_participants where room_id = p_room and state in ('JOINED', 'INVITED', 'WAITING');
    if active_n = 0 then
      update public.call_rooms set status = 'ENDED', ended_at = now() where id = p_room;
    end if;
  end if;
  return p;
end $$;

create or replace function public.end_call_room(p_room uuid)
returns public.call_rooms
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  r public.call_rooms;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into r from public.call_rooms where id = p_room for update;
  if not found then raise exception 'call room not found'; end if;
  if r.host_id <> my and not exists (
    select 1 from public.call_participants where room_id = p_room and profile_id = my and role in ('HOST', 'COHOST')
  ) then
    raise exception 'only the host can end this call';
  end if;
  update public.call_rooms set status = 'ENDED', ended_at = coalesce(ended_at, now()) where id = p_room returning * into r;
  update public.call_participants set state = 'LEFT', left_at = coalesce(left_at, now()), hand_raised = false
   where room_id = p_room and state in ('JOINED', 'INVITED', 'WAITING');
  return r;
end $$;

create or replace function public.set_call_hand(p_room uuid, p_raised boolean)
returns public.call_participants
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  p public.call_participants;
begin
  if my is null then raise exception 'not signed in'; end if;
  update public.call_participants set hand_raised = coalesce(p_raised, false)
   where room_id = p_room and profile_id = my and state = 'JOINED'
   returning * into p;
  if not found then raise exception 'not in this call'; end if;
  return p;
end $$;

create or replace function public.admit_call_participant(p_room uuid, p_profile uuid, p_role text default 'SPEAKER')
returns public.call_participants
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  new_role text := upper(coalesce(p_role, 'SPEAKER'));
  p public.call_participants;
begin
  if my is null then raise exception 'not signed in'; end if;
  if new_role not in ('COHOST', 'SPEAKER', 'LISTENER') then raise exception 'invalid role'; end if;
  if not exists (
    select 1 from public.call_rooms where id = p_room and host_id = my
  ) and not exists (
    select 1 from public.call_participants where room_id = p_room and profile_id = my and role in ('HOST', 'COHOST')
  ) then
    raise exception 'only the host can admit participants';
  end if;
  update public.call_participants
     set state = 'JOINED', role = new_role, joined_at = coalesce(joined_at, now()), hand_raised = false
   where room_id = p_room and profile_id = p_profile and state in ('WAITING', 'INVITED', 'JOINED')
   returning * into p;
  if not found then raise exception 'participant not found'; end if;
  return p;
end $$;

drop trigger if exists push_call_participants on public.call_participants;
create trigger push_call_participants after insert or update of state on public.call_participants
  for each row execute function public.push_notify();

revoke execute on function
  public.invite_to_call_room(uuid, uuid[]),
  public.create_call_room(uuid, text, text, text, uuid[], uuid, boolean),
  public.promote_call_to_room(uuid, uuid[]),
  public.respond_call_room(uuid, text),
  public.end_call_room(uuid),
  public.set_call_hand(uuid, boolean),
  public.admit_call_participant(uuid, uuid, text)
from public, anon;

grant execute on function
  public.invite_to_call_room(uuid, uuid[]),
  public.create_call_room(uuid, text, text, text, uuid[], uuid, boolean),
  public.promote_call_to_room(uuid, uuid[]),
  public.respond_call_room(uuid, text),
  public.end_call_room(uuid),
  public.set_call_hand(uuid, boolean),
  public.admit_call_participant(uuid, uuid, text)
to authenticated;
