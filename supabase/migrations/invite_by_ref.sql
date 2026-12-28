-- ============================================================================
-- Team / Admin / Store-Rider / Vehicle Driver Invite by Bucks ID, UUID, or QR
-- Standalone additive RPC (does NOT redefine invite(...)):
--   * Accepts 8-char Bucks ID (profiles.short_code), full UUID (profiles.id),
--     bucks:ref:<uuid>, bucks:id:<code>, or https://bucks.app/join?ref=...
--   * Enforces identical owner/role/block/active/duplicate rules as invite().
--   * Enables Name search (via existing search_people) + UUID paste/scan.
-- Safe to run more than once.
-- ============================================================================
set search_path = public, extensions;

create or replace function public.invite_by_ref(
  p_listing uuid,
  p_vehicle uuid,
  p_ref text,
  p_role text
) returns uuid
language plpgsql security definer
set search_path = public, extensions as $$
declare
  raw text := btrim(coalesce(p_ref, ''));
  tok text;
  m text[];
  invitee uuid;
  inv uuid;
  v_role text := upper(btrim(coalesce(p_role, 'ADMIN')));
begin
  if public.me() is null then raise exception 'sign in first'; end if;
  if p_listing is null and p_vehicle is null then
    raise exception 'choose a listing or vehicle';
  end if;
  if p_listing is not null and coalesce(public.listing_role(p_listing), '') <> 'OWNER' then
    raise exception 'only the owner can invite';
  end if;
  if p_vehicle is not null and coalesce(public.vehicle_role(p_vehicle), '') <> 'OWNER' then
    raise exception 'only the owner can invite';
  end if;
  if p_vehicle is not null and v_role <> 'ADMIN' then
    raise exception 'vehicles only have admins';
  end if;
  if p_listing is not null and v_role not in ('ADMIN', 'STORE_RIDER') then
    raise exception 'unknown role';
  end if;

  if raw = '' then raise exception 'enter a Bucks ID or UUID'; end if;

  m := regexp_match(raw, '[?&]ref=([A-Za-z0-9-]+)', 'i');
  if m is not null then
    tok := m[1];
  elsif raw ~* '^bucks:ref:' then
    tok := btrim(substring(raw from 11));
  elsif raw ~* '^bucks:id:' then
    tok := btrim(substring(raw from 10));
  else
    tok := raw;
  end if;
  tok := btrim(tok);

  if tok ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select id into invitee from public.profiles where id = tok::uuid and status = 'ACTIVE';
  else
    select id into invitee
      from public.profiles
     where short_code = upper(regexp_replace(tok, '[\s-]+', '', 'g'))
       and status = 'ACTIVE';
  end if;

  if invitee is null then raise exception 'no active user matches that Bucks ID or UUID'; end if;
  if invitee = public.me() then raise exception 'you already own this'; end if;
  if public.blocked_between(public.me(), invitee) then
    raise exception 'you cannot invite this person';
  end if;
  if exists (
    select 1 from public.invites
     where invitee_id = invitee
       and status = 'PENDING'
       and listing_id is not distinct from p_listing
       and vehicle_id is not distinct from p_vehicle
  ) then
    raise exception 'this person already has a pending invite';
  end if;

  begin
    insert into public.invites (listing_id, vehicle_id, inviter_id, invitee_id, role)
    values (p_listing, p_vehicle, public.me(), invitee, v_role)
    returning id into inv;
  exception when unique_violation then
    raise exception 'this person already has a pending invite';
  end;
  return inv;
end $$;

revoke execute on function public.invite_by_ref(uuid, uuid, text, text) from public, anon;
grant execute on function public.invite_by_ref(uuid, uuid, text, text) to authenticated;
