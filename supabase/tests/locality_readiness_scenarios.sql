-- Scenario tests for locality_readiness.sql (hard server truth gates).
set search_path = public, extensions;
update public.settings set value = 1 where key = 'enforce_supply_gates';

do $$
declare
  v_owner uuid; v_buyer uuid; v_bike uuid; v_sr uuid; v_auto uuid;
  v_listing uuid; v_item uuid; v_bike_v uuid; v_sr_v uuid; v_auto_v uuid;
  v_r record; v_lr record; v_err boolean; v_oid uuid; v_t public.tasks;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'lr_owner')::text, true);
  v_owner := (public.ensure_profile('LR Owner', '9000015001')).id;
  insert into public.listings (kind, owner_id, title, category, area, location, status, online)
  values ('BUSINESS', v_owner, 'LR Kirana', 'Grocery', 'Town', geo(12.4244, 75.7382), 'LIVE', true)
  returning id into v_listing;
  insert into public.items (listing_id, name, price, in_stock)
  values (v_listing, 'Milk', 30, true) returning id into v_item;

  perform set_config('request.jwt.claims', json_build_object('sub', 'lr_buyer')::text, true);
  v_buyer := (public.ensure_profile('LR Buyer', '9000015002')).id;

  -- 1. 0 riders registered: readiness = NO_LOCAL_SUPPLY and MARKETPLACE order blocked
  select * into v_r from public.shop_delivery_readiness(v_listing);
  if v_r.marketplace_state <> 'NO_LOCAL_SUPPLY' then
    raise exception 'FAIL expected NO_LOCAL_SUPPLY got %', v_r.marketplace_state;
  end if;
  v_err := false;
  begin
    perform public.place_order(v_listing, jsonb_build_array(jsonb_build_object('item_id', v_item, 'qty', 1)), 12.4300, 75.7382, 'Home', 'UPI', 'MARKETPLACE');
  exception when others then
    v_err := sqlerrm like '%NO_DELIVERY_SUPPLY%';
  end;
  if not v_err then raise exception 'FAIL marketplace order allowed with 0 riders'; end if;
  raise notice 'ok marketplace blocked when 0 riders registered';

  -- 2. PICKUP still succeeds with 0 riders
  v_oid := public.place_order(v_listing, jsonb_build_array(jsonb_build_object('item_id', v_item, 'qty', 1)), 12.4300, 75.7382, 'Town', 'UPI', 'PICKUP');
  if v_oid is null then raise exception 'FAIL pickup order blocked'; end if;
  raise notice 'ok pickup allowed with 0 riders';

  -- 3. Ride blocked with 0 vehicles registered
  v_err := false;
  begin
    perform public.request_ride('AUTO', 12.4244, 75.7382, 'Start', 12.4444, 75.7382, 'End', 2.8, 55);
  exception when others then
    v_err := sqlerrm like '%NO_VEHICLE_SUPPLY%';
  end;
  if not v_err then raise exception 'FAIL ride allowed with 0 autos registered'; end if;
  raise notice 'ok ride blocked when 0 autos registered';

  -- 4. Bike registered 2 days ago, offline: OFFLINE_NOW and blocked
  perform set_config('request.jwt.claims', json_build_object('sub', 'lr_bike')::text, true);
  v_bike := (public.ensure_profile('LR Bike', '9000015003')).id;
  insert into public.vehicles (owner_id, kind, model, plate, status)
  values (v_bike, 'BIKE', 'Scooter', 'KA12LR0001', 'ACTIVE') returning id into v_bike_v;
  insert into public.driver_presence (profile_id, vehicle_id, kind, online, location, updated_at)
  values (v_bike, v_bike_v, 'BIKE', false, geo(12.4300, 75.7382), now() - interval '2 days');

  perform set_config('request.jwt.claims', json_build_object('sub', 'lr_buyer')::text, true);
  select * into v_r from public.shop_delivery_readiness(v_listing);
  if v_r.marketplace_state <> 'OFFLINE_NOW' or v_r.bikes_registered <> 1 or v_r.bikes_online <> 0 then
    raise exception 'FAIL expected OFFLINE_NOW got %', v_r;
  end if;
  v_err := false;
  begin
    perform public.place_order(v_listing, jsonb_build_array(jsonb_build_object('item_id', v_item, 'qty', 1)), 12.4300, 75.7382, 'Home', 'UPI', 'MARKETPLACE');
  exception when others then
    v_err := sqlerrm like '%NO_ONLINE_RIDERS%';
  end;
  if not v_err then raise exception 'FAIL marketplace order allowed with offline bike'; end if;
  raise notice 'ok marketplace blocked when riders offline';

  -- 5. Bike goes online: AVAILABLE and MARKETPLACE succeeds
  update public.driver_presence set online = true, updated_at = now() where profile_id = v_bike;
  v_oid := public.place_order(v_listing, jsonb_build_array(jsonb_build_object('item_id', v_item, 'qty', 1)), 12.4300, 75.7382, 'Home', 'UPI', 'MARKETPLACE');
  if v_oid is null then raise exception 'FAIL marketplace order blocked with online bike'; end if;
  raise notice 'ok marketplace allowed when bike online';

  -- 6. Store rider assigned but offline: blocked, then online: allowed
  perform set_config('request.jwt.claims', json_build_object('sub', 'lr_sr')::text, true);
  v_sr := (public.ensure_profile('LR SR', '9000015004')).id;
  insert into public.vehicles (owner_id, kind, model, plate, status)
  values (v_sr, 'BIKE', 'Scooter', 'KA12LR0002', 'ACTIVE') returning id into v_sr_v;
  insert into public.listing_members (listing_id, profile_id, role)
  values (v_listing, v_sr, 'STORE_RIDER');
  insert into public.driver_presence (profile_id, vehicle_id, kind, online, location, updated_at)
  values (v_sr, v_sr_v, 'BIKE', false, geo(12.4260, 75.7382), now() - interval '1 hour');

  perform set_config('request.jwt.claims', json_build_object('sub', 'lr_buyer')::text, true);
  v_err := false;
  begin
    perform public.place_order(v_listing, jsonb_build_array(jsonb_build_object('item_id', v_item, 'qty', 1)), 12.4300, 75.7382, 'Home', 'UPI', 'STORE_RIDER');
  exception when others then
    v_err := sqlerrm like '%STORE_RIDERS_OFFLINE%';
  end;
  if not v_err then raise exception 'FAIL store rider order allowed while offline'; end if;
  raise notice 'ok store rider blocked while offline';

  update public.driver_presence set online = true, updated_at = now() where profile_id = v_sr;
  v_oid := public.place_order(v_listing, jsonb_build_array(jsonb_build_object('item_id', v_item, 'qty', 1)), 12.4300, 75.7382, 'Home', 'UPI', 'STORE_RIDER');
  if v_oid is null then raise exception 'FAIL store rider order blocked while online'; end if;
  raise notice 'ok store rider allowed while online';

  -- 7. Auto registered offline -> blocked, then online -> succeeds
  perform set_config('request.jwt.claims', json_build_object('sub', 'lr_auto')::text, true);
  v_auto := (public.ensure_profile('LR Auto', '9000015005')).id;
  insert into public.vehicles (owner_id, kind, model, plate, status)
  values (v_auto, 'AUTO', 'Auto', 'KA12LR0003', 'ACTIVE') returning id into v_auto_v;
  insert into public.driver_presence (profile_id, vehicle_id, kind, online, location, updated_at)
  values (v_auto, v_auto_v, 'AUTO', false, geo(12.4280, 75.7382), now() - interval '1 day');

  perform set_config('request.jwt.claims', json_build_object('sub', 'lr_buyer')::text, true);
  select * into v_lr from public.locality_readiness(12.4244, 75.7382);
  if v_lr.auto_ride_state <> 'OFFLINE_NOW' or v_lr.delivery_state <> 'AVAILABLE' then
    raise exception 'FAIL locality_readiness mismatch: %', v_lr;
  end if;
  v_err := false;
  begin
    perform public.request_ride('AUTO', 12.4244, 75.7382, 'Start', 12.4444, 75.7382, 'End', 2.8, 55);
  exception when others then
    v_err := sqlerrm like '%NO_ONLINE_DRIVERS%';
  end;
  if not v_err then raise exception 'FAIL ride allowed with offline auto'; end if;
  raise notice 'ok ride blocked when auto offline';

  update public.driver_presence set online = true, updated_at = now() where profile_id = v_auto;
  v_t := public.request_ride('AUTO', 12.4244, 75.7382, 'Start', 12.4444, 75.7382, 'End', 2.8, 55);
  if v_t.id is null then raise exception 'FAIL ride blocked with online auto'; end if;
  raise notice 'ok ride allowed when auto online';

  -- 8. report_supply_gap stores coarse cell
  perform public.report_supply_gap('CAB', 12.4244, 75.7382);
  if not exists (select 1 from public.demand_pings where area_cell = '12.42,75.74' and kind = 'CAB') then
    raise exception 'FAIL demand ping missing';
  end if;
  raise notice 'ok report_supply_gap logged coarse cell';
end $$;
