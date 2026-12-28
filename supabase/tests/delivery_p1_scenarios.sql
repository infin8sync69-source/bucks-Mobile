-- Scenario tests for Delivery Partner P1 (pickup/drop assistance, photo proof, READY alert,
-- outside ping throttle, return-to-shop PIN, and masked coordination chat).
set search_path = public, extensions;

do $$
declare
  v_owner uuid; v_buyer uuid; v_driver uuid; v_stranger uuid;
  v_veh uuid; v_listing uuid; v_order uuid; v_task uuid;
  v_brief jsonb; v_chat jsonb; v_rpin text; v_err boolean;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_owner')::text, true);
  v_owner := (public.ensure_profile('P1 Kitchen', '9000021001')).id;
  insert into public.listings (kind, owner_id, title, category, area, location, status)
  values ('BUSINESS', v_owner, 'Spice Hub', 'Food', 'Madikeri', geo(12.4244, 75.7382), 'LIVE')
  returning id into v_listing;

  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_buyer')::text, true);
  v_buyer := (public.ensure_profile('P1 Buyer', '9000021002')).id;

  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_driver')::text, true);
  v_driver := (public.ensure_profile('P1 Rider', '9000021003')).id;
  insert into public.vehicles (owner_id, kind, model, plate, status)
  values (v_driver, 'BIKE', 'Activa', 'KA12P10001', 'ACTIVE') returning id into v_veh;
  insert into public.driver_presence (profile_id, vehicle_id, kind, online, location, updated_at)
  values (v_driver, v_veh, 'BIKE', true, geo(12.4260, 75.7382), now());

  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_stranger')::text, true);
  v_stranger := (public.ensure_profile('P1 Stranger', '9000021004')).id;

  insert into public.orders (listing_id, buyer_id, lines, subtotal, delivery_fee, delivery_mode, status, payment, drop_location, drop_label, accept_by)
  values (v_listing, v_buyer, '[{"name":"Biryani","qty":2,"price":180}]'::jsonb, 360, 30, 'MARKETPLACE', 'ACCEPTED', 'UPI', geo(12.4400, 75.7382), 'College Rd', now() + interval '10 min')
  returning id into v_order;

  insert into public.tasks (type, requester_id, order_id, vehicle_kind, pickup, pickup_label, drop_at, drop_label, km, fare, status, driver_id, vehicle_id, arrived_at)
  values ('DELIVERY', v_buyer, v_order, 'BIKE', geo(12.4244, 75.7382), 'Spice Hub', geo(12.4400, 75.7382), 'College Rd', 2.0, 30, 'ARRIVED', v_driver, v_veh, now() - interval '3 minutes')
  returning id into v_task;

  -- Buyer sets structured drop instructions
  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_buyer')::text, true);
  perform public.set_drop_instructions(v_order, 'LEAVE_AT_DOOR', false, 'Blue gate, 2nd floor');
  if not exists (select 1 from public.orders where id = v_order and handover_mode = 'LEAVE_AT_DOOR' and ring_bell = false and location_note = 'Blue gate, 2nd floor') then
    raise exception 'FAIL drop instructions not persisted';
  end if;
  raise notice 'ok buyer set drop instructions';

  -- Shop marks READY -> trigger rings assigned driver
  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_owner')::text, true);
  update public.orders set status = 'READY' where id = v_order;
  if not exists (select 1 from public.notifications where profile_id = v_driver and kind = 'ORDER_READY') then
    raise exception 'FAIL rider did not get ORDER_READY alert';
  end if;
  raise notice 'ok ORDER_READY alert pushed to rider';

  -- Driver reads structured brief (items, handover, note, wait timer) without phone leak
  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_driver')::text, true);
  v_brief := public.delivery_task_brief(v_task);
  if (v_brief->>'order_status') <> 'READY'
     or (v_brief->>'handover_mode') <> 'LEAVE_AT_DOOR'
     or (v_brief->>'ring_bell')::boolean <> false
     or (v_brief->>'shop_wait_s')::int < 170
     or jsonb_array_length(v_brief->'items') <> 1
     or (v_brief ? 'phone') then
    raise exception 'FAIL invalid delivery brief: %', v_brief;
  end if;
  raise notice 'ok delivery brief returned cleanly';

  -- Masked coordination chat opens with shop while ARRIVED
  v_chat := public.ensure_task_chat(v_task, 'AUTO');
  if (v_chat->>'party') <> 'SHOP' or (v_chat->>'peer_id')::uuid <> v_owner then
    raise exception 'FAIL auto task chat should target shop: %', v_chat;
  end if;
  raise notice 'ok masked shop coordination chat';

  -- Move to IN_PROGRESS, ping customer outside + verify throttle
  update public.tasks set status = 'IN_PROGRESS' where id = v_task;
  perform public.ping_customer_outside(v_task);
  v_err := false;
  begin
    perform public.ping_customer_outside(v_task);
  exception when others then v_err := true;
  end;
  if not v_err then raise exception 'FAIL outside ping throttle did not fire'; end if;
  raise notice 'ok outside ping sent and throttled';

  -- Stranger cannot submit proof; driver path validation rejects .. and other folders
  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_stranger')::text, true);
  v_err := false;
  begin
    perform public.submit_delivery_proof(v_task, v_stranger::text || '/x.jpg');
  exception when others then v_err := true;
  end;
  if not v_err then raise exception 'FAIL stranger submitted delivery proof'; end if;

  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_driver')::text, true);
  v_err := false;
  begin
    perform public.submit_delivery_proof(v_task, '../evil.jpg');
  exception when others then v_err := true;
  end;
  if not v_err then raise exception 'FAIL invalid proof path accepted'; end if;
  perform public.submit_delivery_proof(v_task, v_driver::text || '/proof1.jpg');
  if not exists (select 1 from public.orders where id = v_order and proof_photo_url = v_driver::text || '/proof1.jpg') then
    raise exception 'FAIL proof photo path not saved';
  end if;
  raise notice 'ok doorstep photo proof saved and validated';

  -- Failed delivery -> private return PIN -> wrong PIN refused -> correct PIN marks RETURNED
  perform public.mark_delivery_failed(v_task, 'Customer unreachable');
  if not exists (select 1 from public.orders where id = v_order and status = 'DELIVERY_FAILED' and return_status = 'RETURNING') then
    raise exception 'FAIL mark_delivery_failed did not set RETURNING';
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_owner')::text, true);
  v_rpin := public.my_order_return_pin(v_order);
  if v_rpin is null or length(v_rpin) <> 4 then
    raise exception 'FAIL missing return PIN: %', v_rpin;
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', 'p1_driver')::text, true);
  v_err := false;
  begin
    perform public.confirm_delivery_return(v_order, case when v_rpin = '9999' then '0000' else '9999' end);
  exception when others then
    v_err := true;
  end;
  if not v_err then raise exception 'FAIL wrong return PIN accepted'; end if;
  perform public.confirm_delivery_return(v_order, v_rpin);
  if not exists (select 1 from public.orders where id = v_order and return_status = 'RETURNED') then
    raise exception 'FAIL return confirmation did not persist RETURNED';
  end if;
  raise notice 'ok return-to-shop PIN verified and marked RETURNED';
end $$;
