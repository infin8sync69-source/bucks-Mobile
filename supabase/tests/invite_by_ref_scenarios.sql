-- Scenario tests for invite_by_ref (UUID, Bucks ID, QR payload, security checks).
set search_path = public, extensions;

do $$
declare
  v_owner uuid;
  v_admin uuid;
  v_admin_code text;
  v_rider uuid;
  v_listing uuid;
  v_inv uuid;
  v_failed boolean := false;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'ibr_owner')::text, true);
  v_owner := (public.ensure_profile('Owner Shop', '9000014001')).id;
  insert into public.listings (kind, owner_id, title, category, area, location, status)
  values ('BUSINESS', v_owner, 'Spice Corner', 'Grocery', 'Madikeri', geo(12.4244, 75.7382), 'LIVE')
  returning id into v_listing;

  perform set_config('request.jwt.claims', json_build_object('sub', 'ibr_admin')::text, true);
  select id, short_code into v_admin, v_admin_code from public.ensure_profile('Admin Helper', '9000014002');

  perform set_config('request.jwt.claims', json_build_object('sub', 'ibr_rider')::text, true);
  v_rider := (public.ensure_profile('Rider Helper', '9000014003')).id;

  -- Invite by raw UUID succeeds
  perform set_config('request.jwt.claims', json_build_object('sub', 'ibr_owner')::text, true);
  v_inv := public.invite_by_ref(v_listing, null, v_admin::text, 'ADMIN');
  if v_inv is null then raise exception 'FAIL uuid invite returned null'; end if;

  -- Duplicate pending invite by Bucks ID is refused
  v_failed := false;
  begin
    perform public.invite_by_ref(v_listing, null, v_admin_code, 'ADMIN');
  exception when others then v_failed := true;
  end;
  if not v_failed then raise exception 'FAIL duplicate invite allowed'; end if;

  -- Invite by bucks:ref:<uuid> QR payload succeeds for second user
  v_inv := public.invite_by_ref(v_listing, null, 'bucks:ref:' || v_rider::text, 'STORE_RIDER');
  if v_inv is null then raise exception 'FAIL qr ref invite returned null'; end if;

  -- Non-owner cannot invite
  perform set_config('request.jwt.claims', json_build_object('sub', 'ibr_admin')::text, true);
  v_failed := false;
  begin
    perform public.invite_by_ref(v_listing, null, v_owner::text, 'ADMIN');
  exception when others then v_failed := true;
  end;
  if not v_failed then raise exception 'FAIL non-owner invited someone'; end if;

  -- Self-invite is refused
  perform set_config('request.jwt.claims', json_build_object('sub', 'ibr_owner')::text, true);
  v_failed := false;
  begin
    perform public.invite_by_ref(v_listing, null, v_owner::text, 'ADMIN');
  exception when others then v_failed := true;
  end;
  if not v_failed then raise exception 'FAIL self invite allowed'; end if;

  raise notice 'ok invite_by_ref scenarios passed';
end $$;
