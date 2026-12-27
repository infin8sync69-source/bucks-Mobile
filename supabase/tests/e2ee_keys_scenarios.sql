-- Scenario tests for E2EE public key directory & DIRECT/GROUP vs LISTING policy boundary.
set search_path = public, extensions;

do $$
declare
  v_a uuid; v_b uuid; v_direct uuid; v_listing uuid; v_conv_l uuid;
  v_dev e2ee_devices; v_cfg conversation_e2ee;
  v_cnt int;
  v_blocked boolean := false;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'e2_alice')::text, true);
  v_a := (public.ensure_profile('Alice E2', '9000012001')).id;
  v_dev := public.register_e2ee_device(repeat('A', 64), repeat('K', 96), 'OPENMLS_V1', 'Pixel 9', 'kp-1');
  if v_dev.protocol <> 'OPENMLS_V1' then raise exception 'FAIL device register'; end if;
  raise notice 'ok registered e2ee device public key package';

  perform set_config('request.jwt.claims', json_build_object('sub', 'e2_bob')::text, true);
  v_b := (public.ensure_profile('Bob E2', '9000012002')).id;
  select count(*) into v_cnt from public.fetch_e2ee_key_packages(array[v_a]);
  if v_cnt <> 1 then raise exception 'FAIL bob could not fetch alice key package'; end if;
  raise notice 'ok fetched peer key package';

  -- Direct chat allows E2EE (requires sync)
  insert into public.syncs (requester_id, addressee_id, status)
  values (v_a, v_b, 'ACCEPTED')
  on conflict do nothing;
  v_direct := public.start_direct(v_a);
  v_cfg := public.enable_conversation_e2ee(v_direct, 'OPENMLS_V1');
  if not v_cfg.enabled or v_cfg.epoch <> 1 then raise exception 'FAIL direct e2ee enable'; end if;
  raise notice 'ok direct chat e2ee enabled';

  -- Listing/order chat MUST refuse E2EE
  perform set_config('request.jwt.claims', json_build_object('sub', 'e2_alice')::text, true);
  insert into public.listings (kind, owner_id, title, category, area, location, status)
  values ('BUSINESS', v_a, 'E2 Shop', 'Grocery', 'Madikeri', geo(12.4244, 75.7382), 'LIVE') returning id into v_listing;
  insert into public.listing_members (listing_id, profile_id, role) values (v_listing, v_a, 'OWNER') on conflict do nothing;
  perform set_config('request.jwt.claims', json_build_object('sub', 'e2_bob')::text, true);
  v_conv_l := public.start_listing_chat(v_listing);
  begin
    perform public.enable_conversation_e2ee(v_conv_l, 'OPENMLS_V1');
  exception when others then
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'FAIL listing chat allowed e2ee'; end if;
  raise notice 'ok listing chat refused e2ee';
end $$;
