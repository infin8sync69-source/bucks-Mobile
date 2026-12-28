-- Scenario tests for Business Profile Documents (onboarding docs visibility: PUBLIC / ON_REQUEST / PRIVATE).
set search_path = public, extensions;

do $$
declare
  v_owner uuid; v_visitor uuid; v_listing uuid;
  v_doc_gst uuid; v_doc_id uuid; v_sd uuid;
  v_err boolean;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_owner')::text, true);
  v_owner := (public.ensure_profile('BP Owner', '9000031001')).id;
  insert into public.listings (kind, owner_id, title, category, area, location, status)
  values ('BUSINESS', v_owner, 'Coorg Spice Co', 'Grocery', 'Madikeri', geo(12.4244, 75.7382), 'LIVE')
  returning id into v_listing;

  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_visitor')::text, true);
  v_visitor := (public.ensure_profile('BP Visitor', '9000031002')).id;

  -- Insert onboarding compliance docs (private by default)
  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_owner')::text, true);
  insert into public.listing_documents (listing_id, doc_type, path, number, status, uploaded_by)
  values (v_listing, 'GSTIN', v_owner::text || '/gst-cert.pdf', '29ABCDE1234F1Z5', 'VERIFIED', v_owner)
  returning id into v_doc_gst;

  insert into public.listing_documents (listing_id, doc_type, path, number, status, uploaded_by)
  values (v_listing, 'OWNER_ID', v_owner::text || '/owner-id.jpg', '', 'VERIFIED', v_owner)
  returning id into v_doc_id;

  -- Visitor cannot list owner's compliance docs or see unshared docs in showcase_docs
  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_visitor')::text, true);
  v_err := false;
  begin
    perform * from public.my_listing_uploaded_docs(v_listing);
  exception when others then v_err := true;
  end;
  if not v_err then raise exception 'FAIL visitor read my_listing_uploaded_docs'; end if;
  if exists (select 1 from public.showcase_docs(v_listing)) then
    raise exception 'FAIL unshared compliance doc leaked to visitor';
  end if;
  raise notice 'ok compliance docs stay private by default';

  -- Owner sees both docs, OWNER_ID flagged sensitive = true
  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_owner')::text, true);
  if not exists (select 1 from public.my_listing_uploaded_docs(v_listing) where id = v_doc_id and sensitive = true and visibility = 'PRIVATE') then
    raise exception 'FAIL OWNER_ID not flagged sensitive + PRIVATE';
  end if;
  if not exists (select 1 from public.my_listing_uploaded_docs(v_listing) where id = v_doc_gst and visibility = 'PRIVATE') then
    raise exception 'FAIL GSTIN not listed for owner';
  end if;

  -- Owner publishes GSTIN as ON_REQUEST -> visitor sees locked card, cannot open
  v_sd := public.publish_listing_doc(v_doc_gst, 'ON_REQUEST');
  if v_sd is null then raise exception 'FAIL publish ON_REQUEST returned null'; end if;

  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_visitor')::text, true);
  if not exists (select 1 from public.showcase_docs(v_listing) where id = v_sd and visibility = 'ON_REQUEST' and can_open = false) then
    raise exception 'FAIL visitor did not see locked ON_REQUEST doc';
  end if;
  raise notice 'ok ON_REQUEST shows locked card to visitor';

  -- Owner switches GSTIN to PUBLIC -> visitor can open
  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_owner')::text, true);
  perform public.publish_listing_doc(v_doc_gst, 'PUBLIC');
  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_visitor')::text, true);
  if not exists (select 1 from public.showcase_docs(v_listing) where id = v_sd and visibility = 'PUBLIC' and can_open = true) then
    raise exception 'FAIL visitor could not open PUBLIC doc';
  end if;
  raise notice 'ok PUBLIC doc openable by visitor';

  -- Owner switches GSTIN back to PRIVATE -> hidden from visitor again
  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_owner')::text, true);
  perform public.publish_listing_doc(v_doc_gst, 'PRIVATE');
  perform set_config('request.jwt.claims', json_build_object('sub', 'bp_visitor')::text, true);
  if exists (select 1 from public.showcase_docs(v_listing) where id = v_sd) then
    raise exception 'FAIL PRIVATE doc still visible to visitor';
  end if;
  raise notice 'ok PRIVATE hides doc from visitor';
end $$;
