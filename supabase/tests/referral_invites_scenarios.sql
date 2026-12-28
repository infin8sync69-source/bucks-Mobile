-- Scenario tests for referral_invites.sql
set search_path = public, extensions;

do $$
declare
  v_inviter uuid; v_invitee uuid; v_link jsonb; v_claim jsonb; v_err boolean; v_signups int;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'ri_a')::text, true);
  v_inviter := (public.ensure_profile('RI Inviter', '9000017001')).id;
  v_link := public.create_invite_link('RIDER', 'FOOD', 'Town', 12.4244, 75.7382, null);
  if coalesce(v_link->>'code', '') = '' or v_link->>'role' <> 'RIDER' then
    raise exception 'FAIL invalid invite link %', v_link;
  end if;
  raise notice 'ok created invite link';

  -- Cannot self-claim
  v_err := false;
  begin
    perform public.claim_invite(v_link->>'code');
  exception when others then
    v_err := true;
  end;
  if not v_err then raise exception 'FAIL self-claim allowed'; end if;
  raise notice 'ok self-claim blocked';

  -- Invitee claims code
  perform set_config('request.jwt.claims', json_build_object('sub', 'ri_b')::text, true);
  v_invitee := (public.ensure_profile('RI Invitee', '9000017002')).id;
  v_claim := public.claim_invite(v_link->>'code');
  if v_claim->>'role' <> 'RIDER' or v_claim->>'area' <> 'Town' then
    raise exception 'FAIL claim mismatch %', v_claim;
  end if;

  -- Second claim by same invitee is idempotent (signups stays 1)
  perform public.claim_invite(v_link->>'code');
  perform set_config('request.jwt.claims', json_build_object('sub', 'ri_a')::text, true);
  select signups into v_signups from public.my_invite_progress() where code = v_link->>'code';
  if v_signups <> 1 then raise exception 'FAIL expected signups=1 got %', v_signups; end if;
  raise notice 'ok invite claim recorded idempotently';
end $$;
