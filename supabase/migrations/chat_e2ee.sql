-- End-to-end encrypted chats, Phase E1 (docs/E2EE_ARCHITECTURE.md). Builds on e2ee_keys.sql (the key directory). Additive only, and off
-- until the settings row chat_e2ee_on is 1 (a missing row counts as off). The server never sees a private key or a message's text: it
-- stores ciphertext, and orders the MLS handshake (one commit per epoch) the way an MLS Delivery Service does (RFC 9420 §16).
--
--   chat_e2ee_on            the switch. While 0: no device registers and no group starts; clients send readable text, as today, even in
--                           a chat that was encrypted before (the kill switch). Ciphertext already sent stays readable on the phones.
--   e2ee_handshakes         the MLS handshake log of each encrypted chat: Welcomes (readable only by the devices they name) and Commits.
--   conversation_e2ee       (e2ee_keys.sql) gains the MLS group id and the devices the server knows to be in the group.
--   e2ee_register_device    registers this phone's identity and key package. One phone per account in E1: registering retires the
--                           account's other devices, so a lost or replaced phone is removed from every encrypted chat by the others.
--   e2ee_start_group        starts a direct chat's group with its first Welcome. Only when every member has a registered device, i.e.
--                           runs a build that can read it. Group chats (opt-in) come in a later phase.
--   e2ee_commit             adds or removes devices (or just rotates keys) in the next epoch. A commit for a stale epoch is refused with
--                           BK_E2EE_EPOCH: the client drops its own, applies the winner's and tries again.
--   e2ee_attach_report_text a reporter attaches the text their phone decrypted to their report of an encrypted message.
--   bk_e2ee_guard           in an encrypted chat (switch on) a signed-in sender must send the envelope (body 'mls1:<base64>', nothing
--                           readable beside it: no card, no attachment); outside one, nobody may send an envelope. It runs before
--                           card_guard (triggers fire in name order), so card_guard never sees an encrypted message: the card
--                           reference travels inside the ciphertext and the phone resolves it with resolve_cards.
--   bucket chat-e2ee        encrypted attachments (AES-256-GCM on the phone, the key inside the MLS message). Opaque bytes only.
--
-- What still reads message bodies on the server (none can read an encrypted one, and none needs to):
--   card_guard (social_wave.sql)        skipped: bk_e2ee_guard refuses a card column in an encrypted chat, so card_guard returns at once.
--   guard_message (schema.sql)          compares old and new body only; bk_e2ee_edit_guard refuses edits of an encrypted message.
--   inbox() (social-extras.sql)         returns the last body: the apps show "Encrypted message" for an envelope.
--   report_preview (security_hardening) snapshots the ciphertext; e2ee_attach_report_text adds the reporter's decrypted text.
--   notify/index.ts (Edge Function)     pushes "New encrypted message" for an envelope.
--   create_plan, end_call, moment       write readable messages as the server (current_user is not 'authenticated'), so they are allowed
--   replies (server-written cards)      in an encrypted chat and stay readable to the server. Known limit (docs/SOCIAL_WAVE_CONTRACT.md).
-- The content screen, search and the assistant never read messages.
set search_path = public, extensions;

insert into public.settings (key, value) values ('chat_e2ee_on', 0), ('rate_e2ee_device_per_hour', 20), ('rate_e2ee_commit_per_hour', 120)
on conflict (key) do nothing;

-- ---------- group state on the conversation ----------
alter table public.conversation_e2ee add column if not exists mls_group_id text check (mls_group_id is null or length(mls_group_id) between 8 and 200);
alter table public.conversation_e2ee add column if not exists mls_devices uuid[] not null default '{}';

-- ---------- the handshake log ----------
create table if not exists public.e2ee_handshakes (
  id              uuid primary key default public.uuid_v7(),
  conversation_id uuid not null references public.conversations on delete cascade,
  group_id        text not null check (length(group_id) between 8 and 200),
  kind            text not null check (kind in ('WELCOME', 'COMMIT')),
  -- COMMIT: the epoch it was made in (it moves the group to epoch + 1). WELCOME: the epoch the new devices join at.
  epoch           bigint not null check (epoch >= 0),
  sender_id       uuid references public.profiles on delete set null,
  sender_device   uuid,
  recipients      uuid[] not null default '{}',
  payload         text not null check (length(payload) between 16 and 262144),
  created_at      timestamptz not null default now()
);
create unique index if not exists e2ee_handshakes_one_commit on public.e2ee_handshakes (conversation_id, group_id, epoch) where kind = 'COMMIT';
create index if not exists e2ee_handshakes_conv on public.e2ee_handshakes (conversation_id, group_id, epoch);
create index if not exists e2ee_handshakes_sender on public.e2ee_handshakes (sender_id);

alter table public.e2ee_handshakes enable row level security;
revoke all on public.e2ee_handshakes from public, anon;
revoke insert, update, delete on public.e2ee_handshakes from authenticated;
grant select on public.e2ee_handshakes to authenticated;

-- Members read the commits of their chats; a Welcome only by the account whose device it names.
drop policy if exists e2ee_handshakes_read on public.e2ee_handshakes;
create policy e2ee_handshakes_read on public.e2ee_handshakes for select to authenticated using (
  public.is_member(conversation_id)
  and (kind = 'COMMIT' or exists (select 1 from public.e2ee_devices d where d.id = any(recipients) and d.profile_id = public.me())));

-- conversation_e2ee is read through its policy (e2ee_keys.sql); make sure the grant is there for the new columns.
grant select on public.conversation_e2ee to authenticated;

-- ---------- helpers ----------
-- True once a chat has an MLS group. enable_conversation_e2ee (e2ee_keys.sql) alone sets enabled without a group: that is not enough.
create or replace function public.e2ee_active(p_conversation uuid) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (select 1 from conversation_e2ee e where e.conversation_id = p_conversation and e.enabled and e.mls_group_id is not null)
$$;

-- A message body that is an encrypted envelope.
create or replace function public.e2ee_envelope(b text) returns boolean language sql immutable set search_path = public, extensions as $$
  select coalesce(b, '') ~ '^mls1:[A-Za-z0-9+/]+={0,2}$'
$$;

-- ---------- devices ----------
create or replace function public.e2ee_register_device(p_identity_key text, p_key_package text, p_device_label text default '')
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me(); dev public.e2ee_devices;
begin
  if my is null then raise exception 'not signed in'; end if;
  if not wave_on('chat_e2ee_on') then raise exception 'encrypted chats are not switched on yet' using detail = 'BK_FEATURE_OFF'; end if;
  perform rate_hit('e2ee_device');
  dev := register_e2ee_device(p_identity_key, p_key_package, 'OPENMLS_V1', p_device_label, '');
  -- One phone per account in E1: the others are retired, and the remaining members' phones remove them from each group.
  delete from e2ee_devices where profile_id = my and id <> dev.id;
  return dev.id;
end $$;

-- ---------- starting a direct chat's group ----------
create or replace function public.e2ee_start_group(p_conversation uuid, p_device uuid, p_group_id text, p_welcome text, p_recipients uuid[])
returns bigint language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := me();
  conv_kind text;
  cur public.conversation_e2ee;
  recips uuid[] := array(select distinct x from unnest(coalesce(p_recipients, '{}')) x where x is not null);
begin
  if my is null then raise exception 'not signed in'; end if;
  if not wave_on('chat_e2ee_on') then raise exception 'encrypted chats are not switched on yet' using detail = 'BK_FEATURE_OFF'; end if;
  select c.kind into conv_kind from conversations c where c.id = p_conversation and is_member(c.id);
  if conv_kind is null then raise exception 'conversation not found'; end if;
  if conv_kind = 'LISTING' then raise exception 'listing and order chats cannot enable E2EE'; end if;
  if conv_kind <> 'DIRECT' then raise exception 'encryption for group chats is not available yet' using detail = 'BK_FEATURE_OFF'; end if;
  if exists (select 1 from conversation_members o where o.conversation_id = p_conversation and o.profile_id <> my and blocked_between(my, o.profile_id)) then
    raise exception 'conversation not found';
  end if;
  if not exists (select 1 from e2ee_devices d where d.id = p_device and d.profile_id = my) then raise exception 'register this phone first'; end if;
  if exists (select 1 from conversation_members m where m.conversation_id = p_conversation and m.profile_id <> my
               and not exists (select 1 from e2ee_devices d where d.profile_id = m.profile_id)) then
    raise exception 'someone in this chat is not on a build that can read encrypted messages' using detail = 'BK_E2EE_PEER';
  end if;
  if p_group_id is null or length(p_group_id) not between 8 and 200 then raise exception 'bad group id'; end if;
  if p_welcome is null or length(p_welcome) not between 16 and 262144 then raise exception 'bad welcome'; end if;
  -- Every recipient is a registered device of someone in the chat (not this one), and every other member has one: nobody in the chat is
  -- on a build that couldn't read it.
  if p_device = any(recips) or cardinality(recips) = 0 or exists (
       select 1 from unnest(recips) r where not exists (
         select 1 from e2ee_devices d join conversation_members m on m.profile_id = d.profile_id and m.conversation_id = p_conversation where d.id = r)) then
    raise exception 'those devices are not in this chat';
  end if;
  if exists (select 1 from conversation_members m where m.conversation_id = p_conversation and m.profile_id <> my
               and not exists (select 1 from e2ee_devices d where d.profile_id = m.profile_id and d.id = any(recips))) then
    raise exception 'someone in this chat is not on a build that can read encrypted messages' using detail = 'BK_E2EE_PEER';
  end if;

  insert into conversation_e2ee (conversation_id, enabled) values (p_conversation, false) on conflict (conversation_id) do nothing;
  select * into cur from conversation_e2ee where conversation_id = p_conversation for update;
  -- The first group wins. A new one may replace it only once none of its devices is registered any more (every phone in it was replaced).
  if cur.mls_group_id is not null and exists (select 1 from e2ee_devices d where d.id = any(cur.mls_devices)) then
    raise exception 'this chat is already encrypted' using detail = 'BK_E2EE_EXISTS';
  end if;
  update conversation_e2ee set enabled = true, protocol = 'OPENMLS_V1', epoch = 1, mls_group_id = p_group_id,
                               mls_devices = recips || p_device, enabled_by = my, enabled_at = now()
   where conversation_id = p_conversation;
  insert into e2ee_handshakes (conversation_id, group_id, kind, epoch, sender_id, sender_device, recipients, payload)
  values (p_conversation, p_group_id, 'WELCOME', 1, my, p_device, recips, p_welcome);
  return 1;
end $$;

-- ---------- commits ----------
create or replace function public.e2ee_commit(p_conversation uuid, p_device uuid, p_group_id text, p_from_epoch bigint, p_commit text,
                                              p_welcome text default null, p_added uuid[] default '{}', p_removed uuid[] default '{}')
returns bigint language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := me();
  cur public.conversation_e2ee;
  added uuid[] := array(select distinct x from unnest(coalesce(p_added, '{}')) x where x is not null);
  removed uuid[] := array(select distinct x from unnest(coalesce(p_removed, '{}')) x where x is not null);
begin
  if my is null then raise exception 'not signed in'; end if;
  if not is_member(p_conversation) then raise exception 'conversation not found'; end if;
  if not exists (select 1 from e2ee_devices d where d.id = p_device and d.profile_id = my) then raise exception 'register this phone first'; end if;
  if p_commit is null or length(p_commit) not between 16 and 262144 then raise exception 'bad commit'; end if;
  perform rate_hit('e2ee_commit');
  select * into cur from conversation_e2ee where conversation_id = p_conversation for update;
  if cur.mls_group_id is null or cur.mls_group_id is distinct from p_group_id then
    raise exception 'that group is not this chat''s' using detail = 'BK_E2EE_EPOCH';
  end if;
  if not (p_device = any(cur.mls_devices)) then raise exception 'this phone is not in the group yet' using detail = 'BK_E2EE_NOT_IN'; end if;
  if p_from_epoch is distinct from cur.epoch::bigint then
    raise exception 'someone else changed the group first' using detail = 'BK_E2EE_EPOCH';
  end if;
  if exists (select 1 from unnest(added) a where not exists (
       select 1 from e2ee_devices d join conversation_members m on m.profile_id = d.profile_id and m.conversation_id = p_conversation where d.id = a)) then
    raise exception 'those devices are not in this chat';
  end if;
  if (cardinality(added) > 0) <> (p_welcome is not null) then raise exception 'a welcome goes with added devices, and only then'; end if;
  if p_welcome is not null and length(p_welcome) not between 16 and 262144 then raise exception 'bad welcome'; end if;
  if p_device = any(removed) then raise exception 'a phone can''t remove itself here'; end if;

  insert into e2ee_handshakes (conversation_id, group_id, kind, epoch, sender_id, sender_device, payload)
  values (p_conversation, p_group_id, 'COMMIT', p_from_epoch, my, p_device, p_commit);
  if p_welcome is not null then
    insert into e2ee_handshakes (conversation_id, group_id, kind, epoch, sender_id, sender_device, recipients, payload)
    values (p_conversation, p_group_id, 'WELCOME', p_from_epoch + 1, my, p_device, added, p_welcome);
  end if;
  update conversation_e2ee
     set epoch = epoch + 1,
         mls_devices = array(select distinct x from unnest(array(select d from unnest(mls_devices) d where not (d = any(removed))) || added) x)
   where conversation_id = p_conversation;
  return p_from_epoch + 1;
end $$;

-- ---------- reports ----------
-- report_content snapshots an encrypted message as its ciphertext, which staff can't read. The reporter's phone decrypted it, so right
-- after filing the report it attaches that text here (once, within ten minutes). It is what the reporter's phone showed, not a proof:
-- message franking (a cryptographic proof of the sender) is for a later phase. The ciphertext is kept in e2ee_original.
alter table public.reports add column if not exists e2ee_original text check (e2ee_original is null or length(e2ee_original) <= 2000);

create or replace function public.e2ee_attach_report_text(p_report uuid, p_text text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me(); r public.reports;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into r from reports where id = p_report and reporter_id = my for update;
  if not found or r.target_kind <> 'MESSAGE' then raise exception 'report not found'; end if;
  if r.e2ee_original is not null or r.created_at < now() - interval '10 minutes' then raise exception 'this report already has its text'; end if;
  if not exists (select 1 from messages m where m.id = r.target_id and e2ee_envelope(m.body)) then raise exception 'that message is not encrypted'; end if;
  update reports set e2ee_original = left(snapshot, 2000),
                     snapshot = left('Decrypted on the reporter''s phone: ' || coalesce(btrim(p_text), ''), 2000)
   where id = p_report;
end $$;

-- ---------- message guard ----------
-- Security invoker on purpose: current_user is then 'authenticated' for a phone's insert and the function owner for a message a security
-- definer function writes (plan cards, call cards, moment replies), which pass.
create or replace function public.bk_e2ee_guard() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user <> 'authenticated' then return new; end if;
  if e2ee_envelope(new.body) then
    if not e2ee_active(new.conversation_id) then raise exception 'this chat is not encrypted' using detail = 'BK_E2EE_NOT_ON'; end if;
    if new.attachment is not null or to_jsonb(new) ->> 'card' is not null then
      raise exception 'in an encrypted chat, cards and files go inside the encrypted message';
    end if;
    return new;
  end if;
  if coalesce((select value from settings where key = 'chat_e2ee_on'), 0) >= 1 and e2ee_active(new.conversation_id) then
    raise exception 'this chat is end-to-end encrypted: update Bucks to send messages here' using detail = 'BK_E2EE_REQUIRED';
  end if;
  return new;
end $$;
drop trigger if exists bk_e2ee_guard on public.messages;
create trigger bk_e2ee_guard before insert on public.messages for each row execute function public.bk_e2ee_guard();

-- An encrypted message can be deleted but not edited (E1): an edit would need a new ciphertext every phone can match to the original.
create or replace function public.bk_e2ee_edit_guard() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if current_user = 'authenticated' and e2ee_envelope(old.body) and new.deleted_at is null and new.body is distinct from old.body then
    raise exception 'an encrypted message can''t be edited; delete it and send it again';
  end if;
  return new;
end $$;
drop trigger if exists bk_e2ee_edit_guard on public.messages;
create trigger bk_e2ee_edit_guard before update on public.messages for each row execute function public.bk_e2ee_edit_guard();

-- An envelope is longer than the text inside it (base64 plus the MLS framing). hardening_platform.sql keeps the same rule; it is repeated
-- here so applying this file alone on a live project is enough.
alter table public.messages drop constraint if exists messages_body_len;
alter table public.messages add constraint messages_body_len check (length(body) <= 4000 or (body like 'mls1:%' and length(body) <= 16000)) not valid;

-- ---------- encrypted attachments ----------
-- A chat media ban (nudity_flags.sql) covers encrypted files too. The server can't see what an encrypted message carries, so the ban is
-- enforced where the file arrives: a banned person can't upload into chat-e2ee at all (every object there is an encrypted file, voice
-- notes included). plpgsql so this file still applies on a database without nudity_flags.sql; then nobody is banned.
create or replace function public.e2ee_upload_banned() returns boolean
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  if to_regprocedure('public.chat_media_ban_until(uuid)') is null then return false; end if;
  return public.chat_media_ban_until(public.me()) is not null;
end $$;
revoke all on function public.e2ee_upload_banned() from public;
grant execute on function public.e2ee_upload_banned() to authenticated;

do $$ begin
  if to_regclass('storage.objects') is not null and to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('chat-e2ee', 'chat-e2ee', false, 26214528, array['application/octet-stream'])
    on conflict (id) do update set allowed_mime_types = excluded.allowed_mime_types, file_size_limit = excluded.file_size_limit, public = false;
    drop policy if exists bucks_chat_e2ee_read on storage.objects;
    drop policy if exists bucks_chat_e2ee_insert on storage.objects;
    drop policy if exists bucks_chat_e2ee_delete on storage.objects;
    drop policy if exists bucks_chat_e2ee_media_ban on storage.objects;
    create policy bucks_chat_e2ee_media_ban on storage.objects as restrictive for insert to authenticated
      with check (bucket_id <> 'chat-e2ee' or not public.e2ee_upload_banned());
    create policy bucks_chat_e2ee_read on storage.objects for select to authenticated
      using (bucket_id = 'chat-e2ee' and public.is_member(public.try_uuid((storage.foldername(name))[1])));
    create policy bucks_chat_e2ee_insert on storage.objects for insert to authenticated
      with check (bucket_id = 'chat-e2ee' and public.e2ee_active(public.try_uuid((storage.foldername(name))[1]))
                  and public.is_member(public.try_uuid((storage.foldername(name))[1])));
    create policy bucks_chat_e2ee_delete on storage.objects for delete to authenticated
      using (bucket_id = 'chat-e2ee' and public.is_member(public.try_uuid((storage.foldername(name))[1]))
             and (select auth.jwt() ->> 'sub') in (to_jsonb(objects) ->> 'owner_id', to_jsonb(objects) ->> 'owner'));
  end if;
end $$;

-- ---------- grants ----------
revoke execute on function public.e2ee_register_device(text, text, text), public.e2ee_start_group(uuid, uuid, text, text, uuid[]),
  public.e2ee_commit(uuid, uuid, text, bigint, text, text, uuid[], uuid[]), public.e2ee_attach_report_text(uuid, text),
  public.e2ee_active(uuid), public.e2ee_envelope(text) from public, anon;
grant execute on function public.e2ee_register_device(text, text, text), public.e2ee_start_group(uuid, uuid, text, text, uuid[]),
  public.e2ee_commit(uuid, uuid, text, bigint, text, text, uuid[], uuid[]), public.e2ee_attach_report_text(uuid, text),
  public.e2ee_active(uuid), public.e2ee_envelope(text) to authenticated;
revoke execute on function public.bk_e2ee_guard(), public.bk_e2ee_edit_guard() from public, anon, authenticated;
