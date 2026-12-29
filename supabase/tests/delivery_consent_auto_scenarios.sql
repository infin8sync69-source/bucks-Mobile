-- Scenario tests for voluntary customer-consent Auto delivery with upfront pricing
-- and wave-aligned bike delivery claiming (fixes Wave 2/3 push vs can_claim mismatch).
set search_path = public, extensions;

do $$
declare
  v_shop_owner uuid; v_buyer uuid; v_bike uuid; v_auto uuid;
  v_listing uuid; v_order uuid; v_task uuid;
  v_auto_veh uuid; v_bike_veh uuid;
  v_q record;
  v_sr_r record;
  v_q_large record;
  v_q_boost record;
  v_order_boost uuid;
  v_task_boost uuid;
  v_order_large uuid;
  v_item_large uuid;
  v_order_item_large uuid;
  v_ord_after record;
  v_task_after record;
  v_res jsonb;
  v_res_boost jsonb;
  v_refused boolean := false;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_owner')::text, true);
  v_shop_owner := (public.ensure_profile('Auto Consent Shop', '9000013001')).id;
  insert into public.listings (kind, owner_id, title, category, area, location, status)
  values ('BUSINESS', v_shop_owner, 'Fresh Kitchen', 'Food', 'Madikeri', geo(12.4244, 75.7382), 'LIVE')
  returning id into v_listing;

  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_buyer')::text, true);
  v_buyer := (public.ensure_profile('Buyer Consent', '9000013002')).id;

  -- Register active AUTO (1 km away) and BIKE (5 km away — Wave 2 range!)
  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_auto')::text, true);
  v_auto := (public.ensure_profile('Raju Auto', '9000013003')).id;
  insert into public.vehicles (owner_id, kind, model, plate, status)
  values (v_auto, 'AUTO', 'Bajaj RE', 'KA12AA0001', 'ACTIVE') returning id into v_auto_veh;
  insert into public.driver_presence (profile_id, vehicle_id, kind, online, location, updated_at)
  values (v_auto, v_auto_veh, 'AUTO', true, geo(12.4320, 75.7382), now());

  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_bike')::text, true);
  v_bike := (public.ensure_profile('Ravi Bike', '9000013004')).id;
  insert into public.vehicles (owner_id, kind, model, plate, status)
  values (v_bike, 'BIKE', 'Activa', 'KA12BB0002', 'ACTIVE') returning id into v_bike_veh;
  insert into public.driver_presence (profile_id, vehicle_id, kind, online, location, updated_at)
  values (v_bike, v_bike_veh, 'BIKE', true, geo(12.4694, 75.7382), now());

  -- Create order + DELIVERY task (Wave 1, allow_auto = false)
  insert into public.orders (listing_id, buyer_id, lines, subtotal, delivery_fee, delivery_mode, status, drop_location, drop_label, accept_by)
  values (v_listing, v_buyer, '[{"name":"Dosa","qty":1,"price":100}]'::jsonb, 100, 36, 'MARKETPLACE', 'FINDING_RIDER', geo(12.4424, 75.7382), 'Town', now() + interval '10 minutes')
  returning id into v_order;

  insert into public.tasks (type, requester_id, order_id, vehicle_kind, pickup, pickup_label, drop_at, drop_label, km, fare, status, wave_sent, allow_auto)
  values ('DELIVERY', v_buyer, v_order, 'BIKE', geo(12.4244, 75.7382), 'Fresh Kitchen', geo(12.4424, 75.7382), 'Town', 2.6, 36, 'SEARCHING', 1, false)
  returning id into v_task;

  -- AUTO MUST NOT see or claim delivery without explicit customer consent
  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_auto')::text, true);
  if exists (select 1 from public.open_tasks_near(12.4320, 75.7382) where id = v_task) then
    raise exception 'FAIL auto saw delivery without buyer consent';
  end if;
  if public.claim_task(v_task) then
    raise exception 'FAIL auto claimed delivery without buyer consent';
  end if;
  raise notice 'ok auto blocked without customer consent';

  -- Shop owner CANNOT force auto delivery on behalf of buyer
  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_owner')::text, true);
  begin
    perform public.buyer_choose_auto_delivery(v_order);
  exception when others then
    v_refused := true;
  end;
  if not v_refused then raise exception 'FAIL shop forced auto delivery without buyer consent'; end if;
  raise notice 'ok shop cannot force auto delivery';

  -- Wave 2 bike (5 km away) cannot see Wave 1, CAN see Wave 2!
  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_bike')::text, true);
  if exists (select 1 from public.open_tasks_near(12.4694, 75.7382) where id = v_task) then
    raise exception 'FAIL bike 5km saw wave 1';
  end if;
  update public.tasks set wave_sent = 2 where id = v_task;
  if not exists (select 1 from public.open_tasks_near(12.4694, 75.7382) where id = v_task) then
    raise exception 'FAIL bike 5km could not see wave 2';
  end if;
  raise notice 'ok wave 2 bike 5km matches open_tasks_near';

  -- Buyer gets upfront quote and explicitly approves Auto delivery
  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_buyer')::text, true);
  select * into v_q from public.auto_delivery_quote(v_order);
  if v_q.auto_fee <= 0 or v_q.auto_fee < v_q.bike_fee or v_q.autos_online < 1 then
    raise exception 'FAIL invalid upfront auto quote: %', v_q;
  end if;
  v_res := public.buyer_choose_auto_delivery(v_order);
  if (v_res->>'auto_fee')::int <> v_q.auto_fee then raise exception 'FAIL auto fee mismatch'; end if;
  raise notice 'ok buyer approved upfront auto fee';

  -- AUTO can NOW see and claim the delivery at the exact upfront auto_fee
  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_auto')::text, true);
  if not exists (select 1 from public.open_tasks_near(12.4320, 75.7382) where id = v_task and fare = v_q.auto_fee) then
    raise exception 'FAIL auto could not see consented delivery at upfront fee';
  end if;
  if not public.claim_task(v_task) then
    raise exception 'FAIL auto could not claim consented delivery';
  end if;
  raise notice 'ok auto claimed consented delivery at upfront fee';

  -- AUTO_ONLY readiness + MARKETPLACE checkout allowed when bikes_online = 0 and autos_online > 0
  update public.settings set value = 1 where key = 'enforce_supply_gates';
  update public.driver_presence set online = false where profile_id = v_bike;

  perform set_config('request.jwt.claims', json_build_object('sub', 'ad_buyer')::text, true);
  select * into v_sr_r from public.shop_delivery_readiness(v_listing);
  if v_sr_r.bikes_online <> 0 or v_sr_r.autos_online < 1
     or v_sr_r.marketplace_state <> 'AUTO_ONLY'
     or not coalesce(v_sr_r.auto_suggested, false)
     or v_sr_r.auto_suggest_reason <> 'NO_BIKE' then
    raise exception 'FAIL expected AUTO_ONLY + NO_BIKE readiness, got %', v_sr_r;
  end if;
  raise notice 'ok shop_delivery_readiness reports AUTO_ONLY and NO_BIKE';

  insert into public.orders (listing_id, buyer_id, lines, subtotal, delivery_fee, boost_fee, fee_paid_by, delivery_mode, status, allow_auto_delivery, drop_location, drop_label, accept_by)
  values (v_listing, v_buyer, '[{"name":"Dosa","qty":1,"price":100}]'::jsonb, 100, 36, 20, 'BUYER', 'MARKETPLACE', 'PLACED', true, geo(12.4424, 75.7382), 'Town', now() + interval '10 minutes')
  returning id into v_order_boost;

  select * into v_ord_after from public.orders where id = v_order_boost;
  if v_ord_after.allow_auto_delivery then
    raise exception 'FAIL guard_order_supply did not force allow_auto_delivery = false on insert';
  end if;
  if public.order_collect(v_order_boost) <> 56 then
    raise exception 'FAIL order_collect expected 56 (36 + 20 boost), got %', public.order_collect(v_order_boost);
  end if;
  raise notice 'ok AUTO_ONLY checkout allowed with bike-first allow_auto_delivery = false and boost in order_collect';

  insert into public.tasks (type, requester_id, order_id, vehicle_kind, pickup, pickup_label, drop_at, drop_label, km, fare, boost_fee, status, wave_sent, allow_auto)
  values ('DELIVERY', v_buyer, v_order_boost, 'BIKE', geo(12.4244, 75.7382), 'Fresh Kitchen', geo(12.4424, 75.7382), 'Town', 2.6, 56, 20, 'SEARCHING', 1, false)
  returning id into v_task_boost;

  select * into v_q_boost from public.auto_delivery_quote(v_order_boost);
  if v_q_boost.bike_fee <> 56 or v_q_boost.auto_fee < 56
     or not coalesce(v_q_boost.auto_suggested, false)
     or v_q_boost.auto_suggest_reason <> 'NO_BIKE' then
    raise exception 'FAIL auto_delivery_quote NO_BIKE/boost fold mismatch: %', v_q_boost;
  end if;

  v_res_boost := public.buyer_choose_auto_delivery(v_order_boost);
  select * into v_ord_after from public.orders where id = v_order_boost;
  select * into v_task_after from public.tasks where id = v_task_boost;
  if not v_ord_after.allow_auto_delivery
     or v_ord_after.delivery_fee <> v_q_boost.auto_fee
     or v_ord_after.auto_delivery_fee <> v_q_boost.auto_fee
     or v_ord_after.boost_fee <> 0
     or not v_task_after.allow_auto
     or v_task_after.fare <> v_q_boost.auto_fee
     or v_task_after.boost_fee <> 0
     or (v_res_boost->>'auto_fee')::int <> v_q_boost.auto_fee
     or public.order_collect(v_order_boost) <> v_q_boost.auto_fee then
    raise exception 'FAIL boost_fee reset/fold mismatch: order=% task=% res=% collect=%', v_ord_after, v_task_after, v_res_boost, public.order_collect(v_order_boost);
  end if;
  raise notice 'ok buyer_choose_auto_delivery folds prior boost and resets boost_fee = 0';

  -- LARGE_ORDER suggestion when bike IS online (qty >= 8 and item details.size = LARGE)
  update public.driver_presence set online = true, updated_at = now() where profile_id = v_bike;

  insert into public.orders (listing_id, buyer_id, lines, subtotal, delivery_fee, delivery_mode, status, drop_location, drop_label, accept_by)
  values (v_listing, v_buyer, '[{"name":"Rice Bag","qty":8,"price":100}]'::jsonb, 800, 36, 'MARKETPLACE', 'FINDING_RIDER', geo(12.4424, 75.7382), 'Town', now() + interval '10 minutes')
  returning id into v_order_large;

  select * into v_q_large from public.auto_delivery_quote(v_order_large);
  if not coalesce(v_q_large.auto_suggested, false) or v_q_large.auto_suggest_reason <> 'LARGE_ORDER' then
    raise exception 'FAIL expected LARGE_ORDER for qty=8, got %', v_q_large;
  end if;

  insert into public.items (listing_id, name, price, in_stock, details)
  values (v_listing, 'LPG Cylinder', 100, true, '{"size":"LARGE"}'::jsonb)
  returning id into v_item_large;

  insert into public.orders (listing_id, buyer_id, lines, subtotal, delivery_fee, delivery_mode, status, drop_location, drop_label, accept_by)
  values (v_listing, v_buyer, jsonb_build_array(jsonb_build_object('item_id', v_item_large, 'name', 'LPG Cylinder', 'qty', 1, 'price', 100)), 100, 36, 'MARKETPLACE', 'FINDING_RIDER', geo(12.4424, 75.7382), 'Town', now() + interval '10 minutes')
  returning id into v_order_item_large;

  select * into v_q_large from public.auto_delivery_quote(v_order_item_large);
  if not coalesce(v_q_large.auto_suggested, false) or v_q_large.auto_suggest_reason <> 'LARGE_ORDER' then
    raise exception 'FAIL expected LARGE_ORDER for item details.size=LARGE, got %', v_q_large;
  end if;
  raise notice 'ok auto_delivery_quote suggests LARGE_ORDER for qty>=8 and size=LARGE';
end $$;
