-- One-shot atomic live Supabase apply bundle for PR #70 (Sprints 0–5, safe to re-run).

-- Do NOT add to supabase/apply_all.sh (each individual file is already registered there).

begin;

-- ========== 1. delivery_p1.sql ==========

-- ============================================================================
-- Bucks Delivery Partner P1: Pickup & Drop Assistance
-- Covers:
--   1. Structured drop preferences on orders (handover_mode, ring_bell)
--   2. Doorstep photo proof (orders.proof_photo_url + private delivery-proofs bucket)
--   3. Return-to-shop verification (orders.return_status + private order_return_pins)
--   4. Live "Order ready at counter!" push to assigned delivery rider (trigger on READY)
--   5. Live structured rider brief (delivery_task_brief: items checklist, PREPAID/COD,
--      handover instructions, shop wait timer & thresholds, no raw phone leak)
--   6. Throttled "I'm outside!" customer ping (ping_customer_outside, 45s cooldown)
--   7. Masked in-app shop/customer coordination chat (ensure_task_chat)
--
-- Safe to run more than once. Registered after order_ring_alerts.sql in apply_all.sh.
-- ============================================================================
set search_path = public, extensions;

-- ---------- 1. additive columns ----------
alter table public.orders
  add column if not exists handover_mode text not null default 'HAND_TO_ME';
alter table public.orders drop constraint if exists orders_handover_mode_ok;
alter table public.orders add constraint orders_handover_mode_ok
  check (handover_mode in ('HAND_TO_ME', 'LEAVE_AT_DOOR', 'SECURITY'));

alter table public.orders
  add column if not exists ring_bell boolean not null default true;

alter table public.orders
  add column if not exists proof_photo_url text;

alter table public.orders
  add column if not exists return_status text;
alter table public.orders drop constraint if exists orders_return_status_ok;
alter table public.orders add constraint orders_return_status_ok
  check (return_status is null or return_status in ('RETURNING', 'RETURNED'));

alter table public.tasks
  add column if not exists outside_ping_at timestamptz;

-- ---------- 2. private return-to-shop PIN table ----------
create table if not exists public.order_return_pins (
  order_id   uuid primary key references public.orders on delete cascade,
  listing_id uuid not null references public.listings on delete cascade,
  driver_id  uuid references public.profiles on delete set null,
  pin        text not null check (pin ~ '^[0-9]{4}$'),
  created_at timestamptz not null default now()
);
alter table public.order_return_pins enable row level security;
revoke all on public.order_return_pins from public, anon, authenticated;

-- ---------- 3. private storage bucket for doorstep photo proofs ----------
do $$ begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('delivery-proofs', 'delivery-proofs', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
    on conflict (id) do nothing;

    drop policy if exists "delivery proofs write" on storage.objects;
    create policy "delivery proofs write" on storage.objects
      for insert to authenticated
      with check (bucket_id = 'delivery-proofs' and (storage.foldername(name))[1] = public.me()::text);

    drop policy if exists "delivery proofs read" on storage.objects;
    create policy "delivery proofs read" on storage.objects
      for select to authenticated
      using (
        bucket_id = 'delivery-proofs'
        and (
          (storage.foldername(name))[1] = public.me()::text
          or exists (
            select 1 from public.orders o
            where o.proof_photo_url = name
              and (o.buyer_id = public.me() or public.can_manage_listing(o.listing_id))
          )
        )
      );
  end if;
exception when others then null;
end $$;

-- ---------- 4. trigger: ring assigned rider when shop marks order READY ----------
create or replace function public.order_ready_ring_driver() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare t public.tasks; shop_name text;
begin
  if tg_op = 'UPDATE' and new.status = 'READY' and old.status is distinct from 'READY' then
    select * into t from public.tasks
     where order_id = new.id and type = 'DELIVERY' and status in ('MATCHED', 'ARRIVED') and driver_id is not null
     order by created_at desc limit 1;
    if found then
      select title into shop_name from public.listings where id = new.listing_id;
      perform public.push_note(
        t.driver_id,
        'ORDER_READY',
        'Order ready at counter!',
        coalesce(shop_name, 'The shop') || ': order #' || upper(left(new.id::text, 6)) || ' is packed and ready for pickup.',
        'home'
      );
    end if;
  end if;
  return null;
end $$;
drop trigger if exists zz_order_ready_ring_driver on public.orders;
create trigger zz_order_ready_ring_driver after update of status on public.orders
  for each row execute function public.order_ready_ring_driver();
revoke execute on function public.order_ready_ring_driver() from public, anon, authenticated;

-- ---------- 5. delivery_task_brief (structured pickup + drop sheet, no phone leak) ----------
create or replace function public.delivery_task_brief(p_task uuid) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  with ctx as (
    select t.*, o.id as oid, o.status as o_status, o.delivery_mode as o_mode,
           o.subtotal, o.delivery_fee, o.boost_fee, o.payment, o.lines,
           o.handover_mode, o.ring_bell, o.proof_photo_url, o.return_status,
           o.location_note as o_note, o.buyer_id, o.listing_id,
           l.title as shop_name, l.owner_id as shop_owner_id,
           coalesce(public.order_collect(o.id), 0) as collect_amt
      from public.tasks t
      join public.orders o on o.id = t.order_id
      join public.listings l on l.id = o.listing_id
     where t.id = p_task
       and (t.driver_id = public.me() or o.buyer_id = public.me() or public.can_manage_listing(o.listing_id))
  )
  select jsonb_build_object(
    'order_id', oid,
    'order_code', upper(left(oid::text, 6)),
    'order_status', o_status,
    'delivery_mode', o_mode,
    'is_prepaid', (collect_amt = 0),
    'collect_amount', collect_amt,
    'payment', payment,
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'name', coalesce(ln->>'name', 'Item'),
        'qty', coalesce((ln->>'qty')::int, 1),
        'note', coalesce(ln->>'note', '')
      ))
      from jsonb_array_elements(coalesce(lines, '[]'::jsonb)) ln
    ), '[]'::jsonb),
    'handover_mode', handover_mode,
    'ring_bell', ring_bell,
    'location_note', coalesce(nullif(btrim(o_note), ''), nullif(btrim(location_note), ''), ''),
    'proof_photo_url', proof_photo_url,
    'return_status', return_status,
    'arrived_at', arrived_at,
    'shop_wait_s', case when status = 'ARRIVED' and arrived_at is not null
                        then greatest(0, extract(epoch from (now() - arrived_at))::int)
                        else 0 end,
    'shop_delay_wait_s', public.dispatch_cfg('shop_delay_wait_s', 600)::int,
    'buyer_unreachable_wait_s', public.dispatch_cfg('rider_no_show_wait_s', 300)::int,
    'buyer_name', public.pname(buyer_id),
    'shop_name', coalesce(shop_name, 'Shop'),
    'listing_id', listing_id
  )
  from ctx;
$$;

-- ---------- 6. buyer structured drop instructions ----------
create or replace function public.set_drop_instructions(
  p_order uuid,
  p_handover text,
  p_ring_bell boolean default true,
  p_note text default null
) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  o public.orders;
  hm text := upper(coalesce(p_handover, 'HAND_TO_ME'));
  clean text;
begin
  if my is null then raise exception 'sign in first'; end if;
  if hm not in ('HAND_TO_ME', 'LEAVE_AT_DOOR', 'SECURITY') then
    raise exception 'choose Hand to me, Leave at door, or Security';
  end if;
  select * into o from public.orders where id = p_order for update;
  if not found or o.buyer_id <> my then raise exception 'order not found'; end if;
  if o.status not in ('PLACED', 'FINDING_RIDER', 'ACCEPTED', 'READY', 'PICKED_UP') then
    raise exception 'cannot change drop instructions now';
  end if;
  clean := case when p_note is null then o.location_note else left(btrim(p_note), 260) end;
  update public.orders
     set handover_mode = hm,
         ring_bell = coalesce(p_ring_bell, true),
         location_note = clean
   where id = o.id;
  update public.tasks
     set location_note = clean
   where order_id = o.id and status in ('SEARCHING', 'MATCHED', 'ARRIVED', 'IN_PROGRESS');
end $$;

-- ---------- 7. throttled "I'm outside" customer ping ----------
create or replace function public.ping_customer_outside(p_task uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare t public.tasks; my uuid := public.me(); o public.orders;
begin
  select * into t from public.tasks where id = p_task for update;
  if not found or t.driver_id is distinct from my or t.order_id is null then
    raise exception 'delivery not found';
  end if;
  if t.status <> 'IN_PROGRESS' then
    raise exception 'mark pickup complete first';
  end if;
  if t.outside_ping_at is not null and t.outside_ping_at > now() - interval '45 seconds' then
    raise exception 'customer was just notified — wait a few seconds before pinging again';
  end if;
  select * into o from public.orders where id = t.order_id;
  update public.tasks set outside_ping_at = now() where id = t.id;
  perform public.push_note(
    o.buyer_id,
    'ORDER_RESILIENCE',
    'Your delivery is outside!',
    coalesce(nullif(btrim(public.pname(my)), ''), 'Your rider') || ' is waiting at your gate/door for order #' || upper(left(o.id::text, 6)) || '.',
    'cloud-order/' || o.id
  );
end $$;

-- ---------- 8. doorstep photo proof ----------
create or replace function public.submit_delivery_proof(p_task uuid, p_photo_path text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare
  t public.tasks;
  my uuid := public.me();
  clean text := btrim(coalesce(p_photo_path, ''));
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into t from public.tasks where id = p_task for update;
  if not found or t.driver_id is distinct from my or t.order_id is null then
    raise exception 'delivery not found';
  end if;
  if t.status not in ('IN_PROGRESS', 'COMPLETED') then
    raise exception 'cannot attach delivery proof right now';
  end if;
  if clean = '' or clean like '%..%' or left(clean, length(my::text) + 1) <> my::text || '/' then
    raise exception 'invalid proof photo path';
  end if;
  update public.orders set proof_photo_url = left(clean, 300) where id = t.order_id;
end $$;

-- ---------- 9. return-to-shop PIN & confirmation ----------
create or replace function public.my_order_return_pin(p_order uuid) returns text
language sql stable security definer set search_path = public, extensions as $$
  select r.pin
    from public.order_return_pins r
    join public.orders o on o.id = r.order_id
   where r.order_id = p_order
     and o.return_status = 'RETURNING'
     and public.can_manage_listing(o.listing_id)
$$;

create or replace function public.confirm_delivery_return(p_order uuid, p_pin text default null) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  o public.orders;
  r public.order_return_pins;
  is_shop boolean;
  is_driver boolean;
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'order not found'; end if;
  if o.status <> 'DELIVERY_FAILED' or o.return_status <> 'RETURNING' then
    raise exception 'no return is waiting for this order';
  end if;
  select * into r from public.order_return_pins where order_id = o.id;
  is_shop := public.can_manage_listing(o.listing_id);
  is_driver := (r.driver_id is not null and r.driver_id = my);
  if not (is_shop or is_driver) then raise exception 'not allowed'; end if;
  if is_driver and not is_shop then
    if r.pin is null or btrim(coalesce(p_pin, '')) <> r.pin then
      raise exception 'wrong return PIN; ask the shopkeeper for the 4-digit return PIN';
    end if;
  end if;
  update public.orders set return_status = 'RETURNED' where id = o.id;
  delete from public.order_return_pins where order_id = o.id;
  perform public.push_note_team(
    o.listing_id,
    'ORDER_RESILIENCE',
    'Returned parcel confirmed',
    'Order #' || upper(left(o.id::text, 6)) || ' parcel is marked returned to shop.',
    'orders-for/' || o.listing_id
  );
end $$;

-- ---------- 10. masked in-app shop/customer coordination chat for active deliveries ----------
create or replace function public.ensure_task_chat(p_task uuid, p_party text default 'AUTO')
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  t public.tasks;
  o public.orders;
  l public.listings;
  want text := upper(coalesce(p_party, 'AUTO'));
  peer uuid;
  peer_name text;
  dk text;
  cid uuid;
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into t from public.tasks where id = p_task;
  if not found then raise exception 'trip not found'; end if;
  if t.driver_id is distinct from my then raise exception 'only the assigned driver can start this chat'; end if;
  if t.status not in ('MATCHED', 'ARRIVED', 'IN_PROGRESS') then raise exception 'trip is not active'; end if;

  if want = 'AUTO' then
    want := case when t.type = 'DELIVERY' and t.status in ('MATCHED', 'ARRIVED') then 'SHOP' else 'CUSTOMER' end;
  end if;

  if want = 'SHOP' and t.order_id is not null then
    select * into o from public.orders where id = t.order_id;
    select * into l from public.listings where id = o.listing_id;
    peer := l.owner_id;
    peer_name := coalesce(nullif(btrim(l.title), ''), 'Shop');
  else
    peer := t.requester_id;
    peer_name := coalesce(nullif(btrim(public.pname(t.requester_id)), ''), 'Customer');
  end if;

  if peer is null or peer = my then raise exception 'cannot open chat with yourself'; end if;
  dk := least(my, peer)::text || ':' || greatest(my, peer)::text;
  select id into cid from public.conversations where kind = 'DIRECT' and direct_key = dk limit 1;
  if cid is null then
    insert into public.conversations (kind, direct_key, created_by)
    values ('DIRECT', dk, my)
    returning id into cid;
  end if;
  insert into public.conversation_members (conversation_id, profile_id)
  values (cid, my), (cid, peer)
  on conflict do nothing;

  return jsonb_build_object(
    'conversation_id', cid,
    'peer_id', peer,
    'peer_name', peer_name,
    'party', want
  );
end $$;

-- ---------- 11. grants ----------
revoke execute on function
  public.delivery_task_brief(uuid),
  public.set_drop_instructions(uuid, text, boolean, text),
  public.ping_customer_outside(uuid),
  public.submit_delivery_proof(uuid, text),
  public.my_order_return_pin(uuid),
  public.confirm_delivery_return(uuid, text),
  public.ensure_task_chat(uuid, text)
from public, anon;

grant execute on function
  public.delivery_task_brief(uuid),
  public.set_drop_instructions(uuid, text, boolean, text),
  public.ping_customer_outside(uuid),
  public.submit_delivery_proof(uuid, text),
  public.my_order_return_pin(uuid),
  public.confirm_delivery_return(uuid, text),
  public.ensure_task_chat(uuid, text)
to authenticated;


-- ========== 2. updated mark_delivery_failed (from marketplace_resilience.sql) ==========

create or replace function public.mark_delivery_failed(p_task uuid, p_reason text default 'Customer unreachable') returns void
language plpgsql security definer set search_path = public, extensions as $$
declare t public.tasks; my uuid := public.me(); o public.orders; rpin text;
begin
  select * into t from public.tasks where id = p_task for update;
  if not found or t.driver_id is distinct from my or t.order_id is null then raise exception 'delivery not found'; end if;
  if t.status <> 'IN_PROGRESS' then raise exception 'only an active delivery can be marked failed'; end if;
  select * into o from public.orders where id = t.order_id for update;
  insert into public.task_events (task_id, driver_id, vehicle_id, event, reason) values (t.id, my, t.vehicle_id, 'MISSED', 'CUSTOMER_UNREACHABLE');
  update public.tasks set status = 'CANCELLED', cancelled_by = 'DRIVER', cancel_reason = 'RIDER_UNREACHABLE', cancel_note = left(coalesce(p_reason, ''), 200) where id = t.id;
  if found then
    rpin := public.new_pin();
    update public.orders
       set status = 'DELIVERY_FAILED',
           return_status = 'RETURNING',
           issue_flag = 'DELIVERY_FAILED',
           issue_note = left(coalesce(p_reason, 'Customer unreachable'), 200),
           resolution_actor = 'DRIVER'
     where id = o.id;
    insert into public.order_return_pins (order_id, listing_id, driver_id, pin)
    values (o.id, o.listing_id, my, rpin)
    on conflict (order_id) do update set driver_id = excluded.driver_id, pin = excluded.pin, created_at = now();
    perform public.push_note_team(o.listing_id, 'ORDER_RESILIENCE', 'Delivery failed — return parcel', 'Rider could not reach the customer. Return PIN: ' || rpin || '. Confirm handover when back.', 'orders-for/' || o.listing_id);
    perform public.push_note(o.buyer_id, 'ORDER_RESILIENCE', 'Delivery attempt failed', 'The rider could not reach you. Call the shop to arrange redelivery or pickup.', 'cloud-order/' || o.id);
  end if;
end $$;

-- ========== 3. business_profile_docs.sql ==========

-- ============================================================================
-- Business Profile Documents: show onboarding listing_documents in the business
-- Documents tab with explicit owner control: PUBLIC / ON_REQUEST / PRIVATE.
--
-- Privacy rule: NO compliance document is ever public by default. Only the
-- listing's owner/admin sees their uploaded onboarding docs here and chooses
-- whether each one should be PUBLIC, ON_REQUEST (locked until approved), or
-- PRIVATE (default, team + staff only). Sensitive ID docs are flagged.
--
-- Reuses listing_showcase_docs + showcase_path_open() + request_doc_access()
-- so private Storage RLS works automatically without duplicating files.
-- Safe to run more than once.
-- ============================================================================
set search_path = public, extensions;

create or replace function public.my_listing_uploaded_docs(p_listing uuid)
returns table (
  id uuid,
  listing_id uuid,
  doc_type text,
  label text,
  number text,
  status text,
  expires_on date,
  sensitive boolean,
  showcase_doc_id uuid,
  visibility text
)
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  if not public.can_manage_listing(p_listing) then
    raise exception 'not allowed';
  end if;
  return query
  select ld.id,
         ld.listing_id,
         ld.doc_type,
         coalesce(nullif(btrim(dt.label), ''), ld.doc_type) as label,
         ld.number,
         ld.status,
         ld.expires_on,
         (not coalesce(dt.asks_number, true)
           or upper(ld.doc_type) in ('OWNER_ID', 'ID', 'DRIVING_LICENCE', 'AADHAAR', 'PAN', 'RC', 'INSURANCE', 'PERMIT')) as sensitive,
         sd.id as showcase_doc_id,
         coalesce(sd.visibility, 'PRIVATE') as visibility
    from public.listing_documents ld
    left join public.doc_types dt on dt.key = ld.doc_type
    left join public.listing_showcase_docs sd on sd.path = ld.path
   where ld.listing_id = p_listing
   order by ld.created_at, ld.doc_type;
end $$;

create or replace function public.publish_listing_doc(
  p_listing_doc uuid,
  p_visibility text
) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare
  ld public.listing_documents;
  dt_label text;
  vis text := upper(btrim(coalesce(p_visibility, 'PRIVATE')));
  clean_title text;
  doc_kind text;
  doc_reg text;
  doc_mime text;
  doc_size int := 1024;
  ext text;
  sd_id uuid;
begin
  if vis not in ('PUBLIC', 'ON_REQUEST', 'PRIVATE') then
    raise exception 'choose Public, On request, or Private';
  end if;

  select * into ld from public.listing_documents where id = p_listing_doc for update;
  if not found or not public.can_manage_listing(ld.listing_id) then
    raise exception 'document not found';
  end if;

  -- If already linked in listing_showcase_docs, simply update visibility (fast path).
  select id into sd_id from public.listing_showcase_docs where path = ld.path for update;
  if found then
    update public.listing_showcase_docs
       set visibility = vis,
           number = coalesce(ld.number, number),
           expires_on = ld.expires_on,
           updated_at = now()
     where id = sd_id;
    return sd_id;
  end if;

  -- Keeping unshared docs PRIVATE needs no showcase row.
  if vis = 'PRIVATE' then
    return null;
  end if;

  select label into dt_label from public.doc_types where key = ld.doc_type;
  clean_title := left(coalesce(nullif(btrim(dt_label), ''), replace(initcap(lower(ld.doc_type)), '_', ' ')), 60);
  clean_title := trim(regexp_replace(clean_title, '(?i)(verified|bucks)', '', 'g'));
  if char_length(clean_title) < 2 then clean_title := 'Business document'; end if;

  doc_kind := case
    when upper(ld.doc_type) in ('GSTIN', 'GST', 'TAX') then 'TAX'
    when upper(ld.doc_type) in ('FSSAI', 'TRADE', 'TRADE_LICENCE', 'LICENCE', 'DRUG_LICENCE', 'SHOP_ACT') then 'LICENCE'
    when upper(ld.doc_type) in ('UDYAM', 'MCA', 'REGISTRATION', 'RERA', 'CERTIFICATE', 'COI') then 'REGISTRATION'
    else 'OTHER'
  end;

  doc_reg := case
    when upper(ld.doc_type) in ('GSTIN', 'GST')
         and upper(trim(coalesce(ld.number, ''))) ~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$' then 'GST'
    when upper(ld.doc_type) = 'FSSAI'
         and trim(coalesce(ld.number, '')) ~ '^[0-9]{14}$' then 'FSSAI'
    else null
  end;

  ext := lower(substring(ld.path from '\.([a-zA-Z0-9]+)$'));
  doc_mime := case ext
    when 'pdf' then 'application/pdf'
    when 'png' then 'image/png'
    when 'webp' then 'image/webp'
    else 'image/jpeg'
  end;

  begin
    if to_regclass('storage.objects') is not null then
      select least(10485760, greatest(1, coalesce((metadata->>'size')::int, 1024)))
        into doc_size
        from storage.objects
       where bucket_id = 'docs' and name = ld.path
       limit 1;
    end if;
  exception when others then
    doc_size := 1024;
  end;

  insert into public.listing_showcase_docs (
    listing_id, kind, title, issuer, number, registry,
    path, mime, size_bytes, visibility, expires_on, bucks_checked
  ) values (
    ld.listing_id, doc_kind, clean_title, '', left(coalesce(ld.number, ''), 40), doc_reg,
    ld.path, doc_mime, coalesce(doc_size, 1024), vis, ld.expires_on, false
  )
  on conflict (path) do update
    set visibility = excluded.visibility,
        updated_at = now()
  returning id into sd_id;

  return sd_id;
end $$;

revoke execute on function
  public.my_listing_uploaded_docs(uuid),
  public.publish_listing_doc(uuid, text)
from public, anon;

grant execute on function
  public.my_listing_uploaded_docs(uuid),
  public.publish_listing_doc(uuid, text)
to authenticated;


-- ========== 4. locality_readiness.sql ==========

-- ============================================================================
-- Bucks Locality Readiness & Hard Supply Truth Gates (Phase P1)
-- Enforces "Zero False Promises":
--   1. locality_readiness(lat, lng)       coarse counts + AVAILABLE / OFFLINE_NOW / NO_LOCAL_SUPPLY
--   2. shop_delivery_readiness(listing)   checkout gate for MARKETPLACE / STORE_RIDER / SHIP / PICKUP
--   3. report_supply_gap(kind, lat, lng)  logs coarse ~1 km cell demand_pings when a user hits a gap
--   4. BEFORE INSERT guards on orders and tasks (controlled by settings.enforce_supply_gates = 1):
--      - Blocks MARKETPLACE orders when 0 ACTIVE BIKE riders are registered or online in wave-2 radius.
--      - Blocks STORE_RIDER orders when no assigned store rider is online with an ACTIVE vehicle.
--      - Blocks broadcast RIDE requests (no specific picked driver) when 0 vehicles of that kind are
--        registered or online in wave-2 radius (no 180s dead spinners).
--      - Never blocks PICKUP, SHIP, or targeted ride picks (which ride_picks_resolve already checks).
--      - Never auto-substitutes Auto delivery (Autos deliver only with explicit customer consent).
--
-- Uses BEFORE INSERT triggers instead of re-defining place_order() or request_ride(), so
-- supabase/tests/run_all.sh keeps "one definition per function: ok" and this file applies cleanly
-- on live Supabase standalone. Safe to re-run.
-- ============================================================================
set search_path = public, extensions;

insert into public.settings (key, value) values
  ('enforce_supply_gates', 1)
on conflict (key) do nothing;

-- ---------- 1. locality readiness (rides + local delivery, counts only) ----------
create or replace function public.locality_readiness(
  p_lat double precision,
  p_lng double precision
) returns table (
  bikes_registered int,
  bikes_online int,
  autos_registered int,
  autos_online int,
  cabs_registered int,
  cabs_online int,
  delivery_state text,
  bike_ride_state text,
  auto_ride_state text,
  cab_ride_state text,
  delivery_radius_m int
)
language sql stable security definer
set search_path = public, extensions as $$
  with here as (
    select public.geo(p_lat, p_lng) as g,
           public.dispatch_cfg('delivery_radius_wave2_m', 6000)::double precision as del_r,
           public.dispatch_cfg('ride_radius_wave2_m', 6000)::double precision as ride_r
  ), counts as (
    select
      count(distinct p.vehicle_id) filter (where p.kind = 'BIKE' and st_dwithin(p.location, h.g, h.del_r))::int as b_reg,
      count(distinct p.profile_id) filter (where p.kind = 'BIKE' and p.online and p.updated_at > now() - interval '5 minutes' and st_dwithin(p.location, h.g, h.del_r))::int as b_on,
      count(distinct p.vehicle_id) filter (where p.kind = 'AUTO' and st_dwithin(p.location, h.g, h.ride_r))::int as a_reg,
      count(distinct p.profile_id) filter (where p.kind = 'AUTO' and p.online and p.updated_at > now() - interval '5 minutes' and st_dwithin(p.location, h.g, h.ride_r))::int as a_on,
      count(distinct p.vehicle_id) filter (where p.kind = 'CAB'  and st_dwithin(p.location, h.g, h.ride_r))::int as c_reg,
      count(distinct p.profile_id) filter (where p.kind = 'CAB'  and p.online and p.updated_at > now() - interval '5 minutes' and st_dwithin(p.location, h.g, h.ride_r))::int as c_on,
      h.del_r::int as d_rad
    from here h
    left join public.driver_presence p
      on p.location is not null
     and p.updated_at > now() - interval '14 days'
     and p.kind in ('BIKE', 'AUTO', 'CAB')
     and exists (
       select 1 from public.vehicles v
        where v.id = p.vehicle_id and v.status = 'ACTIVE'
     )
    group by h.del_r
  )
  select
    coalesce(c.b_reg, 0),
    coalesce(c.b_on, 0),
    coalesce(c.a_reg, 0),
    coalesce(c.a_on, 0),
    coalesce(c.c_reg, 0),
    coalesce(c.c_on, 0),
    case when coalesce(c.b_on, 0) > 0 then 'AVAILABLE'
         when coalesce(c.b_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    case when coalesce(c.b_on, 0) > 0 then 'AVAILABLE'
         when coalesce(c.b_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    case when coalesce(c.a_on, 0) > 0 then 'AVAILABLE'
         when coalesce(c.a_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    case when coalesce(c.c_on, 0) > 0 then 'AVAILABLE'
         when coalesce(c.c_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    coalesce(c.d_rad, 6000)
  from counts c
$$;

-- ---------- 2. shop delivery readiness (checkout truth gate) ----------
create or replace function public.shop_delivery_readiness(p_listing uuid)
returns table (
  bikes_registered int,
  bikes_online int,
  autos_online int,
  store_riders_total int,
  store_riders_online int,
  marketplace_state text,
  store_rider_state text,
  ships_india boolean,
  delivery_radius_m int
)
language sql stable security definer
set search_path = public, extensions as $$
  with shop as (
    select l.id,
           l.location,
           lower(coalesce(l.details->>'ships_india', '')) = 'true' as ships,
           public.dispatch_cfg('delivery_radius_wave2_m', 6000)::double precision as del_r
      from public.listings l
     where l.id = p_listing
  ), fleet as (
    select
      count(distinct p.vehicle_id) filter (where p.kind = 'BIKE')::int as b_reg,
      count(distinct p.profile_id) filter (where p.kind = 'BIKE' and p.online and p.updated_at > now() - interval '5 minutes')::int as b_on,
      count(distinct p.profile_id) filter (where p.kind = 'AUTO' and p.online and p.updated_at > now() - interval '5 minutes')::int as a_on
    from shop s
    join public.driver_presence p
      on s.location is not null
     and p.location is not null
     and p.updated_at > now() - interval '14 days'
     and p.kind in ('BIKE', 'AUTO')
     and st_dwithin(p.location, s.location, s.del_r)
    join public.vehicles v
      on v.id = p.vehicle_id and v.status = 'ACTIVE'
  ), own as (
    select
      count(distinct m.profile_id)::int as sr_total,
      count(distinct m.profile_id) filter (
        where exists (
          select 1 from public.driver_presence p
            join public.vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
           where p.profile_id = m.profile_id
             and p.online
             and p.updated_at > now() - interval '5 minutes'
        )
      )::int as sr_on
    from shop s
    left join public.listing_members m
      on m.listing_id = s.id and m.role = 'STORE_RIDER'
  )
  select
    coalesce(f.b_reg, 0),
    coalesce(f.b_on, 0),
    coalesce(f.a_on, 0),
    coalesce(o.sr_total, 0),
    coalesce(o.sr_on, 0),
    case when coalesce(f.b_on, 0) > 0 then 'AVAILABLE'
         when coalesce(f.b_reg, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    case when coalesce(o.sr_on, 0) > 0 then 'AVAILABLE'
         when coalesce(o.sr_total, 0) > 0 then 'OFFLINE_NOW'
         else 'NO_LOCAL_SUPPLY' end,
    s.ships,
    s.del_r::int
  from shop s
  cross join fleet f
  cross join own o
$$;

-- ---------- 3. coarse demand ping when a user hits a supply gap ----------
create or replace function public.report_supply_gap(
  p_kind text,
  p_lat double precision,
  p_lng double precision
) returns void
language plpgsql security definer
set search_path = public, extensions as $$
declare cell text;
begin
  if public.me() is null then raise exception 'not signed in'; end if;
  if p_kind is null or p_kind not in ('BIKE', 'AUTO', 'CAB', 'DELIVERY') then
    raise exception 'unknown supply kind';
  end if;
  if p_lat is null or p_lng is null
     or not (p_lat between -90 and 90 and p_lng between -180 and 180) then
    return;
  end if;
  cell := round(p_lat::numeric, 2)::text || ',' || round(p_lng::numeric, 2)::text;
  insert into public.demand_pings (area_cell, kind) values (cell, p_kind);
end $$;

-- ---------- 4. hard server truth triggers ----------
create or replace function public.guard_order_supply() returns trigger
language plpgsql security definer
set search_path = public, extensions as $$
declare r record;
begin
  if coalesce(public.setting('enforce_supply_gates'), 1) <= 0 then
    return new;
  end if;
  if new.status <> 'PLACED' or new.delivery_mode not in ('MARKETPLACE', 'STORE_RIDER') then
    return new;
  end if;
  select * into r from public.shop_delivery_readiness(new.listing_id);
  if new.delivery_mode = 'MARKETPLACE' then
    if coalesce(r.marketplace_state, 'NO_LOCAL_SUPPLY') = 'NO_LOCAL_SUPPLY' then
      raise exception 'NO_DELIVERY_SUPPLY: No delivery riders are registered in this area yet. Choose pick-up, shipping, or invite a rider.';
    elsif r.marketplace_state = 'OFFLINE_NOW' then
      raise exception 'NO_ONLINE_RIDERS: Delivery riders here are offline right now. Choose pick-up, shipping, or try again shortly.';
    end if;
  elsif new.delivery_mode = 'STORE_RIDER' then
    if coalesce(r.store_rider_state, 'NO_LOCAL_SUPPLY') = 'NO_LOCAL_SUPPLY' then
      raise exception 'NO_STORE_RIDERS: This shop has no delivery riders assigned yet. Choose pick-up or shipping.';
    elsif r.store_rider_state = 'OFFLINE_NOW' then
      raise exception 'STORE_RIDERS_OFFLINE: This shop''s riders are offline right now. Choose pick-up or try again shortly.';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists aa_guard_order_supply on public.orders;
create trigger aa_guard_order_supply
  before insert on public.orders
  for each row execute function public.guard_order_supply();

create or replace function public.guard_ride_supply() returns trigger
language plpgsql security definer
set search_path = public, extensions as $$
declare
  rad double precision := public.dispatch_cfg('ride_radius_wave2_m', 6000)::double precision;
  v_reg int := 0;
  v_on int := 0;
begin
  if coalesce(public.setting('enforce_supply_gates'), 1) <= 0 then
    return new;
  end if;
  if new.type <> 'RIDE' or new.status <> 'SEARCHING'
     or new.order_id is not null or coalesce(cardinality(new.only_riders), 0) > 0 then
    return new;
  end if;
  if new.pickup is null then
    return new;
  end if;
  select
    count(distinct p.vehicle_id)::int,
    count(distinct p.profile_id) filter (where p.online and p.updated_at > now() - interval '5 minutes')::int
  into v_reg, v_on
  from public.driver_presence p
  join public.vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
  where p.kind = new.vehicle_kind
    and p.location is not null
    and p.updated_at > now() - interval '14 days'
    and st_dwithin(p.location, new.pickup, rad);

  if coalesce(v_reg, 0) = 0 then
    raise exception 'NO_VEHICLE_SUPPLY: No % drivers are registered in this area yet. Invite a driver to unlock rides.', lower(new.vehicle_kind);
  elsif coalesce(v_on, 0) = 0 then
    raise exception 'NO_ONLINE_DRIVERS: % drivers here are offline right now. Try again shortly or invite another driver.', initcap(lower(new.vehicle_kind));
  end if;
  return new;
end $$;

drop trigger if exists aa_guard_ride_supply on public.tasks;
create trigger aa_guard_ride_supply
  before insert on public.tasks
  for each row execute function public.guard_ride_supply();

-- ---------- 5. grants ----------
revoke execute on function public.guard_order_supply(), public.guard_ride_supply() from public, anon, authenticated;
revoke execute on function
  public.locality_readiness(double precision, double precision),
  public.shop_delivery_readiness(uuid),
  public.report_supply_gap(text, double precision, double precision)
  from public, anon;
grant execute on function
  public.locality_readiness(double precision, double precision),
  public.shop_delivery_readiness(uuid),
  public.report_supply_gap(text, double precision, double precision)
  to authenticated;


-- ========== 5. post_creation_p1.sql ==========

-- ============================================================================
-- Post Creation & Rich Media P1:
--   1. Expand private 'posts' storage bucket: 15 MB -> 30 MB, add audio & PDF MIME types
--   2. Add posts.edited_at (shows "Edited" badge) & posts.client_id (retry deduplication)
--   3. edit_post(p_post, p_body) RPC (author-only, preserves non-empty check)
-- Safe to run more than once.
-- ============================================================================
set search_path = public, extensions;

do $$ begin
  if to_regclass('storage.buckets') is not null then
    update storage.buckets
       set file_size_limit = 31457280,
           allowed_mime_types = array[
             'image/jpeg', 'image/png', 'image/webp',
             'video/mp4',
             'audio/mp4', 'audio/aac', 'audio/mpeg', 'audio/ogg',
             'application/pdf'
           ]
     where id = 'posts';
  end if;
exception when others then null;
end $$;

alter table public.posts add column if not exists edited_at timestamptz;
alter table public.posts add column if not exists client_id uuid;
create unique index if not exists posts_author_client_id_idx
  on public.posts (author_id, client_id)
  where client_id is not null;

create or replace function public.edit_post(p_post uuid, p_body text)
returns public.posts
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  clean text := btrim(coalesce(p_body, ''));
  p public.posts;
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into p from public.posts where id = p_post and deleted_at is null for update;
  if not found or p.author_id <> my then raise exception 'post not found'; end if;
  if clean = '' and coalesce(jsonb_array_length(p.media), 0) = 0 then
    raise exception 'a post needs text or an attachment';
  end if;
  if length(clean) > 3000 then raise exception 'post is too long (3000 chars max)'; end if;
  update public.posts
     set body = clean,
         edited_at = now()
   where id = p.id
  returning * into p;
  return p;
end $$;

revoke execute on function public.edit_post(uuid, text) from public, anon;
grant execute on function public.edit_post(uuid, text) to authenticated;


-- ========== 6. referral_invites.sql ==========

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
    'url', 'https://bucks.app/join?ref=' || c || '&role=' || r
  );
end $$;

create or replace function public.claim_invite(p_code text)
returns jsonb
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  clean text := upper(btrim(coalesce(p_code, '')));
  inv public.referral_invites;
begin
  if my is null then raise exception 'sign in first'; end if;
  if clean = '' then raise exception 'enter an invite code'; end if;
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


commit;

