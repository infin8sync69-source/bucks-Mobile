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
