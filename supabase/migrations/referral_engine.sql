-- ============================================================================
-- Secure Referral Engine (Attribution Only — No Rewards)
-- Supports referring by permanent user UUID (profiles.id), 8-char Bucks ID
-- (profiles.short_code), campaign invite code (referral_invites.code),
-- QR payload (bucks:ref:<uuid> / bucks:id:<code>), or join URL (?ref=...).
--
-- Security & Privacy invariants:
--   * Strictly attribution-only (no cash, points, or bonus orders granted).
--   * Direct table access revoked from public/anon/authenticated (RLS on).
--   * Immutable 1-referrer-per-account (primary key on invitee_id).
--   * Self-referral blocked; 7-day post-signup claim window enforced.
--   * Previews expose ONLY first name + initial and coarse area (never phone,
--     email, or GPS coordinates).
--   * Zero duplicate function names (extends referral_invites.sql additively).
-- ============================================================================
set search_path = public, extensions;

alter table public.referral_claims alter column invite_id drop not null;
alter table public.referral_claims add column if not exists referrer_id uuid references public.profiles on delete set null;
alter table public.referral_claims add column if not exists source text not null default 'CODE';
alter table public.referral_claims add column if not exists status text not null default 'JOINED';
alter table public.referral_claims add column if not exists qualified_at timestamptz;

create index if not exists referral_claims_referrer_idx
  on public.referral_claims (referrer_id, claimed_at desc);

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'referral_claims_source_check') then
    alter table public.referral_claims add constraint referral_claims_source_check
      check (source in ('CODE', 'UUID', 'BUCKS_ID', 'QR', 'LINK', 'MANUAL'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'referral_claims_status_check') then
    alter table public.referral_claims add constraint referral_claims_status_check
      check (status in ('JOINED', 'QUALIFIED'));
  end if;
end $$;

-- Backfill referrer_id for any existing campaign-code claims.
update public.referral_claims c
   set referrer_id = r.inviter_id
  from public.referral_invites r
 where c.invite_id = r.id
   and c.referrer_id is null;

-- Mask full names to "First L." for privacy-safe referral previews & lists.
create or replace function public.referral_safe_name(p_name text) returns text
language sql immutable set search_path = public, extensions as $$
  with parts as (
    select regexp_split_to_array(btrim(coalesce(p_name, '')), '\s+') as a
  )
  select case
    when array_length(a, 1) is null or a[1] = '' then 'Bucks member'
    when array_length(a, 1) = 1 then left(a[1], 24)
    else left(a[1], 20) || ' ' || upper(left(a[2], 1)) || '.'
  end from parts
$$;

-- Parse any user-supplied referral string into normalized lookup token + kind.
create or replace function public.resolve_referral_ref(p_ref text)
returns table (
  referrer_id uuid,
  invite_id uuid,
  ref_kind text,
  ref_role text
)
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  raw text := btrim(coalesce(p_ref, ''));
  tok text;
  m text[];
  v_uuid uuid;
  v_inv public.referral_invites;
  v_prof uuid;
begin
  if raw = '' then return; end if;

  -- Extract ?ref=<value> from share URLs if present.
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
  if tok = '' then return; end if;

  -- 1. Full 36-char UUID -> direct profiles.id lookup.
  if tok ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    v_uuid := tok::uuid;
    select id into v_prof from public.profiles where id = v_uuid limit 1;
    if v_prof is not null then
      return query select v_prof, null::uuid, 'UUID'::text, 'GENERAL'::text;
      return;
    end if;
  end if;

  -- Normalize short code (strip spaces/hyphens, uppercase).
  tok := upper(regexp_replace(tok, '[\s-]+', '', 'g'));
  if length(tok) < 6 or length(tok) > 12 then return; end if;

  -- 2. Campaign invite code (referral_invites.code).
  select * into v_inv from public.referral_invites where upper(code) = tok limit 1;
  if found then
    return query select v_inv.inviter_id, v_inv.id, 'CODE'::text, v_inv.role;
    return;
  end if;

  -- 3. Permanent 8-char Bucks ID (profiles.short_code).
  select id into v_prof from public.profiles where upper(short_code) = tok limit 1;
  if v_prof is not null then
    return query select v_prof, null::uuid, 'BUCKS_ID'::text, 'GENERAL'::text;
    return;
  end if;
end $$;

-- Privacy-safe lookup before claiming: never returns phone, email, or GPS.
create or replace function public.preview_referral(p_ref text)
returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  r record;
  p public.profiles;
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into r from public.resolve_referral_ref(p_ref) limit 1;
  if not found or r.referrer_id is null then
    return jsonb_build_object('valid', false, 'reason', 'Referral ID not found.');
  end if;
  if r.referrer_id = my then
    return jsonb_build_object('valid', false, 'reason', 'You cannot use your own referral ID.');
  end if;
  select * into p from public.profiles where id = r.referrer_id;
  if not found then
    return jsonb_build_object('valid', false, 'reason', 'Referral ID not found.');
  end if;
  return jsonb_build_object(
    'valid', true,
    'referrer_id', p.id,
    'display_name', public.referral_safe_name(p.name),
    'area', coalesce(nullif(split_part(btrim(coalesce(p.area, '')), ',', 1), ''), ''),
    'source', r.ref_kind,
    'role', r.ref_role
  );
end $$;

-- Secure attribution claim: UUID, Bucks ID, invite code, QR, or link.
-- Immutable (1 referrer per account), 7-day post-signup window, no rewards.
create or replace function public.claim_referral(
  p_ref text,
  p_source text default 'MANUAL'
) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  me_row public.profiles;
  r record;
  src text := upper(btrim(coalesce(p_source, 'MANUAL')));
  existing public.referral_claims;
  ref_prof public.profiles;
  inserted_count int := 0;
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into me_row from public.profiles where id = my;
  if not found then raise exception 'complete your profile first'; end if;

  select * into existing from public.referral_claims where invitee_id = my;
  if found then
    select * into ref_prof from public.profiles where id = existing.referrer_id;
    return jsonb_build_object(
      'ok', true,
      'already_claimed', true,
      'referrer_id', existing.referrer_id,
      'display_name', public.referral_safe_name(ref_prof.name),
      'status', existing.status
    );
  end if;

  if me_row.created_at < now() - interval '7 days' then
    raise exception 'referral IDs can only be added within 7 days of joining';
  end if;

  select * into r from public.resolve_referral_ref(p_ref) limit 1;
  if not found or r.referrer_id is null then
    raise exception 'referral ID not found';
  end if;
  if r.referrer_id = my then
    raise exception 'cannot claim your own referral ID';
  end if;

  if src not in ('CODE', 'UUID', 'BUCKS_ID', 'QR', 'LINK', 'MANUAL') then
    src := r.ref_kind;
  elsif src = 'MANUAL' then
    src := r.ref_kind;
  end if;

  insert into public.referral_claims (invite_id, invitee_id, referrer_id, source, status)
  values (r.invite_id, my, r.referrer_id, src, 'JOINED')
  on conflict (invitee_id) do nothing;
  get diagnostics inserted_count = row_count;

  if inserted_count > 0 then
    if r.invite_id is not null then
      update public.referral_invites set signups = signups + 1 where id = r.invite_id;
    end if;
    perform public.push_note(
      r.referrer_id,
      'INVITE_JOINED',
      'New referral joined!',
      'Someone joined Bucks using your referral ID.',
      'referrals'
    );
  end if;

  select * into ref_prof from public.profiles where id = r.referrer_id;
  return jsonb_build_object(
    'ok', true,
    'already_claimed', (inserted_count = 0),
    'referrer_id', r.referrer_id,
    'display_name', public.referral_safe_name(ref_prof.name),
    'source', src,
    'status', 'JOINED'
  );
end $$;

-- Mark attribution QUALIFIED on referee's 1st successful order or task (no reward granted).
create or replace function public.mark_referral_qualified(p_invitee uuid)
returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if p_invitee is null then return; end if;
  update public.referral_claims
     set status = 'QUALIFIED',
         qualified_at = coalesce(qualified_at, now())
   where invitee_id = p_invitee
     and status = 'JOINED';
end $$;

create or replace function public.on_order_referral_qualify() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.status = 'DELIVERED' then
    perform public.mark_referral_qualified(new.buyer_id);
  end if;
  return null;
end $$;
drop trigger if exists zz_order_referral_qualify on public.orders;
create trigger zz_order_referral_qualify after insert or update of status on public.orders
  for each row execute function public.on_order_referral_qualify();

create or replace function public.on_task_referral_qualify() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.status in ('COMPLETED', 'PAID') then
    perform public.mark_referral_qualified(new.requester_id);
  end if;
  return null;
end $$;
drop trigger if exists zz_task_referral_qualify on public.tasks;
create trigger zz_task_referral_qualify after insert or update of status on public.tasks
  for each row execute function public.on_task_referral_qualify();

-- Privacy-safe hub summary for the signed-in user.
create or replace function public.my_referral_hub()
returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  me_row public.profiles;
  my_claim record;
  tot_joined int := 0;
  tot_qual int := 0;
  recent jsonb := '[]'::jsonb;
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into me_row from public.profiles where id = my;
  if not found then raise exception 'profile not found'; end if;

  select c.referrer_id, c.status, c.claimed_at,
         public.referral_safe_name(rp.name) as ref_name,
         coalesce(nullif(split_part(btrim(coalesce(rp.area, '')), ',', 1), ''), '') as ref_area
    into my_claim
    from public.referral_claims c
    left join public.profiles rp on rp.id = c.referrer_id
   where c.invitee_id = my
   limit 1;

  select count(*)::int,
         count(*) filter (where status = 'QUALIFIED')::int
    into tot_joined, tot_qual
    from public.referral_claims
   where referrer_id = my;

  select coalesce(jsonb_agg(row_to_json(x)), '[]'::jsonb) into recent
    from (
      select public.referral_safe_name(p.name) as display_name,
             coalesce(nullif(split_part(btrim(coalesce(p.area, '')), ',', 1), ''), '') as area,
             c.source,
             c.status,
             c.claimed_at
        from public.referral_claims c
        join public.profiles p on p.id = c.invitee_id
       where c.referrer_id = my
       order by c.claimed_at desc
       limit 25
    ) x;

  return jsonb_build_object(
    'my_uuid', me_row.id,
    'my_short_code', me_row.short_code,
    'total_joined', tot_joined,
    'total_qualified', tot_qual,
    'can_claim', (my_claim.referrer_id is null and me_row.created_at >= now() - interval '7 days'),
    'already_claimed', (my_claim.referrer_id is not null),
    'claimed_by_name', my_claim.ref_name,
    'claimed_by_area', my_claim.ref_area,
    'recent', recent
  );
end $$;

-- ---------- strict grants ----------
revoke execute on function
  public.referral_safe_name(text),
  public.resolve_referral_ref(text),
  public.mark_referral_qualified(uuid),
  public.on_order_referral_qualify(),
  public.on_task_referral_qualify()
from public, anon, authenticated;

revoke execute on function
  public.preview_referral(text),
  public.claim_referral(text, text),
  public.my_referral_hub()
from public, anon;

grant execute on function
  public.preview_referral(text),
  public.claim_referral(text, text),
  public.my_referral_hub()
to authenticated;
