-- Scenario tests for voluntary customer-consent Auto delivery with upfront pricing
-- and wave-aligned bike delivery claiming (fixes Wave 2/3 push vs can_claim mismatch).
set search_path = public, extensions;

do $$
declare
  v_shop_owner uuid; v_buyer uuid; v_bike uuid; v_auto uuid;
  v_listing uuid; v_order uuid; v_task uuid;
  v_auto_veh uuid; v_bike_veh uuid;
  v_q record;
  v_res jsonb;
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
end $$;
