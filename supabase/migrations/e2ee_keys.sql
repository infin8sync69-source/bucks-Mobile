-- Public-key directory for future end-to-end encrypted messaging (OpenMLS MIT / Vodozemac Apache-2.0).
-- Stores ONLY public identity keys and key packages — private keys NEVER leave the user's device.
-- Scoped explicitly to DIRECT and GROUP personal chats; LISTING/order chats stay readable for multi-admin shops and disputes.
-- Safe to run more than once.
set search_path = public, extensions;

create table if not exists public.e2ee_devices (
  id              uuid primary key default public.uuid_v7(),
  profile_id      uuid not null references public.profiles on delete cascade,
  device_label    text not null default '',
  protocol        text not null default 'OPENMLS_V1' check (protocol in ('OPENMLS_V1', 'VODOZEMAC_V1')),
  identity_key    text not null check (length(identity_key) between 32 and 4096),
  key_package     text not null check (length(key_package) between 32 and 16384),
  key_package_id  text not null default '',
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  unique (profile_id, identity_key)
);

create table if not exists public.conversation_e2ee (
  conversation_id uuid primary key references public.conversations on delete cascade,
  enabled         boolean not null default false,
  protocol        text not null default 'OPENMLS_V1' check (protocol in ('OPENMLS_V1', 'VODOZEMAC_V1')),
  epoch           int not null default 0 check (epoch >= 0),
  enabled_by      uuid references public.profiles on delete set null,
  enabled_at      timestamptz
);

create index if not exists e2ee_devices_profile_idx on public.e2ee_devices (profile_id, updated_at desc);

alter table public.e2ee_devices enable row level security;
alter table public.conversation_e2ee enable row level security;
revoke all on public.e2ee_devices, public.conversation_e2ee from public, anon;
revoke insert, update, delete on public.e2ee_devices, public.conversation_e2ee from authenticated;

drop policy if exists e2ee_devices_self on public.e2ee_devices;
create policy e2ee_devices_self on public.e2ee_devices for select to authenticated
  using (profile_id = public.me());

drop policy if exists conversation_e2ee_read on public.conversation_e2ee;
create policy conversation_e2ee_read on public.conversation_e2ee for select to authenticated
  using (exists (select 1 from public.conversation_members m where m.conversation_id = conversation_e2ee.conversation_id and m.profile_id = public.me()));

create or replace function public.register_e2ee_device(
  p_identity_key text,
  p_key_package text,
  p_protocol text default 'OPENMLS_V1',
  p_device_label text default '',
  p_key_package_id text default ''
)
returns public.e2ee_devices
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  proto text := upper(coalesce(p_protocol, 'OPENMLS_V1'));
  row public.e2ee_devices;
begin
  if my is null then raise exception 'not signed in'; end if;
  if proto not in ('OPENMLS_V1', 'VODOZEMAC_V1') then raise exception 'unsupported e2ee protocol'; end if;
  insert into public.e2ee_devices (profile_id, device_label, protocol, identity_key, key_package, key_package_id, updated_at)
  values (my, left(coalesce(trim(p_device_label), ''), 60), proto, trim(p_identity_key), trim(p_key_package), left(coalesce(trim(p_key_package_id), ''), 120), now())
  on conflict (profile_id, identity_key) do update
    set key_package = excluded.key_package,
        key_package_id = excluded.key_package_id,
        protocol = excluded.protocol,
        device_label = case when excluded.device_label <> '' then excluded.device_label else e2ee_devices.device_label end,
        updated_at = now()
  returning * into row;
  return row;
end $$;

create or replace function public.fetch_e2ee_key_packages(p_profiles uuid[])
returns table (
  device_id uuid,
  profile_id uuid,
  protocol text,
  identity_key text,
  key_package text,
  key_package_id text
)
language sql stable security definer set search_path = public, extensions as $$
  select d.id, d.profile_id, d.protocol, d.identity_key, d.key_package, d.key_package_id
    from public.e2ee_devices d
   where public.me() is not null
     and d.profile_id = any(coalesce(p_profiles, '{}'::uuid[]))
     and not exists (
       select 1 from public.blocks b
        where (b.blocker_id = public.me() and b.blocked_id = d.profile_id)
           or (b.blocker_id = d.profile_id and b.blocked_id = public.me())
     )
   order by d.updated_at desc;
$$;

create or replace function public.enable_conversation_e2ee(
  p_conversation uuid,
  p_protocol text default 'OPENMLS_V1'
)
returns public.conversation_e2ee
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  proto text := upper(coalesce(p_protocol, 'OPENMLS_V1'));
  conv_kind text;
  row public.conversation_e2ee;
begin
  if my is null then raise exception 'not signed in'; end if;
  if proto not in ('OPENMLS_V1', 'VODOZEMAC_V1') then raise exception 'unsupported e2ee protocol'; end if;
  select c.kind into conv_kind
    from public.conversations c
    join public.conversation_members m on m.conversation_id = c.id and m.profile_id = my
   where c.id = p_conversation;
  if conv_kind is null then raise exception 'conversation not found'; end if;
  if conv_kind = 'LISTING' then raise exception 'listing and order chats cannot enable E2EE'; end if;
  insert into public.conversation_e2ee (conversation_id, enabled, protocol, epoch, enabled_by, enabled_at)
  values (p_conversation, true, proto, 1, my, now())
  on conflict (conversation_id) do update
    set enabled = true, protocol = excluded.protocol, epoch = conversation_e2ee.epoch + 1, enabled_by = my, enabled_at = now()
  returning * into row;
  return row;
end $$;

revoke execute on function
  public.register_e2ee_device(text, text, text, text, text),
  public.fetch_e2ee_key_packages(uuid[]),
  public.enable_conversation_e2ee(uuid, text)
from public, anon;

grant execute on function
  public.register_e2ee_device(text, text, text, text, text),
  public.fetch_e2ee_key_packages(uuid[]),
  public.enable_conversation_e2ee(uuid, text)
to authenticated;
