-- ============================================================================
-- Bucks Marketplace Resilience & Accessibility (P0 + P1)
-- Covers:
--   1. Live delivery rider supply check (nearby_delivery_supply)
--   2. Smart shop accept gate: AUTO_DELIVERY / FIND_RIDER_FIRST (two-phase for food) /
--      SELF_DELIVERY (owner/admin delivers with 4-digit PIN, no fleet bike needed) / OFFER_PICKUP
--   3. Shop admin/team assignment (assign_order_handler, team_admins) + T+90s ring escalation
--   4. Ghost-shop auto-pause after 2 missed orders (consecutive_missed_orders)
--   5. Item unavailable / substitution proposal & buyer approval (propose_order_item_change, approve_order_item_change)
--   6. Buyer escape hatch (buyer_escape_order): free cancel, switch to Pickup (₹0 fee), or +₹10/20/30 boost
--      — covers PLACED > 3 min, FINDING_RIDER, NO_DRIVER delivery, and overdue SHIP orders
--   7. Ride voluntary boost (boost_ride) + demand_pings logging on NO_DRIVER
--   8. Order issue reporting (report_order_issue: PAYMENT_ISSUE, DELIVERY_FAILED, LATE_SHIPMENT, ITEM_UNAVAILABLE)
--   9. Penalty-free driver exits: rider_no_show_cancel (5 min ARRIVED), shop_delay_release (10 min at shop),
--      mark_delivery_failed (buyer unreachable at drop)
--  10. Shared landmark / gate location confirmation (confirm_location_note) for orders & tasks
--  11. Progressive wave expansion (3 -> 6 -> 8/10 km) & idle-driver watchdog (2 min nudge, 4/6 min release)
--      without altering existing expire_tasks() / staff_close_task() test contracts.
--
-- Safe to run more than once. Registered last in supabase/apply_all.sh.
-- ============================================================================
set search_path = public, extensions;

-- ---------- 1. configurable thresholds ----------
insert into public.settings (key, value) values
  ('delivery_wave2_s', 45),
  ('delivery_wave3_s', 105),
  ('delivery_radius_wave2_m', 6000),
  ('delivery_radius_wave3_m', 8000),
  ('ride_wave2_s', 45),
  ('ride_wave3_s', 105),
  ('ride_radius_wave2_m', 6000),
  ('ride_radius_wave3_m', 10000),
  ('driver_nudge_s', 120),
  ('ride_idle_release_s', 240),
  ('delivery_idle_release_s', 360),
  ('shop_missed_autoclose', 2),
  ('rider_no_show_wait_s', 300),
  ('shop_delay_wait_s', 600),
  ('order_ring_remind_s', 90),
  ('ship_dispatch_remind_h', 18),
  ('auto_suggest_item_qty', 8),
  ('auto_suggest_subtotal', 1500)
on conflict (key) do nothing;

-- ---------- 2. additive columns & constraints ----------
alter table public.listings add column if not exists consecutive_missed_orders int not null default 0;

alter table public.orders drop constraint if exists orders_delivery_mode_check;
alter table public.orders add constraint orders_delivery_mode_check
  check (delivery_mode in ('MARKETPLACE', 'STORE_RIDER', 'SELF_DELIVERY', 'PICKUP', 'SHIP'));

alter table public.orders drop constraint if exists orders_status_check;
alter table public.orders add constraint orders_status_check
  check (status in ('PLACED', 'FINDING_RIDER', 'ACCEPTED', 'READY', 'PICKED_UP', 'SHIPPED', 'DELIVERED', 'REJECTED', 'CANCELLED', 'DELIVERY_FAILED'));

alter table public.orders add column if not exists assigned_to uuid references public.profiles on delete set null;
alter table public.orders add column if not exists boost_fee int not null default 0;
alter table public.orders add column if not exists pickup_offered_at timestamptz;
alter table public.orders add column if not exists item_change jsonb;
alter table public.orders add column if not exists issue_flag text;
alter table public.orders add column if not exists issue_note text not null default '';
alter table public.orders add column if not exists issue_raised_by text;
alter table public.orders add column if not exists location_note text not null default '';
alter table public.orders add column if not exists remind_sent_at timestamptz;
alter table public.orders add column if not exists resolution_actor text;
alter table public.orders add column if not exists allow_auto_delivery boolean not null default false;
alter table public.orders add column if not exists auto_delivery_fee integer;

alter table public.orders drop constraint if exists orders_boost_fee_ok;
alter table public.orders add constraint orders_boost_fee_ok check (boost_fee between 0 and 500);
alter table public.orders drop constraint if exists orders_issue_flag_ok;
alter table public.orders add constraint orders_issue_flag_ok
  check (issue_flag is null or issue_flag in ('PAYMENT_ISSUE', 'DELIVERY_FAILED', 'LATE_SHIPMENT', 'ITEM_UNAVAILABLE', 'SHOP_NO_RESPONSE'));
alter table public.orders drop constraint if exists orders_resolution_actor_ok;
alter table public.orders add constraint orders_resolution_actor_ok
  check (resolution_actor is null or resolution_actor in ('BUYER', 'SHOP', 'DRIVER', 'SYSTEM'));
alter table public.orders drop constraint if exists orders_issue_raised_by_ok;
alter table public.orders add constraint orders_issue_raised_by_ok
  check (issue_raised_by is null or issue_raised_by in ('BUYER', 'SHOP', 'DRIVER', 'SYSTEM'));

alter table public.tasks add column if not exists matched_at timestamptz;
alter table public.tasks add column if not exists arrived_at timestamptz;
alter table public.tasks add column if not exists allow_auto boolean not null default false;
grant select (allow_auto) on public.tasks to authenticated;
alter table public.tasks add column if not exists matched_dist_m double precision;
alter table public.tasks add column if not exists idle_nudged_at timestamptz;
alter table public.tasks add column if not exists boost_fee int not null default 0;
alter table public.tasks add column if not exists excluded_drivers uuid[] not null default '{}';
alter table public.tasks add column if not exists location_note text not null default '';
alter table public.tasks add column if not exists wave_sent smallint not null default 1;

alter table public.tasks drop constraint if exists tasks_boost_fee_ok;
alter table public.tasks add constraint tasks_boost_fee_ok check (boost_fee between 0 and 500);
grant select (matched_at, arrived_at, boost_fee, location_note) on public.tasks to authenticated;

-- ---------- 3. private delivery PINs & demand pings ----------
create table if not exists public.order_delivery_pins (
  order_id   uuid primary key references public.orders on delete cascade,
  buyer_id   uuid not null references public.profiles on delete cascade,
  pin        text not null check (pin ~ '^[0-9]{4}$'),
  created_at timestamptz not null default now()
);
alter table public.order_delivery_pins enable row level security;
revoke all on public.order_delivery_pins from public, anon, authenticated;

create table if not exists public.demand_pings (
  id         uuid primary key default public.uuid_v7(),
  area_cell  text not null,
  kind       text not null check (kind in ('BIKE', 'AUTO', 'CAB', 'DELIVERY')),
  created_at timestamptz not null default now()
);
create index if not exists demand_pings_cell_idx on public.demand_pings (area_cell, kind, created_at desc);
alter table public.demand_pings enable row level security;
revoke all on public.demand_pings from public, anon, authenticated;

-- ---------- 4. triggers ----------
create or replace function public.task_resilience_stamp() returns trigger
language plpgsql set search_path = public, extensions as $$
begin
  if tg_op = 'UPDATE' and new.status is distinct from old.status then
    if new.status = 'MATCHED' then
      new.matched_at := now();
      new.idle_nudged_at := null;
      new.matched_dist_m := case when new.driver_location is not null and new.pickup is not null
                                 then st_distance(new.driver_location, new.pickup) else null end;
    elsif new.status = 'ARRIVED' then
      new.arrived_at := now();
    elsif new.status = 'SEARCHING' and old.status in ('MATCHED', 'ARRIVED') then
      new.matched_at := null;
      new.arrived_at := null;
      new.idle_nudged_at := null;
      new.matched_dist_m := null;
      new.wave_sent := 1;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists aa_task_resilience_stamp on public.tasks;
create trigger aa_task_resilience_stamp before update of status on public.tasks
  for each row execute function public.task_resilience_stamp();
revoke execute on function public.task_resilience_stamp() from public, anon, authenticated;

create or replace function public.guard_excluded_driver() returns trigger
language plpgsql set search_path = public, extensions as $$
begin
  if new.status = 'MATCHED' and old.status = 'SEARCHING'
     and new.driver_id is not null and new.driver_id = any(coalesce(old.excluded_drivers, '{}')) then
    raise exception 'you already released this trip; wait for another driver';
  end if;
  return new;
end $$;
drop trigger if exists ab_guard_excluded_driver on public.tasks;
create trigger ab_guard_excluded_driver before update of status, driver_id on public.tasks
  for each row execute function public.guard_excluded_driver();
revoke execute on function public.guard_excluded_driver() from public, anon, authenticated;

create or replace function public.task_resilience_after() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare o public.orders; shop_name text; cell text;
begin
  if tg_op = 'UPDATE' and new.status is distinct from old.status then
    -- Two-phase restaurant accept: rider locked in -> move FINDING_RIDER to ACCEPTED and ring kitchen!
    if new.status = 'MATCHED' and new.order_id is not null then
      select * into o from public.orders where id = new.order_id for update;
      if found and o.status = 'FINDING_RIDER' then
        update public.orders set status = 'ACCEPTED', accepted_at = now() where id = o.id;
        select title into shop_name from public.listings where id = o.listing_id;
        perform public.push_note_team(
          o.listing_id, 'ORDER_REMIND',
          'Rider found — start preparing!',
          coalesce(shop_name, 'Your shop') || ': a delivery rider accepted the order. Start preparing now.',
          'orders-for/' || o.listing_id
        );
      end if;
    end if;

    -- Log NO_DRIVER demand pings by coarse locality cell (~1 km) for supply wake-ups.
    if new.status = 'NO_DRIVER' and new.pickup is not null then
      cell := round(st_y(new.pickup::geometry)::numeric, 2)::text || ',' || round(st_x(new.pickup::geometry)::numeric, 2)::text;
      insert into public.demand_pings (area_cell, kind)
      values (cell, case when new.type = 'DELIVERY' then 'DELIVERY' else new.vehicle_kind end);
    end if;
  end if;
  return null;
end $$;
drop trigger if exists zz_task_resilience_after on public.tasks;
create trigger zz_task_resilience_after after update of status on public.tasks
  for each row execute function public.task_resilience_after();
revoke execute on function public.task_resilience_after() from public, anon, authenticated;

create or replace function public.order_missed_counter() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare n int; lim int := greatest(1, public.dispatch_cfg('shop_missed_autoclose', 2)::int); shop_name text;
begin
  if old.status = 'PLACED' and new.status in ('ACCEPTED', 'FINDING_RIDER') then
    update public.listings set consecutive_missed_orders = 0 where id = new.listing_id and consecutive_missed_orders <> 0;
  elsif old.status = 'PLACED' and new.status = 'REJECTED' and new.cancel_reason = 'SHOP_NO_RESPONSE' then
    update public.listings set consecutive_missed_orders = consecutive_missed_orders + 1
     where id = new.listing_id
     returning consecutive_missed_orders, title into n, shop_name;
    if coalesce(n, 0) >= lim then
      update public.listings set online = false where id = new.listing_id and online = true;
      perform public.push_note_team(
        new.listing_id, 'LISTING_PAUSED',
        coalesce(shop_name, 'Your shop') || ' paused after missed orders',
        format('%s orders went unanswered, so we paused new orders. Tap to open again when ready.', n),
        'studio/' || new.listing_id
      );
    end if;
  elsif old.status = 'PLACED' and new.status = 'REJECTED' then
    -- Active shop rejection still counts as a response (resets missed streak).
    update public.listings set consecutive_missed_orders = 0 where id = new.listing_id and consecutive_missed_orders <> 0;
  end if;
  return null;
end $$;
drop trigger if exists zz_order_missed_counter on public.orders;
create trigger zz_order_missed_counter after update of status on public.orders
  for each row execute function public.order_missed_counter();
revoke execute on function public.order_missed_counter() from public, anon, authenticated;

-- ---------- 5. live delivery supply check ----------
create or replace function public.nearby_delivery_supply(p_listing uuid)
returns table (online_bikes int, online_autos int, nearest_km numeric)
language sql stable security definer set search_path = public, extensions as $$
  with shop as (select location from public.listings where id = p_listing),
  pool as (
    select p.kind, st_distance(p.location, s.location) / 1000.0 as km
      from shop s
      join public.driver_presence p
        on p.online and p.location is not null
       and p.kind in ('BIKE', 'AUTO')
       and p.updated_at > now() - interval '5 minutes'
      join public.vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
     where s.location is not null
       and st_dwithin(p.location, s.location, public.dispatch_cfg('delivery_radius_wave2_m', 6000)::double precision)
  )
  select count(*) filter (where kind = 'BIKE')::int,
         count(*) filter (where kind = 'AUTO')::int,
         case when count(*) > 0 then round(min(km)::numeric, 1) else null end
    from pool
$$;
revoke execute on function public.nearby_delivery_supply(uuid) from public, anon;
grant execute on function public.nearby_delivery_supply(uuid) to authenticated;

-- ---------- 6. smart order acceptance (two-phase / self-delivery / offer pickup) ----------
create or replace function public.accept_order_smart(p_order uuid, p_mode text default 'AUTO_DELIVERY', p_rider uuid default null)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  o public.orders;
  l public.listings;
  m text := upper(coalesce(p_mode, 'AUTO_DELIVERY'));
  riders uuid[];
  pin text;
  tid uuid;
begin
  select * into o from public.orders where id = p_order for update;
  if not found or not public.can_manage_listing(o.listing_id) then raise exception 'order not found'; end if;
  if o.status <> 'PLACED' then raise exception 'this order is already %', lower(replace(o.status, '_', ' ')); end if;
  if o.accept_by < now() then raise exception 'too late: the order timed out'; end if;
  if m not in ('AUTO_DELIVERY', 'FIND_RIDER_FIRST', 'SELF_DELIVERY', 'OFFER_PICKUP') then raise exception 'unknown accept option'; end if;
  select * into l from public.listings where id = o.listing_id;

  if m = 'OFFER_PICKUP' then
    update public.orders
       set pickup_offered_at = now(), accept_by = greatest(accept_by, now() + interval '10 minutes')
     where id = o.id;
    perform public.push_note(
      o.buyer_id, 'ORDER_RESILIENCE',
      'Can you pick up your order?',
      coalesce(l.title, 'The shop') || ' has no delivery rider right now. Switch to Self-pickup (no delivery fee) or cancel free.',
      'cloud-order/' || o.id
    );
    return jsonb_build_object('status', o.status, 'pickup_offered', true);
  end if;

  if m = 'SELF_DELIVERY' then
    pin := public.new_pin();
    update public.orders
       set status = 'ACCEPTED', delivery_mode = 'SELF_DELIVERY', accepted_at = now(), assigned_to = coalesce(assigned_to, public.me())
     where id = o.id;
    insert into public.order_delivery_pins (order_id, buyer_id, pin)
    values (o.id, o.buyer_id, pin)
    on conflict (order_id) do update set pin = excluded.pin, created_at = now();
    perform public.push_note(
      o.buyer_id, 'ORDER_RESILIENCE',
      coalesce(l.title, 'The shop') || ' is delivering your order',
      'The shop will deliver directly. Share delivery PIN ' || pin || ' when they arrive.',
      'cloud-order/' || o.id
    );
    return jsonb_build_object('status', 'ACCEPTED', 'delivery_mode', 'SELF_DELIVERY');
  end if;

  if o.delivery_mode in ('PICKUP', 'SHIP') then
    update public.orders set status = 'ACCEPTED', accepted_at = now() where id = o.id;
    return jsonb_build_object('status', 'ACCEPTED', 'delivery_mode', o.delivery_mode);
  end if;

  if p_rider is not null then perform public.check_store_rider(o, p_rider); end if;
  riders := public.delivery_pool(o);
  if o.delivery_mode = 'STORE_RIDER' and riders is null and p_rider is null then
    raise exception 'you have no store riders; choose I will deliver myself or add one under Team';
  end if;

  update public.orders
     set status = case when m = 'FIND_RIDER_FIRST' then 'FINDING_RIDER' else 'ACCEPTED' end,
         accepted_at = case when m = 'FIND_RIDER_FIRST' then accepted_at else now() end
   where id = o.id;

  insert into public.tasks (type, requester_id, order_id, vehicle_kind, pickup, pickup_label, drop_at, drop_label, km, fare, only_riders, preferred_rider, exclusive_until, location_note)
  values (
    'DELIVERY', o.buyer_id, o.id, 'BIKE', l.location, l.title, o.drop_location, o.drop_label,
    round((st_distance(l.location, o.drop_location) / 1000.0 * 1.3)::numeric, 1), o.delivery_fee + o.boost_fee,
    case when p_rider is not null then array[p_rider] else riders end, p_rider,
    case when p_rider is not null then now() + make_interval(secs => public.dispatch_cfg('delivery_exclusive_seconds', 60)::double precision) end,
    coalesce(o.location_note, '')
  )
  returning id into tid;

  if m = 'FIND_RIDER_FIRST' then
    perform public.push_note(
      o.buyer_id, 'ORDER_RESILIENCE',
      'Looking for a delivery rider first',
      coalesce(l.title, 'The shop') || ' will start preparing your order as soon as a rider confirms.',
      'cloud-order/' || o.id
    );
  end if;

  return jsonb_build_object('status', case when m = 'FIND_RIDER_FIRST' then 'FINDING_RIDER' else 'ACCEPTED' end, 'task_id', tid);
end $$;

create or replace function public.my_delivery_pin(p_order uuid) returns text
language sql stable security definer set search_path = public, extensions as $$
  select p.pin from public.order_delivery_pins p where p.order_id = p_order and p.buyer_id = public.me()
$$;

create or replace function public.complete_self_delivery(p_order uuid, p_pin text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare o public.orders; expected text;
begin
  select * into o from public.orders where id = p_order for update;
  if not found or not public.can_manage_listing(o.listing_id) then raise exception 'order not found'; end if;
  if o.delivery_mode <> 'SELF_DELIVERY' then raise exception 'this order is not a shop self-delivery'; end if;
  if o.status not in ('ACCEPTED', 'READY', 'PICKED_UP') then raise exception 'cannot complete an order that is %', lower(replace(o.status, '_', ' ')); end if;
  select pin into expected from public.order_delivery_pins where order_id = o.id;
  if expected is null or btrim(coalesce(p_pin, '')) <> expected then raise exception 'wrong delivery PIN; ask the customer for their 4-digit PIN'; end if;
  update public.orders set status = 'DELIVERED', delivered_at = now() where id = o.id;
end $$;

create or replace function public.respond_pickup_offer(p_order uuid, p_accept boolean) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found or o.buyer_id <> public.me() then raise exception 'order not found'; end if;
  if o.pickup_offered_at is null or o.status not in ('PLACED', 'FINDING_RIDER', 'ACCEPTED') then raise exception 'no pickup offer is waiting'; end if;
  if p_accept then
    update public.tasks set status = 'CANCELLED', cancelled_by = 'SYSTEM', cancel_reason = 'SWITCHED_TO_PICKUP'
     where order_id = o.id and status in ('SEARCHING', 'NO_DRIVER');
    update public.orders set delivery_mode = 'PICKUP', delivery_fee = 0, boost_fee = 0, pickup_offered_at = null, status = 'ACCEPTED', accepted_at = coalesce(accepted_at, now())
     where id = o.id;
    perform public.push_note_team(o.listing_id, 'ORDER_RESILIENCE', 'Switched to Self-pickup', public.pname(o.buyer_id) || ' agreed to pick up order #' || upper(left(o.id::text, 6)) || '.', 'orders-for/' || o.listing_id);
    return 'PICKUP';
  else
    update public.tasks set status = 'CANCELLED', cancelled_by = 'SYSTEM', cancel_reason = 'BUYER_DECLINED_PICKUP'
     where order_id = o.id and status in ('SEARCHING', 'NO_DRIVER');
    update public.orders set status = 'CANCELLED', cancelled_by = 'BUYER', resolution_actor = 'BUYER', cancel_reason = 'CANT_DELIVER', pickup_offered_at = null
     where id = o.id;
    perform public.push_note_team(o.listing_id, 'ORDER_RESILIENCE', 'Order cancelled', public.pname(o.buyer_id) || ' could not pick up, so the order was cancelled free.', 'orders-for/' || o.listing_id);
    return 'CANCELLED';
  end if;
end $$;

-- ---------- 7. shop admin / team assignment ----------
create or replace function public.team_admins(p_listing uuid)
returns table (profile_id uuid, name text, role text)
language sql stable security definer set search_path = public, extensions as $$
  select m.profile_id, coalesce(nullif(btrim(p.name), ''), 'Team member'), m.role
    from public.listing_members m
    join public.profiles p on p.id = m.profile_id
   where m.listing_id = p_listing
     and m.role in ('OWNER', 'ADMIN')
     and p.status = 'ACTIVE'
     and public.can_manage_listing(p_listing)
   order by case when m.role = 'OWNER' then 0 else 1 end, 2
$$;

create or replace function public.assign_order_handler(p_order uuid, p_member uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare o public.orders; shop_name text;
begin
  select * into o from public.orders where id = p_order for update;
  if not found or not public.can_manage_listing(o.listing_id) then raise exception 'order not found'; end if;
  if not exists (select 1 from public.listing_members where listing_id = o.listing_id and profile_id = p_member and role in ('OWNER', 'ADMIN')) then
    raise exception 'choose an owner or admin from your team';
  end if;
  update public.orders set assigned_to = p_member where id = o.id;
  select title into shop_name from public.listings where id = o.listing_id;
  perform public.push_note(
    p_member, 'ORDER_REMIND',
    'Order assigned to you · ' || coalesce(shop_name, 'Shop'),
    'Please handle order #' || upper(left(o.id::text, 6)) || ' (₹' || o.subtotal || ').',
    'orders-for/' || o.listing_id
  );
end $$;

-- ---------- 8. unavailable item proposal & buyer approval ----------
create or replace function public.propose_order_item_change(p_order uuid, p_unavailable_ids uuid[], p_note text default '') returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  o public.orders;
  ln jsonb;
  new_sub int := 0;
  kept int := 0;
  removed_names text[] := '{}';
  payload jsonb;
begin
  select * into o from public.orders where id = p_order for update;
  if not found or not public.can_manage_listing(o.listing_id) then raise exception 'order not found'; end if;
  if o.status not in ('PLACED', 'FINDING_RIDER', 'ACCEPTED') then raise exception 'cannot change items now (order is %)', lower(replace(o.status, '_', ' ')); end if;
  if coalesce(cardinality(p_unavailable_ids), 0) = 0 then raise exception 'pick at least one unavailable item'; end if;

  for ln in select * from jsonb_array_elements(o.lines) loop
    if (ln->>'item_id')::uuid = any(p_unavailable_ids) then
      removed_names := removed_names || coalesce(ln->>'name', 'Item');
    else
      kept := kept + 1;
      new_sub := new_sub + coalesce((ln->>'price')::int, 0) * coalesce((ln->>'qty')::int, 1);
    end if;
  end loop;
  if coalesce(cardinality(removed_names), 0) = 0 then raise exception 'those items are not on this order'; end if;

  payload := jsonb_build_object(
    'unavailable_ids', to_jsonb(p_unavailable_ids),
    'removed_names', to_jsonb(removed_names),
    'new_subtotal', new_sub,
    'kept_count', kept,
    'note', left(btrim(coalesce(p_note, '')), 200),
    'proposed_at', now()
  );
  update public.orders
     set item_change = payload,
         issue_flag = 'ITEM_UNAVAILABLE',
         issue_note = left(btrim(coalesce(p_note, '')), 200),
         issue_raised_by = 'SHOP'
   where id = o.id;
  perform public.push_note(
    o.buyer_id, 'ORDER_RESILIENCE',
    'Item unavailable on your order',
    array_to_string(removed_names, ', ') || case when kept > 0 then '. New total: ₹' || new_sub || '. Tap to confirm or cancel.' else ' is out of stock. Tap to cancel free.' end,
    'cloud-order/' || o.id
  );
  return payload;
end $$;

create or replace function public.approve_order_item_change(p_order uuid, p_accept boolean) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare
  o public.orders;
  unavail uuid[];
  kept_lines jsonb := '[]';
  new_sub int := 0;
  ln jsonb;
  q int;
begin
  select * into o from public.orders where id = p_order for update;
  if not found or o.buyer_id <> public.me() then raise exception 'order not found'; end if;
  if o.item_change is null then raise exception 'no item update is waiting'; end if;
  if o.status not in ('PLACED', 'FINDING_RIDER', 'ACCEPTED') then
    raise exception 'this order is already % and can no longer be updated', lower(replace(o.status, '_', ' '));
  end if;

  if not p_accept or coalesce((o.item_change->>'kept_count')::int, 0) = 0 then
    update public.tasks set status = 'CANCELLED', cancelled_by = 'SYSTEM', cancel_reason = 'ITEM_UNAVAILABLE'
     where order_id = o.id and status in ('SEARCHING', 'NO_DRIVER');
    update public.orders set status = 'CANCELLED', cancelled_by = 'BUYER', resolution_actor = 'SHOP', cancel_reason = 'OUT_OF_STOCK', item_change = null
     where id = o.id;
    perform public.push_note_team(o.listing_id, 'ORDER_RESILIENCE', 'Order cancelled after stock change', public.pname(o.buyer_id) || ' cancelled because an item was unavailable.', 'orders-for/' || o.listing_id);
    return 'CANCELLED';
  end if;

  select array_agg(x::uuid) into unavail from jsonb_array_elements_text(o.item_change->'unavailable_ids') x;
  for ln in select * from jsonb_array_elements(o.lines) loop
    if (ln->>'item_id')::uuid = any(unavail) then
      q := coalesce((ln->>'qty')::int, 1);
      update public.items set stock = stock + q where id = (ln->>'item_id')::uuid and stock is not null;
    else
      kept_lines := kept_lines || ln;
      new_sub := new_sub + coalesce((ln->>'price')::int, 0) * coalesce((ln->>'qty')::int, 1);
    end if;
  end loop;

  update public.orders set lines = kept_lines, subtotal = new_sub, item_change = null, issue_flag = null, issue_note = '', issue_raised_by = null where id = o.id;
  perform public.push_note_team(o.listing_id, 'ORDER_RESILIENCE', 'Customer accepted updated order', 'New subtotal: ₹' || new_sub || '. Continue preparing.', 'orders-for/' || o.listing_id);
  return 'UPDATED';
end $$;

-- ---------- 9. buyer escape hatch (never trapped on NO_DRIVER / FINDING_RIDER / slow shop / late shipment) ----------
create or replace function public.buyer_escape_order(p_order uuid, p_action text, p_boost int default 0) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare
  o public.orders;
  t public.tasks;
  act text := upper(coalesce(p_action, ''));
  b int := coalesce(p_boost, 0);
  can_escape boolean := false;
begin
  select * into o from public.orders where id = p_order for update;
  if not found or o.buyer_id <> public.me() then raise exception 'order not found'; end if;
  if act not in ('CANCEL', 'PICKUP', 'BOOST') then raise exception 'unknown action'; end if;

  select * into t from public.tasks where order_id = o.id and type = 'DELIVERY' order by created_at desc limit 1 for update;

  can_escape :=
    (o.status = 'PLACED' and o.created_at < now() - interval '3 minutes')
    or o.status = 'FINDING_RIDER'
    or (o.status in ('ACCEPTED', 'READY') and t.id is not null and t.status in ('NO_DRIVER', 'SEARCHING') and t.status_at < now() - interval '90 seconds')
    or (o.delivery_mode = 'SHIP' and o.status = 'ACCEPTED' and o.accepted_at < now() - interval '48 hours');

  if not can_escape then
    raise exception 'this order is already being handled and cannot be changed here';
  end if;

  if act = 'CANCEL' then
    if t.id is not null and t.status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS') then
      raise exception 'a rider has already accepted this delivery';
    end if;
    if t.id is not null then
      update public.tasks set status = 'CANCELLED', cancelled_by = 'SYSTEM', cancel_reason = 'BUYER_ESCAPED' where id = t.id;
    end if;
    update public.orders
       set status = 'CANCELLED', cancelled_by = 'BUYER', resolution_actor = 'BUYER',
           cancel_reason = case when o.delivery_mode = 'SHIP' then 'TOO_SLOW' else 'TOO_SLOW' end,
           issue_flag = case when o.delivery_mode = 'SHIP' then 'LATE_SHIPMENT' else issue_flag end
     where id = o.id;
    perform public.push_note_team(o.listing_id, 'ORDER_RESILIENCE', 'Order cancelled by customer', public.pname(o.buyer_id) || ' cancelled while waiting for a rider/dispatch.', 'orders-for/' || o.listing_id);
    return 'CANCELLED';
  end if;

  if act = 'PICKUP' then
    if o.delivery_mode not in ('MARKETPLACE', 'STORE_RIDER', 'SELF_DELIVERY') then raise exception 'this order cannot switch to local pickup'; end if;
    if t.id is not null and t.status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS') then raise exception 'a rider already took this delivery'; end if;
    if t.id is not null then update public.tasks set status = 'CANCELLED', cancelled_by = 'SYSTEM', cancel_reason = 'SWITCHED_TO_PICKUP' where id = t.id; end if;
    update public.orders set delivery_mode = 'PICKUP', delivery_fee = 0, boost_fee = 0, status = 'ACCEPTED', accepted_at = coalesce(accepted_at, now()) where id = o.id;
    perform public.push_note_team(o.listing_id, 'ORDER_RESILIENCE', 'Customer switched to Pickup', public.pname(o.buyer_id) || ' will collect order #' || upper(left(o.id::text, 6)) || ' in person.', 'orders-for/' || o.listing_id);
    return 'PICKUP';
  end if;

  -- BOOST
  if b not in (10, 20, 30, 50) then raise exception 'choose a boost of ₹10, ₹20, ₹30 or ₹50'; end if;
  if t.id is null or t.status not in ('SEARCHING', 'NO_DRIVER') then raise exception 'boost is available only while finding a rider'; end if;
  if o.boost_fee + b > 150 then raise exception 'maximum boost reached for this order'; end if;
  update public.orders set boost_fee = boost_fee + b where id = o.id;
  update public.tasks set boost_fee = boost_fee + b, fare = fare + b, status = 'SEARCHING', status_at = now(), wave_sent = 1 where id = t.id;
  return 'BOOSTED';
end $$;

-- ---------- 10. voluntary ride boost (SEARCHING / NO_DRIVER) ----------
create or replace function public.boost_ride(p_task uuid, p_add int) returns public.tasks
language plpgsql security definer set search_path = public, extensions as $$
declare t public.tasks; b int := coalesce(p_add, 0);
begin
  if b not in (10, 20, 30, 50) then raise exception 'choose a boost of ₹10, ₹20, ₹30 or ₹50'; end if;
  select * into t from public.tasks where id = p_task for update;
  if not found or t.requester_id <> public.me() or t.order_id is not null then raise exception 'ride not found'; end if;
  if t.status not in ('SEARCHING', 'NO_DRIVER') then raise exception 'boost is only available while searching for a driver'; end if;
  if t.boost_fee + b > 200 then raise exception 'maximum boost reached for this ride'; end if;
  update public.tasks set boost_fee = boost_fee + b, fare = fare + b, status = 'SEARCHING', status_at = now(), only_riders = null, wave_sent = 1
   where id = t.id returning * into t;
  t.pin := '';
  return t;
end $$;

-- ---------- 11. order issues / disputes ----------
create or replace function public.report_order_issue(p_order uuid, p_issue text, p_note text default '') returns void
language plpgsql security definer set search_path = public, extensions as $$
declare o public.orders; iss text := upper(coalesce(p_issue, '')); my uuid := public.me();
begin
  if iss not in ('PAYMENT_ISSUE', 'DELIVERY_FAILED', 'LATE_SHIPMENT', 'ITEM_UNAVAILABLE') then raise exception 'choose a valid issue type'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or not (o.buyer_id = my or public.can_manage_listing(o.listing_id)) then raise exception 'order not found'; end if;
  update public.orders
     set issue_flag = iss,
         issue_note = left(btrim(coalesce(p_note, '')), 300),
         issue_raised_by = case when o.buyer_id = my then 'BUYER' else 'SHOP' end
   where id = o.id;
  if o.buyer_id = my then
    perform public.push_note_team(o.listing_id, 'ORDER_RESILIENCE', 'Issue reported on order', replace(initcap(lower(iss)), '_', ' ') || ': ' || left(coalesce(p_note, 'Tap to review'), 100), 'orders-for/' || o.listing_id);
  else
    perform public.push_note(o.buyer_id, 'ORDER_RESILIENCE', 'Issue on your order', replace(initcap(lower(iss)), '_', ' ') || ': ' || left(coalesce(p_note, 'Tap to review'), 100), 'cloud-order/' || o.id);
  end if;
end $$;

-- ---------- 12. penalty-free driver exits & failed delivery ----------
create or replace function public.rider_no_show_cancel(p_task uuid) returns public.tasks
language plpgsql security definer set search_path = public, extensions as $$
declare t public.tasks; my uuid := public.me(); wait_s int := public.dispatch_cfg('rider_no_show_wait_s', 300)::int;
begin
  select * into t from public.tasks where id = p_task for update;
  if not found or t.driver_id is distinct from my or t.order_id is not null then raise exception 'ride not found'; end if;
  if t.status <> 'ARRIVED' then raise exception 'mark Arrived first and wait at the pickup point'; end if;
  if coalesce(t.arrived_at, t.status_at) > now() - make_interval(secs => wait_s::double precision) then
    raise exception 'wait at least % minutes at the pickup point before marking no-show', greatest(1, wait_s / 60);
  end if;
  -- Logs NO_SHOW (does NOT burn the driver's 3-handbacks/hr CANCELLED cap!).
  insert into public.task_events (task_id, driver_id, vehicle_id, event, reason) values (t.id, my, t.vehicle_id, 'MISSED', 'RIDER_NO_SHOW');
  update public.tasks set status = 'CANCELLED', cancelled_by = 'DRIVER', cancel_reason = 'RIDER_NO_SHOW'
   where id = t.id returning * into t;
  perform public.push_note(t.requester_id, 'ORDER_RESILIENCE', 'Ride cancelled (no-show)', 'Your driver waited at pickup and could not reach you.', 'home');
  t.pin := '';
  return t;
end $$;

create or replace function public.shop_delay_release(p_task uuid) returns public.tasks
language plpgsql security definer set search_path = public, extensions as $$
declare t public.tasks; my uuid := public.me(); wait_s int := public.dispatch_cfg('shop_delay_wait_s', 600)::int;
begin
  select * into t from public.tasks where id = p_task for update;
  if not found or t.driver_id is distinct from my or t.order_id is null then raise exception 'delivery not found'; end if;
  if t.status <> 'ARRIVED' then raise exception 'mark Arrived at the shop first'; end if;
  if coalesce(t.arrived_at, t.status_at) > now() - make_interval(secs => wait_s::double precision) then
    raise exception 'wait at least % minutes at the shop before releasing', greatest(1, wait_s / 60);
  end if;
  insert into public.task_events (task_id, driver_id, vehicle_id, event, reason) values (t.id, my, t.vehicle_id, 'MISSED', 'SHOP_DELAY');
  update public.tasks
     set status = 'SEARCHING', driver_id = null, vehicle_id = null, driver_location = null,
         excluded_drivers = array_append(coalesce(excluded_drivers, '{}'), my), pin = public.new_pin(), pin_attempts = 0, status_at = now()
   where id = t.id returning * into t;
  t.pin := '';
  return t;
end $$;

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
           issue_raised_by = 'DRIVER',
           resolution_actor = 'DRIVER'
     where id = o.id;
    insert into public.order_return_pins (order_id, listing_id, driver_id, pin)
    values (o.id, o.listing_id, my, rpin)
    on conflict (order_id) do update set driver_id = excluded.driver_id, pin = excluded.pin, created_at = now();
    perform public.push_note_team(o.listing_id, 'ORDER_RESILIENCE', 'Delivery failed — return parcel', 'Rider could not reach the customer. Return PIN: ' || rpin || '. Confirm handover when back.', 'orders-for/' || o.listing_id);
    perform public.push_note(o.buyer_id, 'ORDER_RESILIENCE', 'Delivery attempt failed', 'The rider could not reach you. Call the shop to arrange redelivery or pickup.', 'cloud-order/' || o.id);
  end if;
end $$;

-- ---------- 13. shared landmark / location confirmation note ----------
create or replace function public.confirm_location_note(p_target_type text, p_target_id uuid, p_note text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare tt text := upper(coalesce(p_target_type, '')); clean text := left(btrim(coalesce(p_note, '')), 260); my uuid := public.me();
begin
  if my is null then raise exception 'sign in first'; end if;
  if tt = 'ORDER' then
    update public.orders set location_note = clean
     where id = p_target_id and (buyer_id = my or public.can_manage_listing(listing_id));
    if not found then raise exception 'order not found'; end if;
    update public.tasks set location_note = clean where order_id = p_target_id and status in ('SEARCHING', 'MATCHED', 'ARRIVED', 'IN_PROGRESS');
  elsif tt = 'TASK' then
    update public.tasks set location_note = clean
     where id = p_target_id and (requester_id = my or driver_id = my);
    if not found then raise exception 'trip not found'; end if;
  else
    raise exception 'unknown target';
  end if;
end $$;

-- ---------- 14. background escalations (pg_cron every minute) ----------
create or replace function public.escalate_pending_orders() returns int
language plpgsql security definer set search_path = public, extensions as $$
declare
  o public.orders;
  n int := 0;
  remind_s int := public.dispatch_cfg('order_ring_remind_s', 90)::int;
  ship_h int := public.dispatch_cfg('ship_dispatch_remind_h', 18)::int;
  shop_name text;
begin
  -- 1. T+90s ring reminder for unanswered local orders.
  for o in
    select * from public.orders
     where status = 'PLACED'
       and delivery_mode <> 'SHIP'
       and remind_sent_at is null
       and created_at < now() - make_interval(secs => remind_s::double precision)
       and accept_by > now()
     for update skip locked
  loop
    select title into shop_name from public.listings where id = o.listing_id;
    update public.orders set remind_sent_at = now() where id = o.id;
    perform public.push_note_team(o.listing_id, 'ORDER_REMIND', 'Reminder: accept order now!', coalesce(shop_name, 'Your shop') || ' has an order waiting (₹' || o.subtotal || '). It will auto-close soon.', 'orders-for/' || o.listing_id);
    n := n + 1;
  end loop;

  -- 2. Auto-expire unanswered orders with explicit SHOP_NO_RESPONSE reason (triggers ghost-shop pause at 2 missed).
  for o in
    select * from public.orders where status = 'PLACED' and accept_by < now() for update skip locked
  loop
    update public.orders
       set status = 'REJECTED',
           cancel_reason = 'SHOP_NO_RESPONSE',
           resolution_actor = 'SYSTEM',
           issue_flag = 'SHOP_NO_RESPONSE',
           issue_raised_by = 'SYSTEM',
           item_change = null
     where id = o.id;
    n := n + 1;
  end loop;

  -- 3. T+18h reminder for unaccepted intercity SHIP orders.
  for o in
    select * from public.orders
     where status = 'PLACED' and delivery_mode = 'SHIP' and remind_sent_at is null
       and created_at < now() - make_interval(hours => ship_h)
       and accept_by > now()
     for update skip locked
  loop
    update public.orders set remind_sent_at = now() where id = o.id;
    perform public.push_note_team(o.listing_id, 'ORDER_REMIND', 'Ship order expiring soon', 'Accept order #' || upper(left(o.id::text, 6)) || ' before it times out.', 'orders-for/' || o.listing_id);
    n := n + 1;
  end loop;

  -- 4. Flag overdue intercity SHIP orders (> 48h accepted without dispatch) so buyer & shop can act.
  for o in
    select * from public.orders
     where status = 'ACCEPTED' and delivery_mode = 'SHIP'
       and accepted_at < now() - interval '48 hours'
       and issue_flag is null
     for update skip locked
  loop
    update public.orders set issue_flag = 'LATE_SHIPMENT', issue_note = 'Not shipped within 48 hours of acceptance', issue_raised_by = 'SYSTEM' where id = o.id;
    perform public.push_note_team(o.listing_id, 'ORDER_REMIND', 'Order overdue for shipping', 'Order #' || upper(left(o.id::text, 6)) || ' has been waiting > 48h. Add tracking or contact the customer.', 'orders-for/' || o.listing_id);
    perform public.push_note(o.buyer_id, 'ORDER_RESILIENCE', 'Shipment delayed', 'Your shipped order hasn''t been dispatched in 48 hours. Call the shop or cancel free.', 'cloud-order/' || o.id);
    n := n + 1;
  end loop;

  return n;
end $$;

create or replace function public.watch_dispatch_resilience() returns int
language plpgsql security definer set search_path = public, extensions as $$
declare
  t public.tasks;
  n int := 0;
  d_id uuid;
  w2_s int; w3_s int; r1_m double precision; r2_m double precision; r3_m double precision;
  nudge_s int := public.dispatch_cfg('driver_nudge_s', 120)::int;
  ride_rel_s int := public.dispatch_cfg('ride_idle_release_s', 240)::int;
  del_rel_s int := public.dispatch_cfg('delivery_idle_release_s', 360)::int;
  cur_dist double precision;
  progressed boolean;
  rel_s int;
begin
  -- 1. Progressive wave expansion notifications (Wave 2: 3->6km, Wave 3: 6->8/10km + Auto for delivery).
  for t in
    select * from public.tasks
     where status = 'SEARCHING' and only_riders is null and wave_sent < 3
     for update skip locked
  loop
    if t.type = 'DELIVERY' then
      w2_s := public.dispatch_cfg('delivery_wave2_s', 45)::int;
      w3_s := public.dispatch_cfg('delivery_wave3_s', 105)::int;
      r1_m := public.dispatch_cfg('delivery_radius_m', 3000)::double precision;
      r2_m := public.dispatch_cfg('delivery_radius_wave2_m', 6000)::double precision;
      r3_m := public.dispatch_cfg('delivery_radius_wave3_m', 8000)::double precision;
    else
      w2_s := public.dispatch_cfg('ride_wave2_s', 45)::int;
      w3_s := public.dispatch_cfg('ride_wave3_s', 105)::int;
      r1_m := public.dispatch_cfg('ride_radius_m', 5000)::double precision;
      r2_m := public.dispatch_cfg('ride_radius_wave2_m', 6000)::double precision;
      r3_m := public.dispatch_cfg('ride_radius_wave3_m', 10000)::double precision;
    end if;

    if t.wave_sent = 1 and t.status_at < now() - make_interval(secs => w2_s::double precision) then
      update public.tasks set wave_sent = 2 where id = t.id;
      for d_id in
        select p.profile_id from public.driver_presence p
         where p.online and p.location is not null and p.updated_at > now() - interval '5 minutes'
           and (p.kind = t.vehicle_kind or (t.type = 'DELIVERY' and coalesce(t.allow_auto, false) and p.kind = 'AUTO'))
           and p.profile_id <> t.requester_id
           and not (p.profile_id = any(coalesce(t.excluded_drivers, '{}')))
           and st_dwithin(t.pickup, p.location, r2_m) and not st_dwithin(t.pickup, p.location, r1_m)
         limit 15
      loop
        perform public.push_note(d_id, 'RIDE_WAVE', case when t.type = 'DELIVERY' then 'Delivery nearby · ₹' || t.fare else 'Ride nearby · ₹' || t.fare end, 'Expanded search area — open Bucks to accept.', 'home');
      end loop;
      n := n + 1;
    elsif t.wave_sent = 2 and t.status_at < now() - make_interval(secs => w3_s::double precision) then
      update public.tasks set wave_sent = 3 where id = t.id;
      for d_id in
        select p.profile_id from public.driver_presence p
         where p.online and p.location is not null and p.updated_at > now() - interval '5 minutes'
           and (p.kind = t.vehicle_kind or (t.type = 'DELIVERY' and coalesce(t.allow_auto, false) and p.kind = 'AUTO'))
           and p.profile_id <> t.requester_id
           and not (p.profile_id = any(coalesce(t.excluded_drivers, '{}')))
           and st_dwithin(t.pickup, p.location, r3_m) and not st_dwithin(t.pickup, p.location, r2_m)
         limit 15
      loop
        perform public.push_note(d_id, 'RIDE_WAVE', case when t.type = 'DELIVERY' then 'Urgent delivery · ₹' || t.fare else 'Ride waiting · ₹' || t.fare end, 'Still searching nearby — open Bucks to accept.', 'home');
      end loop;
      n := n + 1;
    end if;
  end loop;

  -- 2. Movement-aware idle MATCHED driver watchdog (nudge at 2 min, release at 4 min ride / 6 min delivery).
  for t in
    select * from public.tasks
     where status = 'MATCHED' and driver_id is not null and matched_at is not null
     for update skip locked
  loop
    select case when p.location is not null and t.pickup is not null then st_distance(p.location, t.pickup) else null end
      into cur_dist
      from public.driver_presence p where p.profile_id = t.driver_id;

    progressed := (cur_dist is not null and t.matched_dist_m is not null and cur_dist <= t.matched_dist_m - 100);
    rel_s := case when t.type = 'DELIVERY' then del_rel_s else ride_rel_s end;

    if not progressed and t.idle_nudged_at is null and t.matched_at < now() - make_interval(secs => nudge_s::double precision) then
      update public.tasks set idle_nudged_at = now() where id = t.id;
      perform public.push_note(t.driver_id, 'TASK_NUDGE', 'Are you on the way?', 'Customer is waiting at ' || coalesce(nullif(t.pickup_label, ''), 'pickup') || '. Head there now or release the trip.', 'home');
      n := n + 1;
    elsif not progressed and t.idle_nudged_at is not null and t.matched_at < now() - make_interval(secs => rel_s::double precision) then
      insert into public.task_events (task_id, driver_id, vehicle_id, event, reason) values (t.id, t.driver_id, t.vehicle_id, 'CANCELLED', 'DRIVER_IDLE');
      update public.tasks
         set status = 'SEARCHING', driver_id = null, vehicle_id = null, driver_location = null,
             excluded_drivers = array_append(coalesce(excluded_drivers, '{}'), t.driver_id),
             pin = public.new_pin(), pin_attempts = 0, status_at = now(), wave_sent = 1
       where id = t.id;
      perform public.push_note(t.requester_id, 'ORDER_RESILIENCE', 'Finding a closer rider', 'Your previous driver wasn''t moving toward pickup — ringing nearby drivers automatically.', case when t.order_id is not null then 'cloud-order/' || t.order_id else 'home' end);
      n := n + 1;
    end if;
  end loop;

  return n;
end $$;

-- ---------- 14b. voluntary auto delivery (explicit buyer consent + upfront price) ----------
drop function if exists public.auto_delivery_quote(uuid);
create or replace function public.auto_delivery_quote(p_order uuid)
returns table (
  distance_km numeric,
  bike_fee int,
  auto_fee int,
  extra_fee int,
  autos_online int,
  auto_suggested boolean,
  auto_suggest_reason text
)
language sql stable security definer set search_path = public, extensions as $$
  with o as (
    select ord.*, l.location as shop_loc
      from public.orders ord
      join public.listings l on l.id = ord.listing_id
     where ord.id = p_order
       and (ord.buyer_id = public.me() or public.can_manage_listing(ord.listing_id))
       and ord.delivery_mode = 'MARKETPLACE'
  ),
  calc as (
    select
      round((st_distance(o.shop_loc, o.drop_location) / 1000.0 * 1.3)::numeric, 1) as km,
      (coalesce(o.delivery_fee, 0) + coalesce(o.boost_fee, 0)) as cur_fee,
      greatest(
        coalesce(o.delivery_fee, 0) + coalesce(o.boost_fee, 0),
        round(30 + (st_distance(o.shop_loc, o.drop_location) / 1000.0 * 1.3) * 14)::int
      ) as a_fee,
      (select count(distinct p.profile_id)::int
         from public.driver_presence p
         join public.vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
        where p.online and p.kind = 'BIKE' and p.location is not null
          and p.updated_at > now() - interval '5 minutes'
          and st_dwithin(o.shop_loc, p.location, public.dispatch_cfg('delivery_radius_wave2_m', 6000)::double precision)) as b_cnt,
      (select count(distinct p.profile_id)::int
         from public.driver_presence p
         join public.vehicles v on v.id = p.vehicle_id and v.status = 'ACTIVE'
        where p.online and p.kind = 'AUTO' and p.location is not null
          and p.updated_at > now() - interval '5 minutes'
          and st_dwithin(o.shop_loc, p.location, public.dispatch_cfg('delivery_radius_wave3_m', 8000)::double precision)) as a_cnt,
      coalesce((
        select sum(greatest(1, coalesce((ln->>'qty')::int, 1)))::int
          from jsonb_array_elements(coalesce(o.lines, '[]'::jsonb)) ln
      ), 0) as total_qty,
      coalesce(o.subtotal, 0) as subtotal,
      exists (
        select 1
          from jsonb_array_elements(coalesce(o.lines, '[]'::jsonb)) ln
          join public.items it on it.id = case
            when coalesce(ln->>'item_id', '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
            then (ln->>'item_id')::uuid
            else null
          end
         where upper(coalesce(it.details->>'size', '')) = 'LARGE'
            or lower(coalesce(it.details->>'requires_auto', '')) = 'true'
      ) as has_large_item
    from o
  ),
  reasoned as (
    select
      km, cur_fee, a_fee, a_cnt,
      case
        when b_cnt = 0 and a_cnt > 0 then 'NO_BIKE'
        when total_qty >= public.dispatch_cfg('auto_suggest_item_qty', 8)::int
          or subtotal >= public.dispatch_cfg('auto_suggest_subtotal', 1500)::int
          or has_large_item then 'LARGE_ORDER'
        else null::text
      end as suggest_reason
    from calc
  )
  select km, cur_fee, a_fee, greatest(0, a_fee - cur_fee), a_cnt, (suggest_reason is not null), suggest_reason
    from reasoned;
$$;

create or replace function public.buyer_choose_auto_delivery(p_order uuid)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  my uuid := public.me();
  o public.orders;
  t public.tasks;
  q record;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or o.buyer_id <> my then raise exception 'only the customer can approve auto delivery'; end if;
  if o.delivery_mode <> 'MARKETPLACE' then raise exception 'auto delivery is only available for marketplace delivery orders'; end if;
  if o.status not in ('PLACED', 'FINDING_RIDER', 'ACCEPTED', 'READY') then raise exception 'cannot change delivery vehicle now'; end if;

  select * into t from public.tasks where order_id = o.id and type = 'DELIVERY' order by created_at desc limit 1 for update;
  if not found or t.status not in ('SEARCHING', 'NO_DRIVER') then
    raise exception 'no waiting delivery found for auto upgrade';
  end if;

  select * into q from public.auto_delivery_quote(o.id);
  if q is null then raise exception 'could not calculate upfront auto delivery price'; end if;

  update public.orders
     set allow_auto_delivery = true,
         auto_delivery_fee = q.auto_fee,
         delivery_fee = q.auto_fee,
         boost_fee = 0
   where id = o.id;

  update public.tasks
     set allow_auto = true,
         fare = q.auto_fee,
         boost_fee = 0,
         status = 'SEARCHING',
         status_at = now(),
         wave_sent = 1,
         only_riders = null,
         preferred_rider = null,
         exclusive_until = null
   where id = t.id;

  perform public.push_note_team(
    o.listing_id, 'ORDER_RESILIENCE',
    'Customer approved Auto delivery · ₹' || q.auto_fee,
    'Order #' || upper(left(o.id::text, 6)) || ' is now ringing nearby autos at the upfront ₹' || q.auto_fee || ' fee.',
    'orders-for/' || o.listing_id
  );

  return jsonb_build_object('auto_fee', q.auto_fee, 'extra_fee', q.extra_fee, 'task_id', t.id);
end $$;

-- ---------- 15. grants ----------
revoke execute on function
  public.accept_order_smart(uuid, text, uuid),
  public.my_delivery_pin(uuid),
  public.complete_self_delivery(uuid, text),
  public.respond_pickup_offer(uuid, boolean),
  public.team_admins(uuid),
  public.assign_order_handler(uuid, uuid),
  public.propose_order_item_change(uuid, uuid[], text),
  public.approve_order_item_change(uuid, boolean),
  public.buyer_escape_order(uuid, text, int),
  public.boost_ride(uuid, int),
  public.report_order_issue(uuid, text, text),
  public.rider_no_show_cancel(uuid),
  public.shop_delay_release(uuid),
  public.mark_delivery_failed(uuid, text),
  public.confirm_location_note(text, uuid, text),
  public.auto_delivery_quote(uuid),
  public.buyer_choose_auto_delivery(uuid)
from public, anon;

grant execute on function
  public.accept_order_smart(uuid, text, uuid),
  public.my_delivery_pin(uuid),
  public.complete_self_delivery(uuid, text),
  public.respond_pickup_offer(uuid, boolean),
  public.team_admins(uuid),
  public.assign_order_handler(uuid, uuid),
  public.propose_order_item_change(uuid, uuid[], text),
  public.approve_order_item_change(uuid, boolean),
  public.buyer_escape_order(uuid, text, int),
  public.boost_ride(uuid, int),
  public.report_order_issue(uuid, text, text),
  public.rider_no_show_cancel(uuid),
  public.shop_delay_release(uuid),
  public.mark_delivery_failed(uuid, text),
  public.confirm_location_note(text, uuid, text),
  public.auto_delivery_quote(uuid),
  public.buyer_choose_auto_delivery(uuid)
to authenticated;

revoke execute on function public.escalate_pending_orders(), public.watch_dispatch_resilience() from public, anon, authenticated;
grant execute on function public.escalate_pending_orders(), public.watch_dispatch_resilience() to service_role;

-- ---------- 16. schedule background jobs where pg_cron is available ----------
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('bucks-escalate-orders', '* * * * *', 'select public.escalate_pending_orders()');
    perform cron.schedule('bucks-watch-resilience', '* * * * *', 'select public.watch_dispatch_resilience()');
  end if;
exception when others then null;
end $$;
