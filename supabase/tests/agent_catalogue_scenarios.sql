-- Scenario tests for Vendor Catalogue & Price Agent (staging, circuit breakers, replay protection, 24h Undo).
-- Run ONLY against a disposable test database (never in live SQL Editor).
set search_path = public, extensions;

do $$
declare
  v_owner uuid; v_other uuid; v_listing uuid;
  v_rice uuid; v_oil uuid;
  v_st jsonb; v_app jsonb; v_undo jsonb; v_sum jsonb;
  v_err boolean;
  v_err_msg text;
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
  if (v_sum->>'total_items')::int <> 2 or (v_sum->>'low_stock_count')::int <> 1
     or (v_sum->>'orders_today')::int <> 0 or (v_sum->>'revenue_today')::bigint <> 0 then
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

  -- Undo restores Rice back to 60 (no concurrent stock change)
  v_undo := public.undo_catalogue_change((v_app->>'log_id')::uuid);
  if (select price from public.items where id = v_rice) <> 60 then
    raise exception 'FAIL undo did not restore price to 60';
  end if;
  if coalesce((v_undo->>'stock_adjusted')::boolean, true) or v_undo->'stock_note' <> 'null'::jsonb then
    raise exception 'FAIL unexpected stock_adjusted on clean undo: %', v_undo;
  end if;

  -- TOCTOU circuit breaker: MEDIUM (>15%, <=25%) escalates to HIGH (>25%) after concurrent price change
  v_st := public.stage_vendor_catalogue_diff(
    v_listing,
    jsonb_build_array(jsonb_build_object('item_id', v_rice, 'price', 50)),
    'medium drop'
  );
  if (v_st->>'risk_level') <> 'MEDIUM' then
    raise exception 'FAIL expected MEDIUM risk for 60->50: %', v_st;
  end if;
  update public.items set price = 100 where id = v_rice;
  v_err := false; v_err_msg := '';
  begin
    perform public.apply_staged_catalogue_action((v_st->>'staged_id')::uuid, false);
  exception when others then
    v_err := true; v_err_msg := sqlerrm;
  end;
  if not v_err or v_err_msg not like '%price changed since preview; please preview again%' then
    raise exception 'FAIL TOCTOU >25%% swing did not abort cleanly (err=%, msg=%)', v_err, v_err_msg;
  end if;
  if (select price from public.items where id = v_rice) <> 100 then
    raise exception 'FAIL TOCTOU rollback left wrong price';
  end if;

  -- TOCTOU circuit breaker: LOW unchanged price <₹5 escalates after concurrent price raise
  update public.items set price = 4 where id = v_rice;
  v_st := public.stage_vendor_catalogue_diff(
    v_listing,
    jsonb_build_array(jsonb_build_object('item_id', v_rice, 'price', 4, 'stock', 25)),
    'restock low price'
  );
  if (v_st->>'risk_level') <> 'LOW' then
    raise exception 'FAIL expected LOW risk for unchanged price: %', v_st;
  end if;
  update public.items set price = 10 where id = v_rice;
  v_err := false; v_err_msg := '';
  begin
    perform public.apply_staged_catalogue_action((v_st->>'staged_id')::uuid, false);
  exception when others then
    v_err := true; v_err_msg := sqlerrm;
  end;
  if not v_err or v_err_msg not like '%price changed since preview; please preview again%' then
    raise exception 'FAIL TOCTOU <₹5 floor did not abort cleanly (err=%, msg=%)', v_err, v_err_msg;
  end if;
  update public.items set price = 60, stock = 20, in_stock = true where id = v_rice;

  -- 24h Undo concurrent stock safety: apply 20->50, sell 3 (cur=47), undo -> 47+(20-50)=17
  v_st := public.stage_vendor_catalogue_diff(
    v_listing,
    jsonb_build_array(jsonb_build_object('item_id', v_rice, 'price', 65, 'stock', 50)),
    'restock and nudge'
  );
  v_app := public.apply_staged_catalogue_action((v_st->>'staged_id')::uuid, false);
  update public.items set stock = 47 where id = v_rice;
  v_undo := public.undo_catalogue_change((v_app->>'log_id')::uuid);
  if (select price from public.items where id = v_rice) <> 60
     or (select stock from public.items where id = v_rice) <> 17
     or not coalesce((v_undo->>'stock_adjusted')::boolean, false)
     or coalesce(v_undo->>'stock_note', '') = '' then
    raise exception 'FAIL delta-stock undo mismatch: rice=(%,%), undo=%',
      (select price from public.items where id = v_rice),
      (select stock from public.items where id = v_rice), v_undo;
  end if;

  -- Price-only undo preserves subsequent order deduction (17 -> 12)
  v_st := public.stage_vendor_catalogue_diff(
    v_listing,
    jsonb_build_array(jsonb_build_object('item_id', v_rice, 'price', 62)),
    'small nudge'
  );
  v_app := public.apply_staged_catalogue_action((v_st->>'staged_id')::uuid, false);
  update public.items set stock = 12 where id = v_rice;
  v_undo := public.undo_catalogue_change((v_app->>'log_id')::uuid);
  if (select price from public.items where id = v_rice) <> 60
     or (select stock from public.items where id = v_rice) <> 12
     or not coalesce((v_undo->>'stock_adjusted')::boolean, false) then
    raise exception 'FAIL price-only undo overwrote concurrent stock: stock=%, undo=%',
      (select stock from public.items where id = v_rice), v_undo;
  end if;

  -- Delta-stock undo clamps at 0 and marks in_stock=false
  v_st := public.stage_vendor_catalogue_diff(
    v_listing,
    jsonb_build_array(jsonb_build_object('item_id', v_rice, 'stock', 40)),
    'big restock'
  );
  v_app := public.apply_staged_catalogue_action((v_st->>'staged_id')::uuid, false);
  update public.items set stock = 5 where id = v_rice;
  v_undo := public.undo_catalogue_change((v_app->>'log_id')::uuid);
  if (select stock from public.items where id = v_rice) <> 0
     or (select in_stock from public.items where id = v_rice)
     or not coalesce((v_undo->>'stock_adjusted')::boolean, false) then
    raise exception 'FAIL clamped delta-stock undo mismatch: undo=%', v_undo;
  end if;
  update public.items set stock = 20, in_stock = true where id = v_rice;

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
