-- Scenario tests for post_creation_p1.sql
set search_path = public, extensions;

do $$
declare
  v_a uuid; v_b uuid; v_post uuid; v_edited public.posts; v_err boolean;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'pc_a')::text, true);
  v_a := (public.ensure_profile('PC User A', '9000016001')).id;
  perform set_config('request.jwt.claims', json_build_object('sub', 'pc_b')::text, true);
  v_b := (public.ensure_profile('PC User B', '9000016002')).id;

  perform set_config('request.jwt.claims', json_build_object('sub', 'pc_a')::text, true);
  insert into public.posts (author_id, body, visibility, client_id)
  values (v_a, 'Initial post text', 'PUBLIC', '00000000-0000-0000-0000-00000000a001')
  returning id into v_post;

  -- Duplicate client_id blocked
  v_err := false;
  begin
    insert into public.posts (author_id, body, visibility, client_id)
    values (v_a, 'Duplicate post', 'PUBLIC', '00000000-0000-0000-0000-00000000a001');
  exception when unique_violation then
    v_err := true;
  end;
  if not v_err then raise exception 'FAIL duplicate client_id allowed'; end if;
  raise notice 'ok duplicate client_id prevented';

  -- Author can edit post and edited_at is set
  v_edited := public.edit_post(v_post, 'Updated post text');
  if v_edited.body <> 'Updated post text' or v_edited.edited_at is null then
    raise exception 'FAIL edit_post did not persist update';
  end if;
  raise notice 'ok author edited post';

  -- Other user cannot edit author's post
  perform set_config('request.jwt.claims', json_build_object('sub', 'pc_b')::text, true);
  v_err := false;
  begin
    perform public.edit_post(v_post, 'Hijack attempt');
  exception when others then
    v_err := true;
  end;
  if not v_err then raise exception 'FAIL non-author edited post'; end if;
  raise notice 'ok non-author blocked from edit_post';
end $$;
