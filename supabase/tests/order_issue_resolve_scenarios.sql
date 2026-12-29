-- Scenario tests for resolve_order_issue (buyer/shop resolution + stranger refusal).
set search_path = public, extensions;

do $$
declare
  v_owner uuid; v_buyer uuid; v_stranger uuid;
  v_listing uuid; v_order uuid;
  v_failed boolean := false;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'oir_owner')::text, true);
  v_owner := (public.ensure_profile('Issue Shop', '9000015001')).id;
  insert into public.listings (kind, owner_id, title, category, area, location, status)
  values ('BUSINESS', v_owner, 'Issue Shop', 'Grocery', 'Madikeri', geo(12.4244, 75.7382), 'LIVE')
  returning id into v_listing;

  perform set_config('request.jwt.claims', json_build_object('sub', 'oir_buyer')::text, true);
  v_buyer := (public.ensure_profile('Issue Buyer', '9000015002')).id;

  perform set_config('request.jwt.claims', json_build_object('sub', 'oir_stranger')::text, true);
  v_stranger := (public.ensure_profile('Issue Stranger', '9000015003')).id;

  insert into public.orders (listing_id, buyer_id, lines, subtotal, delivery_fee, delivery_mode, status, drop_location, drop_label, accept_by, issue_flag, issue_note)
  values (v_listing, v_buyer, '[{"name":"Rice","qty":1,"price":70}]'::jsonb, 70, 20, 'PICKUP', 'DELIVERED', geo(12.4244, 75.7382), 'Town', now() + interval '10 minutes', 'PAYMENT_ISSUE', 'UTR check pending')
  returning id into v_order;

  -- Stranger cannot resolve
  perform set_config('request.jwt.claims', json_build_object('sub', 'oir_stranger')::text, true);
  begin
    perform public.resolve_order_issue(v_order, 'trying');
  exception when others then v_failed := true;
  end;
  if not v_failed then raise exception 'FAIL stranger resolved order issue'; end if;

  -- Shop resolves issue
  perform set_config('request.jwt.claims', json_build_object('sub', 'oir_owner')::text, true);
  perform public.resolve_order_issue(v_order, 'UPI confirmed in bank');

  if exists (select 1 from public.orders where id = v_order and issue_flag is not null) then
    raise exception 'FAIL issue_flag not cleared';
  end if;
  if not exists (select 1 from public.orders where id = v_order and resolution_actor = 'SHOP') then
    raise exception 'FAIL resolution_actor not set to SHOP';
  end if;

  raise notice 'ok resolve_order_issue scenarios passed';
end $$;
