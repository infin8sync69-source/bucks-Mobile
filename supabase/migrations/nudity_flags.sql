-- Bucks: nudity reports and chat media bans (January 2027). Safe to run more than once; additive only.
-- Contract: docs/SOCIAL_WAVE_CONTRACT.md "Nudity reports and chat media bans". Tests: supabase/tests/nudity_flags_scenarios.sql.
--
--   1. Only people flag. A report is a recipient tapping "Report nudity" on a photo or video they received in a DIRECT or GROUP chat
--      (report_nudity). No detector files reports or counts toward a ban: the phone's blur only helps the person choose.
--   2. 3 counting reports from 3 different reporters within 90 days: a 7-day chat media ban. After a ban ends, 3 more from 3 different
--      reporters (filed after it ended, still within 90 days): 365 days, and every later ban is 365 days too. A ban staff lifted doesn't
--      count toward the escalation, and reports filed before the lift don't count again.
--   3. A report counts only when the reporter is a member of the chat and not the sender; the message has a photo or video (server-visible
--      attachment metadata); it's the reporter's first report of that message and their first counting report of that sender in 90 days;
--      the sender hasn't blocked the reporter (retaliation for being shut out); and, when the reporter has blocked the sender, the block came
--      no later than 24 hours after the message (a harassed person blocks and reports; someone who fell out later can't dig up old photos).
--   4. A ban blocks only sending photos, videos and files in DIRECT and GROUP chats (new messages, forwards, swapping an attachment in, and
--      uploads into the chat's folder). Text, voice notes and call cards still work. LISTING (shop, order, delivery) chats are never blocked.
--   5. Switch: settings.nudity_flags_on (missing row = off). While off, report_nudity is refused with BK_FEATURE_OFF and nothing is enforced.
--   6. End-to-end encryption later: nothing here reads a chat body or a file. The report carries what the reporter's phone sees (message id
--      and the media path, or the path of a copy the phone re-uploaded for review); the guard needs only "this message has a file".
--   7. Privacy: reports are never readable by anyone but staff (the ordinary reports row is the reporter's own, as today). A ban is readable
--      by the banned person only. Nothing anywhere says who reported.
set search_path = public, extensions;

insert into public.settings (key, value) values ('nudity_flags_on', 0), ('rate_nudity_reports_per_hour', 10)
on conflict (key) do nothing;

-- ---------- tables ----------

-- One row per photo, video or file message sent into a DIRECT or GROUP chat while the switch is on: the metadata a report checks, so a sender
-- who deletes a message right after sending it can still be reported. No body, no file: only that a file was sent, and its kind.
create table if not exists public.chat_media_log (
  message_id      uuid primary key,
  conversation_id uuid not null,
  sender_id       uuid not null references public.profiles on delete cascade,
  media_kind      text not null check (media_kind in ('IMAGE', 'VIDEO', 'FILE')),
  created_at      timestamptz not null default now()
);
create index if not exists chat_media_log_sender_idx on public.chat_media_log (sender_id, created_at);
alter table public.chat_media_log enable row level security;
revoke all on public.chat_media_log from anon, authenticated;

create table if not exists public.nudity_reports (
  id              uuid primary key default public.uuid_v7(),
  message_id      uuid not null,
  conversation_id uuid not null,
  sender_id       uuid not null references public.profiles on delete cascade,
  reporter_id     uuid not null references public.profiles on delete cascade,
  media_path      text not null default '' check (length(media_path) <= 300),   -- what the reporter's phone showed, or its re-uploaded copy
  detail          text not null default '' check (length(detail) <= 500),
  counts          boolean not null,
  why_not         text check (why_not in ('SWITCH_OFF', 'SAME_SENDER_90D', 'SENDER_BLOCKED_REPORTER', 'LATE_BLOCK', 'TOO_OLD', 'DURING_BAN')),
  created_at      timestamptz not null default now(),
  unique (reporter_id, message_id)
);
create index if not exists nudity_reports_sender_idx on public.nudity_reports (sender_id, created_at) where counts;
alter table public.nudity_reports enable row level security;
revoke all on public.nudity_reports from anon, authenticated;

create table if not exists public.chat_media_bans (
  id          uuid primary key default public.uuid_v7(),
  profile_id  uuid not null references public.profiles on delete cascade,
  starts_at   timestamptz not null default now(),
  ends_at     timestamptz not null,
  days        int not null check (days in (7, 365)),
  lifted_at   timestamptz,
  lifted_by   uuid references public.profiles on delete set null,
  lift_note   text not null default '' check (length(lift_note) <= 500),
  created_at  timestamptz not null default now()
);
create index if not exists chat_media_bans_profile_idx on public.chat_media_bans (profile_id, ends_at desc);
alter table public.chat_media_bans enable row level security;
drop policy if exists chat_media_bans_own on public.chat_media_bans;
create policy chat_media_bans_own on public.chat_media_bans for select to authenticated using (profile_id = (select public.me()));
revoke all on public.chat_media_bans from anon, authenticated;
grant select (id, starts_at, ends_at, days, lifted_at, created_at, profile_id) on public.chat_media_bans to authenticated;

-- ---------- helpers ----------

create or replace function public.nudity_flags_on() returns boolean language sql stable set search_path = public, extensions as $$
  select coalesce(public.setting('nudity_flags_on'), 0) >= 1
$$;

-- IMAGE, VIDEO or FILE for an attachment that carries a file, null for none, a voice note (audio) or a call card (no path).
create or replace function public.chat_media_kind(a jsonb) returns text language sql immutable set search_path = public, extensions as $$
  select case
    when a is null or jsonb_typeof(a) <> 'object' or coalesce(a ->> 'path', '') = '' then null
    when lower(coalesce(a ->> 'mime', '')) like 'audio/%' and lower(a ->> 'path') ~ '\.(m4a|aac|ogg|opus|mp3|wav|3gp|amr)$' then null
    when lower(coalesce(a ->> 'mime', '')) like 'image/%' then 'IMAGE'
    when lower(coalesce(a ->> 'mime', '')) like 'video/%' then 'VIDEO'
    else 'FILE'
  end
$$;

-- When p's current chat media ban ends (null: none, or the switch is off).
create or replace function public.chat_media_ban_until(p uuid) returns timestamptz language sql stable security definer set search_path = public, extensions as $$
  select max(b.ends_at) from chat_media_bans b
   where public.nudity_flags_on() and b.profile_id = p and b.lifted_at is null and b.ends_at > now() and b.starts_at <= now()
$$;

-- For the apps: my ban's end (null when I can send photos and videos).
create or replace function public.my_chat_media_ban() returns timestamptz language sql stable security definer set search_path = public, extensions as $$
  select public.chat_media_ban_until(public.me())
$$;

create or replace function public.chat_media_ban_error(until timestamptz) returns void language plpgsql set search_path = public, extensions as $$
begin
  raise exception 'You can''t send photos or videos in chats until %.', to_char(until at time zone 'Asia/Kolkata', 'FMDD Mon YYYY')
    using errcode = 'P0001', detail = 'MEDIA_BANNED', hint = to_char(until at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
end $$;

-- ---------- the guard: every path a file reaches a DIRECT or GROUP chat ----------

-- BEFORE INSERT OR UPDATE on messages. Insert: a new message or a forward with a file. Update: swapping a file into an old message.
create or replace function public.chat_media_guard() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare until timestamptz;
begin
  if public.chat_media_kind(new.attachment) is null or not public.nudity_flags_on() then return new; end if;
  if tg_op = 'UPDATE' and new.attachment is not distinct from old.attachment then return new; end if;
  if not exists (select 1 from conversations c where c.id = new.conversation_id and c.kind in ('DIRECT', 'GROUP')) then return new; end if;
  until := public.chat_media_ban_until(new.sender_id);
  if until is not null then perform public.chat_media_ban_error(until); end if;
  return new;
end $$;
drop trigger if exists a3_chat_media_ban on public.messages;
create trigger a3_chat_media_ban before insert or update of attachment on public.messages for each row execute function public.chat_media_guard();

-- AFTER INSERT on messages: keep the metadata a later report needs.
create or replace function public.chat_media_note() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare k text := public.chat_media_kind(new.attachment);
begin
  if k is null or not public.nudity_flags_on() then return null; end if;
  insert into chat_media_log (message_id, conversation_id, sender_id, media_kind, created_at)
  select new.id, new.conversation_id, new.sender_id, k, new.created_at
    from conversations c where c.id = new.conversation_id and c.kind in ('DIRECT', 'GROUP')
  on conflict (message_id) do nothing;
  return null;
end $$;
drop trigger if exists chat_media_note on public.messages;
create trigger chat_media_note after insert on public.messages for each row execute function public.chat_media_note();

-- Storage: no uploads into a DIRECT or GROUP chat's folder during a ban, except voice notes (by their file ending).
create or replace function public.chat_upload_banned(p_name text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select public.nudity_flags_on()
     and lower(coalesce(p_name, '')) !~ '\.(m4a|aac|ogg|opus|mp3|wav|3gp|amr)$'
     and exists (select 1 from conversations c where c.id = public.try_uuid((string_to_array(p_name, '/'))[1]) and c.kind in ('DIRECT', 'GROUP'))
     and public.chat_media_ban_until(public.me()) is not null
$$;

do $$ begin
  if to_regclass('storage.objects') is not null then
    drop policy if exists bucks_chat_media_ban_insert on storage.objects;
    drop policy if exists bucks_chat_media_ban_update on storage.objects;
    create policy bucks_chat_media_ban_insert on storage.objects as restrictive for insert to authenticated
      with check (bucket_id <> 'chat' or not public.chat_upload_banned(name));
    create policy bucks_chat_media_ban_update on storage.objects as restrictive for update to authenticated
      using (true) with check (bucket_id <> 'chat' or not public.chat_upload_banned(name));
  end if;
end $$;

-- ---------- reporting ----------

-- After a counting report: start a ban when 3 different people's counting reports since the last one ended (and within 90 days) say so.
create or replace function public.nudity_ban_check(p_sender uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare prior chat_media_bans; lifted timestamptz; since timestamptz; n int; d int;
begin
  perform pg_advisory_xact_lock(hashtextextended('nudity_ban:' || p_sender::text, 0));
  if exists (select 1 from chat_media_bans where profile_id = p_sender and lifted_at is null and ends_at > now()) then return; end if;
  select * into prior from chat_media_bans where profile_id = p_sender and lifted_at is null order by ends_at desc limit 1;
  select max(lifted_at) into lifted from chat_media_bans where profile_id = p_sender and lifted_at is not null;
  since := greatest(now() - interval '90 days', coalesce(prior.ends_at, '-infinity'::timestamptz), coalesce(lifted, '-infinity'::timestamptz));
  select count(distinct reporter_id) into n from nudity_reports where sender_id = p_sender and counts and created_at > since;
  if n < 3 then return; end if;
  d := case when prior.id is null then 7 else 365 end;
  insert into chat_media_bans (profile_id, ends_at, days) values (p_sender, now() + make_interval(days => d), d);
  insert into notifications (profile_id, kind, title, body, route) values (p_sender, 'CHAT_MEDIA_BAN',
    'You can''t send photos or videos in chats for ' || case d when 7 then '7 days' else 'a year' end,
    'People you chat with reported photos or videos you sent as nudity. Text still works. To ask for a review, go to You > Help and support.',
    'messages');
end $$;

-- "Report nudity" on a photo or video I received. p_media_path: the file as my phone showed it (the attachment path, or the path of a copy
-- my phone re-uploaded into the chat's folder for review once chats are encrypted). Returns nothing either way: whether it counted, and
-- whether a ban started, is never told to the reporter.
create or replace function public.report_nudity(p_message uuid, p_media_path text default '', p_detail text default '') returns void
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me(); m messages; conv conversations; logged chat_media_log; sender uuid; sent_at timestamptz; k text; why text;
        path text := left(coalesce(btrim(p_media_path), ''), 300);
begin
  if my is null then raise exception 'not signed in'; end if;
  if not public.nudity_flags_on() then raise exception 'Report nudity is not switched on yet' using detail = 'BK_FEATURE_OFF'; end if;
  perform rate_hit('nudity_reports');
  select * into m from messages where id = p_message;
  select * into logged from chat_media_log where message_id = p_message;
  select * into conv from conversations where id = coalesce(m.conversation_id, logged.conversation_id);
  if conv.id is null or not is_member(conv.id) then raise exception 'nothing to report: it was removed or you can''t see it'; end if;
  if conv.kind not in ('DIRECT', 'GROUP') then raise exception 'Report nudity is for photos and videos in your chats. Use Report for shop chats'; end if;
  sender := coalesce(m.sender_id, logged.sender_id); sent_at := coalesce(m.created_at, logged.created_at);
  if sender = my then raise exception 'you can''t report yourself'; end if;
  k := coalesce(case when m.deleted_at is null then chat_media_kind(m.attachment) end, logged.media_kind);
  if k is null or k not in ('IMAGE', 'VIDEO') then raise exception 'Report nudity is for photos and videos'; end if;
  if path <> '' and (string_to_array(path, '/'))[1] is distinct from conv.id::text then raise exception 'that file is not from this chat'; end if;
  if exists (select 1 from nudity_reports where reporter_id = my and message_id = p_message) then return; end if;

  why := case
    when exists (select 1 from chat_media_bans b where b.profile_id = sender and b.lifted_at is null and b.ends_at > now()) then 'DURING_BAN'
    when sent_at < now() - interval '90 days' then 'TOO_OLD'
    when exists (select 1 from blocks b where b.blocker_id = sender and b.blocked_id = my) then 'SENDER_BLOCKED_REPORTER'
    when exists (select 1 from blocks b where b.blocker_id = my and b.blocked_id = sender and b.created_at > sent_at + interval '24 hours') then 'LATE_BLOCK'
    when exists (select 1 from nudity_reports r where r.reporter_id = my and r.sender_id = sender and r.counts and r.created_at > now() - interval '90 days') then 'SAME_SENDER_90D'
  end;
  insert into nudity_reports (message_id, conversation_id, sender_id, reporter_id, media_path, detail, counts, why_not)
  values (p_message, conv.id, sender, my, path, left(coalesce(btrim(p_detail), ''), 500), why is null, why)
  on conflict (reporter_id, message_id) do nothing;
  -- The staff queue: the ordinary report, with a snapshot of what the reporter's phone sent (never the message body).
  insert into reports (reporter_id, target_kind, target_id, target_owner, reason, detail, snapshot)
  values (my, 'MESSAGE', p_message, sender, 'NUDITY', left(coalesce(btrim(p_detail), ''), 500),
          left('Nudity report from the recipient''s phone. ' || lower(k) || case when path <> '' then ' [media: ' || path || ']' else '' end, 2000))
  on conflict (reporter_id, target_kind, target_id) do nothing;
  if why is null then perform nudity_ban_check(sender); end if;
end $$;

-- Staff only: lift a person's current chat media ban (a mistaken or appealed ban). Reports filed before the lift never count again.
create or replace function public.lift_chat_media_ban(p_profile uuid, p_note text default '') returns int
language plpgsql security definer set search_path = public, extensions as $$
declare n int;
begin
  if not is_staff() then raise exception 'staff only' using errcode = '42501'; end if;
  update chat_media_bans set lifted_at = now(), lifted_by = me(), lift_note = left(coalesce(btrim(p_note), ''), 500)
   where profile_id = p_profile and lifted_at is null and ends_at > now();
  get diagnostics n = row_count;
  if n > 0 then
    insert into notifications (profile_id, kind, title, body, route) values (p_profile, 'CHAT_MEDIA_BAN',
      'You can send photos and videos in chats again', 'We reviewed your chat limit and lifted it.', 'messages');
  end if;
  return n;
end $$;

revoke execute on function public.nudity_flags_on(), public.chat_media_kind(jsonb), public.my_chat_media_ban(), public.report_nudity(uuid, text, text),
  public.lift_chat_media_ban(uuid, text) from public, anon;
grant execute on function public.nudity_flags_on(), public.chat_media_kind(jsonb), public.my_chat_media_ban(), public.report_nudity(uuid, text, text),
  public.lift_chat_media_ban(uuid, text) to authenticated;
-- chat_upload_banned runs inside a storage policy, as the uploader.
revoke execute on function public.chat_upload_banned(text) from public, anon;
grant execute on function public.chat_upload_banned(text) to authenticated;
revoke execute on function public.chat_media_ban_until(uuid), public.chat_media_ban_error(timestamptz), public.chat_media_guard(), public.chat_media_note(),
  public.nudity_ban_check(uuid) from public, anon, authenticated;
