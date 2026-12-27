-- Scenario tests for multi-party group calls and seamless 1:1 -> 3-way promotion.
set search_path = public, extensions;

do $$
declare
  ok_count int := 0;
  v_a uuid; v_b uuid; v_c uuid;
  v_conv uuid; v_call calls; v_room call_rooms; v_room2 call_rooms;
  v_part call_participants;
begin
  perform set_config('request.jwt.claim.sub', 'gc_alice', true);
  v_a := (public.ensure_profile('Alice', '9000011001')).id;

  perform set_config('request.jwt.claim.sub', 'gc_bob', true);
  v_b := (public.ensure_profile('Bob', '9000011002')).id;

  perform set_config('request.jwt.claim.sub', 'gc_charlie', true);
  v_c := (public.ensure_profile('Charlie', '9000011003')).id;

  -- Alice starts a group conversation and group call
  perform set_config('request.jwt.claim.sub', 'gc_alice', true);
  v_conv := public.create_group('Weekend Trip', array[v_b, v_c]);
  v_room := public.create_call_room(v_conv, 'AUDIO', 'GROUP', 'Trip huddle', array[v_b, v_c]);
  if v_room.status <> 'LIVE' or v_room.mode <> 'GROUP' then raise exception 'FAIL group room create'; end if;
  raise notice 'ok group call room created';
  ok_count := ok_count + 1;

  -- Bob joins, then Charlie declines
  perform set_config('request.jwt.claim.sub', 'gc_bob', true);
  v_part := public.respond_call_room(v_room.id, 'JOINED');
  if v_part.state <> 'JOINED' then raise exception 'FAIL bob join'; end if;
  perform set_config('request.jwt.claim.sub', 'gc_charlie', true);
  v_part := public.respond_call_room(v_room.id, 'DECLINED');
  if v_part.state <> 'DECLINED' then raise exception 'FAIL charlie decline'; end if;
  raise notice 'ok group join and decline';

  -- Host ends room cleanly
  perform set_config('request.jwt.claim.sub', 'gc_alice', true);
  v_room := public.end_call_room(v_room.id);
  if v_room.status <> 'ENDED' then raise exception 'FAIL end group room'; end if;
  raise notice 'ok group room ended';

  -- 1:1 call promoted seamlessly to 3-way reusing exact same LiveKit room_name
  v_conv := public.start_direct(v_b);
  v_call := public.start_call(v_conv, 'AUDIO');
  perform set_config('request.jwt.claim.sub', 'gc_bob', true);
  perform public.answer_call(v_call.id);

  perform set_config('request.jwt.claim.sub', 'gc_alice', true);
  v_room := public.promote_call_to_room(v_call.id, array[v_c]);
  if v_room.room_name <> v_call.room_name then raise exception 'FAIL promote must reuse room_name'; end if;
  if not exists (select 1 from call_participants where room_id = v_room.id and profile_id = v_c and state = 'INVITED') then
    raise exception 'FAIL charlie not invited';
  end if;
  -- Promoting again is idempotent (same room id)
  v_room2 := public.promote_call_to_room(v_call.id, array[v_c]);
  if v_room2.id <> v_room.id then raise exception 'FAIL promote not idempotent'; end if;
  raise notice 'ok 1:1 promoted to 3-way reusing room_name';

  -- Waiting room & admit check
  v_room := public.create_call_room(null, 'VIDEO', 'CONSULT', 'Pro consult', array[v_b], null, true);
  perform set_config('request.jwt.claim.sub', 'gc_bob', true);
  v_part := public.respond_call_room(v_room.id, 'JOINED');
  if v_part.state <> 'WAITING' then raise exception 'FAIL waiting room did not hold guest'; end if;
  perform set_config('request.jwt.claim.sub', 'gc_alice', true);
  v_part := public.admit_call_participant(v_room.id, v_b, 'SPEAKER');
  if v_part.state <> 'JOINED' then raise exception 'FAIL host admit failed'; end if;
  raise notice 'ok waiting room and host admit';

  -- Clean up
  perform public.end_call_room(v_room.id);
end $$;
