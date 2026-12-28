-- Scenario tests for Vendor Catalogue & Price Agent (staging, circuit breakers, replay protection, 24h Undo).
-- Run ONLY against a disposable test database (never in live SQL Editor).
set search_path = public, extensions;

do $$
declare
  v_owner uuid; v_other uuid; v_listing uuid;
  v_rice uuid; v_oil uuid;
  v_st jsonb; v_app jsonb; v_undo jsonb; v_sum jsonb;
  v_err boolean;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'ag_owner')::text, true);
  v_owner := (public.ensure_profile('Agent Owner', '9000099001')).id;
  insert into public.listings (kind, owner_id, title, category, area, location, status)
  values ('BUSINESS', v_owner, 'Agent Kirana', 'Grocery', 'Madikeri', geo(12.4244, 75.7382), 'LIVE')
  returning id into v_listing;

  insert into public.items (listing_id, kind, name, price, mrp, unit, group_name, stock, in_stock)
  values (v_listing, 'PRODUCT', 'Sona Masoori Rice', 60, 70, '1 kg', 'Grains', 20, true)
  returning id into v_rice;
  insert into public.items (listing_id, kind, name, price, mrp, unit, group_name, stock, in_stock)
  values (v_listing, 'PRODUCT', 'Sunflower Oil', 140, 155, '1 L', 'Oils', 3, true)
  returning id into v_oil;

  perform set_config('request.jwt.claims', json_build_object('sub', 'ag_other')::text, true);
  v_other := (public.ensure_profile('Agent Outsider', '9000099002')).id;

  -- Outsider cannot read items or stage changes
  v_err := false;
  begin
    perform public.vendor_find_items_for_agent(v_listing, 'rice');
  exception when others then v_err := true; end;
  if not v_err then raise exception 'FAIL outsider read vendor items'; end if;

  v_err := false;
  begin
    perform public.stage_vendor_catalogue_diff(
      v_listing,
      jsonb_build_array(jsonb_build_object('item_id', v_rice, 'price', 55)),
      'hack'
    );
  exception when others then v_err := true; end;
  if not v_err then raise exception 'FAIL outsider staged vendor diff'; end if;

  -- Owner finds item fuzzily and checks daily summary
  perform set_config('request.jwt.claims', json_build_object('sub', 'ag_owner')::text, true);
  if not exists (select 1 from public.vendor_find_items_for_agent(v_listing, 'masori') where id = v_rice) then
    raise exception 'FAIL fuzzy lookup missed Sona Masoori Rice';
  end if;
  v_sum := public.vendor_daily_summary(v_listing);
  if (v_sum->>'total_items')::int <> 2 or (v_sum->>'low_stock_count')::int <> 1 then
    raise exception 'FAIL summary mismatch: %', v_sum;
  end if;

  -- Stage HIGH risk (>25% drop on Rice) and verify ack is required
  v_st := public.stage_vendor_catalogue_diff(
    v_listing,
    jsonb_build_array(jsonb_build_object('item_id', v_rice, 'price', 40)),
    'big drop'
  );
  if (v_st->>'risk_level') <> 'HIGH' then
    raise exception 'FAIL expected HIGH risk for >25%% swing: %', v_st;
  end if;

  v_err := false;
  begin
    perform public.apply_staged_catalogue_action((v_st->>'staged_id')::uuid, false);
  exception when others then v_err := true; end;
  if not v_err then raise exception 'FAIL high-risk applied without ack'; end if;

  -- Apply WITH ack succeeds and cannot be replayed
  v_app := public.apply_staged_catalogue_action((v_st->>'staged_id')::uuid, true);
  if (select price from public.items where id = v_rice) <> 40 then
    raise exception 'FAIL price did not update to 40';
  end if;
  v_err := false;
  begin
    perform public.apply_staged_catalogue_action((v_st->>'staged_id')::uuid, true);
  exception when others then v_err := true; end;
  if not v_err then raise exception 'FAIL nonce replay succeeded'; end if;

  -- Undo restores Rice back to 60
  v_undo := public.undo_catalogue_change((v_app->>'log_id')::uuid);
  if (select price from public.items where id = v_rice) <> 60 then
    raise exception 'FAIL undo did not restore price to 60';
  end if;

  -- Draft INSERT + Undo deletes draft cleanly
  v_st := public.stage_vendor_catalogue_diff(
    v_listing,
    jsonb_build_array(jsonb_build_object('op', 'INSERT', 'name', 'Jaggery Block', 'price', 85, 'unit', '500 g', 'group_name', 'Sweeteners')),
    'add jaggery'
  );
  v_app := public.apply_staged_catalogue_action((v_st->>'staged_id')::uuid, false);
  if not exists (select 1 from public.items where listing_id = v_listing and name = 'Jaggery Block') then
    raise exception 'FAIL inserted item missing';
  end if;
  perform public.undo_catalogue_change((v_app->>'log_id')::uuid);
  if exists (select 1 from public.items where listing_id = v_listing and name = 'Jaggery Block') then
    raise exception 'FAIL undo did not remove inserted item';
  end if;

  raise notice 'ok agent_catalogue scenarios passed';
end $$;
