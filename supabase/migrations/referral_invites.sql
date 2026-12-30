-- ============================================================================
-- Smart Third-Party Invite & Referral Attribution Loop (Audit Phase P2)
-- Tracks role- and locality-specific WhatsApp/SMS/Telegram invites without
-- leaking inviter phone numbers or exact GPS coordinates.
-- Safe to run more than once.
-- ============================================================================
set search_path = public, extensions;

create table if not exists public.referral_invites (
  id           uuid primary key default public.uuid_v7(),
  code         text not null unique,
  inviter_id   uuid not null references public.profiles on delete cascade,
  role         text not null check (role in ('RIDER', 'DRIVER', 'BUSINESS', 'STORE_RIDER', 'SERVICE', 'GENERAL')),
  service_key  text not null default '',
  area_label   text not null default '',
  area_cell    text not null default '',
  listing_id   uuid references public.listings on delete set null,
  signups      int not null default 0,
  created_at   timestamptz not null default now()
);
create index if not exists referral_invites_inviter_idx
  on public.referral_invites (inviter_id, created_at desc);

create table if not exists public.referral_claims (
  invite_id   uuid not null references public.referral_invites on delete cascade,
  invitee_id  uuid not null references public.profiles on delete cascade,
  claimed_at  timestamptz not null default now(),
  primary key (invitee_id)
);

alter table public.referral_invites enable row level security;
alter table public.referral_claims enable row level security;
revoke all on public.referral_invites from public, anon, authenticated;
revoke all on public.referral_claims from public, anon, authenticated;

create or replace function public.create_invite_link(
  p_role text,
  p_service text default '',
  p_area text default '',
  p_lat double precision default null,
  p_lng double precision default null,
  p_listing uuid default null
) returns jsonb
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  r text := upper(btrim(coalesce(p_role, 'GENERAL')));
  c text;
  cell text := '';
  clean_area text := left(btrim(coalesce(p_area, '')), 60);
  clean_svc text := left(upper(btrim(coalesce(p_service, ''))), 30);
  inv_id uuid;
begin
  if my is null then raise exception 'sign in first'; end if;
  if r not in ('RIDER', 'DRIVER', 'BUSINESS', 'STORE_RIDER', 'SERVICE', 'GENERAL') then
    r := 'GENERAL';
  end if;
  if p_lat is not null and p_lng is not null
     and p_lat between -90 and 90 and p_lng between -180 and 180 then
    cell := round(p_lat::numeric, 2)::text || ',' || round(p_lng::numeric, 2)::text;
  end if;
  c := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
  insert into public.referral_invites (code, inviter_id, role, service_key, area_label, area_cell, listing_id)
  values (c, my, r, clean_svc, clean_area, cell, p_listing)
  returning id into inv_id;
  return jsonb_build_object(
    'id', inv_id,
    'code', c,
    'role', r,
    'area', clean_area,
    'url', 'https://play.google.com/store/apps/details?id=com.bucks.app&pcampaignid=web_share&referrer=ref%3D' || c || '%26role%3D' || r
  );
end $$;

create or replace function public.claim_invite(p_code text)
returns jsonb
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  me_row public.profiles;
  clean text := upper(btrim(coalesce(p_code, '')));
  inv public.referral_invites;
begin
  if my is null then raise exception 'sign in first'; end if;
  if clean = '' then raise exception 'enter an invite code'; end if;
  select * into me_row from public.profiles where id = my;
  if not found then raise exception 'complete your profile first'; end if;
  if not exists (select 1 from public.referral_claims where invitee_id = my)
     and me_row.created_at < now() - interval '7 days' then
    raise exception 'invite codes can only be claimed within 7 days of joining';
  end if;
  select * into inv from public.referral_invites where code = clean for update;
  if not found then raise exception 'invite code not found'; end if;
  if inv.inviter_id = my then raise exception 'cannot claim your own invite'; end if;
  insert into public.referral_claims (invite_id, invitee_id)
  values (inv.id, my)
  on conflict (invitee_id) do nothing;
  if found then
    update public.referral_invites set signups = signups + 1 where id = inv.id;
    perform public.push_note(
      inv.inviter_id,
      'INVITE_JOINED',
      'Your invite worked!',
      'Someone joined Bucks using your ' || lower(replace(inv.role, '_', ' ')) || ' invite.',
      'bucks-id'
    );
  end if;
  return jsonb_build_object(
    'role', inv.role,
    'service_key', inv.service_key,
    'area', inv.area_label,
    'listing_id', inv.listing_id
  );
end $$;

create or replace function public.my_invite_progress()
returns table (
  code text,
  role text,
  service_key text,
  area_label text,
  signups int,
  created_at timestamptz
)
language sql stable security definer
set search_path = public, extensions as $$
  select r.code, r.role, r.service_key, r.area_label, r.signups, r.created_at
    from public.referral_invites r
   where r.inviter_id = public.me()
   order by r.created_at desc
   limit 20
$$;

revoke execute on function
  public.create_invite_link(text, text, text, double precision, double precision, uuid),
  public.claim_invite(text),
  public.my_invite_progress()
from public, anon;

grant execute on function
  public.create_invite_link(text, text, text, double precision, double precision, uuid),
  public.claim_invite(text),
  public.my_invite_progress()
to authenticated;
