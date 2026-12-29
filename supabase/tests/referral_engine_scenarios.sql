-- Scenario tests for secure attribution-only referral engine (no rewards).
\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
set search_path = public, extensions;

create or replace function pg_temp.check(label text, cond boolean) returns text language sql as $$
  select case when coalesce(cond, false) then 'ok ' || label else 'FAIL ' || label end
$$;
create or replace function pg_temp.expect_fail(sql text, want text) returns text language plpgsql as $$
begin
  execute sql;
  return 'FAIL (no error): ' || want;
exception when others then
  return case when sqlerrm ilike '%' || want || '%' then 'ok blocked: ' || sqlerrm else 'FAIL wrong error: ' || sqlerrm end;
end $$;

do $$
declare
  v_ref uuid; v_ref_code text;
  v_join1 uuid; v_join2 uuid; v_old uuid;
  v_prev jsonb; v_claim jsonb; v_hub jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'ref_a')::text, true);
  v_ref := (public.ensure_profile('Asha Kumar', '9000014001')).id;
  update public.profiles set area = 'Indiranagar, Bengaluru' where id = v_ref;
  select short_code into v_ref_code from public.profiles where id = v_ref;

  perform set_config('request.jwt.claims', json_build_object('sub', 'ref_b')::text, true);
  v_join1 := (public.ensure_profile('Ravi Rao', '9000014002')).id;

  perform set_config('request.jwt.claims', json_build_object('sub', 'ref_c')::text, true);
  v_join2 := (public.ensure_profile('Meena Nair', '9000014003')).id;

  perform set_config('request.jwt.claims', json_build_object('sub', 'ref_old')::text, true);
  v_old := (public.ensure_profile('Old Account', '9000014004')).id;
  update public.profiles set created_at = now() - interval '10 days' where id = v_old;

  -- Self-referral blocked on preview & claim.
  perform set_config('request.jwt.claims', json_build_object('sub', 'ref_a')::text, true);
  v_prev := public.preview_referral('bucks:ref:' || v_ref::text);
  if (v_prev->>'valid')::boolean then raise exception 'FAIL self preview allowed'; end if;
  raise notice 'ok self preview blocked';

  -- Preview via UUID masks full name & never leaks phone.
  perform set_config('request.jwt.claims', json_build_object('sub', 'ref_b')::text, true);
  v_prev := public.preview_referral('https://bucks.app/join?ref=' || v_ref::text);
  if (v_prev->>'valid')::boolean is not true or (v_prev->>'display_name') <> 'Asha K.' or (v_prev ? 'phone') then
    raise exception 'FAIL preview unsafe: %', v_prev;
  end if;
  raise notice 'ok preview masks name and hides phone';

  -- Claim via UUID succeeds & second claim is immutable (idempotent return of original).
  v_claim := public.claim_referral('bucks:ref:' || v_ref::text, 'QR');
  if (v_claim->>'referrer_id')::uuid <> v_ref or (v_claim->>'status') <> 'JOINED' then
    raise exception 'FAIL claim by UUID: %', v_claim;
  end if;
  v_claim := public.claim_referral(v_join2::text, 'UUID');
  if (v_claim->>'already_claimed')::boolean is not true or (v_claim->>'referrer_id')::uuid <> v_ref then
    raise exception 'FAIL claim not immutable: %', v_claim;
  end if;
  raise notice 'ok claim by UUID is immutable';

  -- Claim via 8-char Bucks ID succeeds.
  perform set_config('request.jwt.claims', json_build_object('sub', 'ref_c')::text, true);
  v_claim := public.claim_referral(v_ref_code, 'MANUAL');
  if (v_claim->>'referrer_id')::uuid <> v_ref or (v_claim->>'source') <> 'BUCKS_ID' then
    raise exception 'FAIL claim by Bucks ID: %', v_claim;
  end if;
  raise notice 'ok claim by Bucks ID works';

  -- Account older than 7 days blocked from claiming.
  perform set_config('request.jwt.claims', json_build_object('sub', 'ref_old')::text, true);
  begin
    perform public.claim_referral(v_ref_code, 'MANUAL');
    raise exception 'FAIL old account claimed past 7 days';
  exception when others then
    if sqlerrm not ilike '%7 days%' then raise; end if;
  end;
  raise notice 'ok 7-day claim window enforced';

  -- Qualification trigger marks QUALIFIED without rewards.
  perform public.mark_referral_qualified(v_join1);
  perform set_config('request.jwt.claims', json_build_object('sub', 'ref_a')::text, true);
  v_hub := public.my_referral_hub();
  if (v_hub->>'total_joined')::int <> 2 or (v_hub->>'total_qualified')::int <> 1 then
    raise exception 'FAIL hub counts: %', v_hub;
  end if;
  raise notice 'ok referral hub counts match (2 joined, 1 qualified)';
end $$;
