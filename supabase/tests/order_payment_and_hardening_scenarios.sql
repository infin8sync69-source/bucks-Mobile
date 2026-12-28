-- Scenario tests for order payment confirmation (buyer_claim_payment, vendor_confirm_payment)
-- and rate-limit triggers on referral_invites & demand_pings.
set search_path = public, extensions;

do $$
declare
  v_owner uuid;
  v_buyer uuid;
  v_other uuid;
  v_listing uuid;
  v_order uuid;
  v_st text;
  v_refused boolean := false;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'pay_owner')::text, true);
  v_owner := (public.ensure_profile('Pay Shop Owner', '9000014001')).id;
  insert into public.listings (kind, owner_id, title, category, area, location, status)
  values ('BUSINESS', v_owner, 'Spice Mart', 'Groceries', 'Madikeri', geo(12.4244, 75.7382), 'LIVE')
  returning id into v_listing;

  perform set_config('request.jwt.claims', json_build_object('sub', 'pay_buyer')::text, true);
  v_buyer := (public.ensure_profile('Pay Buyer', '9000014002')).id;

  perform set_config('request.jwt.claims', json_build_object('sub', 'pay_other')::text, true);
  v_other := (public.ensure_profile('Pay Stranger', '9000014003')).id;

  insert into public.orders (listing_id, buyer_id, lines, subtotal, delivery_fee, delivery_mode, payment, status, drop_location, drop_label, accept_by)
  values (v_listing, v_buyer, '[{"name":"Sugar","qty":1,"price":50}]'::jsonb, 50, 0, 'PICKUP', 'UPI', 'ACCEPTED', geo(12.4244, 75.7382), 'Shop', now() + interval '10 minutes')
  returning id into v_order;

  -- Stranger cannot claim or confirm payment
  begin
    perform public.buyer_claim_payment(v_order, 'UTR123');
  exception when others then v_refused := true;
  end;
  if not v_refused then raise exception 'FAIL stranger claimed payment'; end if;

  v_refused := false;
  begin
    perform public.vendor_confirm_payment(v_order, true);
  exception when others then v_refused := true;
  end;
  if not v_refused then raise exception 'FAIL stranger confirmed payment'; end if;

  -- Buyer cannot confirm their own payment
  perform set_config('request.jwt.claims', json_build_object('sub', 'pay_buyer')::text, true);
  v_refused := false;
  begin
    perform public.vendor_confirm_payment(v_order, true);
  exception when others then v_refused := true;
  end;
  if not v_refused then raise exception 'FAIL buyer confirmed own payment'; end if;

  -- Buyer claims UPI payment with UTR reference
  v_st := public.buyer_claim_payment(v_order, '  412345678901  ');
  if v_st <> 'CLAIMED' then raise exception 'FAIL expected CLAIMED, got %', v_st; end if;
  if (select payment_ref from public.orders where id = v_order) <> '412345678901' then
    raise exception 'FAIL payment_ref not trimmed/saved';
  end if;

  -- Shop marks not received -> DISPUTED
  perform set_config('request.jwt.claims', json_build_object('sub', 'pay_owner')::text, true);
  v_st := public.vendor_confirm_payment(v_order, false);
  if v_st <> 'DISPUTED' then raise exception 'FAIL expected DISPUTED, got %', v_st; end if;

  -- Shop confirms received -> CONFIRMED, clears PAYMENT_ISSUE
  v_st := public.vendor_confirm_payment(v_order, true);
  if v_st <> 'CONFIRMED' then raise exception 'FAIL expected CONFIRMED, got %', v_st; end if;
  if (select issue_flag from public.orders where id = v_order) is not null then
    raise exception 'FAIL PAYMENT_ISSUE was not cleared';
  end if;

  -- Confirming again from buyer returns CONFIRMED (idempotent, doesn't downgrade)
  perform set_config('request.jwt.claims', json_build_object('sub', 'pay_buyer')::text, true);
  v_st := public.buyer_claim_payment(v_order, 'NEWREF');
  if v_st <> 'CONFIRMED' then raise exception 'FAIL confirmed order downgraded to %', v_st; end if;

  raise notice 'ok payment confirm lifecycle verified';
end $$;
