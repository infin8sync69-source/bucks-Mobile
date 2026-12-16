-- Bulk CSV catalogue upsert (expanded catalog_items projection lives in migrations/product_feedback.sql).
-- Safe to run repeatedly. Apply via supabase/apply_all.sh after parity_and_activity_fixes.sql.
set search_path = public, extensions;

-- Atomic batch insert/update for CSV product imports & updates (max 500 rows per call).
-- Matches existing items strictly inside p_listing by UUID id or unique case-insensitive details.sku.
create or replace function public.bulk_upsert_items(p_listing uuid, p_rows jsonb)
returns table (row_index int, item_id uuid, operation text)
language plpgsql security definer set search_path = public, extensions as $$
declare
  uid uuid := public.me();
  rec record;
  r jsonb;
  idx int;
  cur public.items;
  v_id uuid;
  v_id_raw text;
  v_sku text;
  v_sku_matches uuid[];
  v_kind text;
  v_name text;
  v_price int;
  v_mrp int;
  v_unit text;
  v_group text;
  v_desc text;
  v_stock int;
  v_in_stock boolean;
  v_sort int;
  v_photos jsonb;
  v_photo_url text;
  v_details_in jsonb;
  v_details_merged jsonb;
  v_new_id uuid;
  v_managed text[] := array['product_id','product','variant','sku','brand','vendor','veg','tags','specs','pricing','duration'];
begin
  if uid is null then raise exception 'not signed in'; end if;
  if p_listing is null then raise exception 'listing is required'; end if;
  if not public.can_manage_listing(p_listing) then raise exception 'you do not manage this page'; end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then raise exception 'rows must be an array'; end if;
  if jsonb_array_length(p_rows) > 500 then raise exception 'too many rows in one batch (max 500)'; end if;

  for rec in select value as row_val, (ordinality - 1)::int as row_idx from jsonb_array_elements(p_rows) with ordinality loop
    r := rec.row_val;
    idx := rec.row_idx;
    if jsonb_typeof(r) <> 'object' then
      raise exception 'row %: expected object', idx + 1;
    end if;

    v_id_raw := nullif(trim(coalesce(r->>'id', '')), '');
    v_id := null;
    if v_id_raw is not null then
      begin
        v_id := v_id_raw::uuid;
      exception when invalid_text_representation then
        raise exception 'row %: invalid id %', idx + 1, v_id_raw;
      end;
    end if;

    v_kind := upper(coalesce(nullif(trim(coalesce(r->>'kind', '')), ''), 'PRODUCT'));
    v_name := left(trim(coalesce(r->>'name', '')), 80);
    if v_name = '' then
      raise exception 'row %: product name is required', idx + 1;
    end if;

    if nullif(trim(coalesce(r->>'price', '')), '') is null then
      raise exception 'row %: price is required', idx + 1;
    end if;
    begin
      v_price := (r->>'price')::int;
    exception when others then
      raise exception 'row %: price must be a whole number', idx + 1;
    end;
    if v_price < 0 then
      raise exception 'row %: price cannot be negative', idx + 1;
    end if;

    v_mrp := null;
    if nullif(trim(coalesce(r->>'mrp', '')), '') is not null then
      begin
        v_mrp := (r->>'mrp')::int;
      exception when others then
        raise exception 'row %: MRP must be a whole number', idx + 1;
      end;
      if v_mrp < v_price then
        raise exception 'row % (%): MRP (%) cannot be below price (%)', idx + 1, v_name, v_mrp, v_price;
      end if;
    end if;

    v_unit := left(trim(coalesce(r->>'unit', '')), 30);
    v_group := left(trim(coalesce(r->>'group_name', r->>'group', '')), 40);
    v_desc := left(trim(coalesce(r->>'description', '')), 1000);

    v_stock := null;
    if nullif(trim(coalesce(r->>'stock', '')), '') is not null then
      begin
        v_stock := (r->>'stock')::int;
      exception when others then
        raise exception 'row % (%): stock must be a whole number', idx + 1, v_name;
      end;
      if v_stock < 0 then
        raise exception 'row % (%): stock cannot be negative', idx + 1, v_name;
      end if;
    end if;

    v_in_stock := coalesce((r->>'in_stock')::boolean, true);
    if v_stock = 0 then v_in_stock := false; end if;

    v_sort := coalesce((r->>'sort')::int, idx);
    v_photos := case when jsonb_typeof(r->'photos') = 'array' then r->'photos' else '[]'::jsonb end;
    if not public.media_urls_ok(v_photos, p_listing, 8) then
      raise exception 'row % (%): photos must be up to 8 images inside listing-media/%/', idx + 1, v_name, p_listing;
    end if;
    v_photo_url := nullif(trim(coalesce(v_photos->0->>'url', '')), '');

    v_details_in := case when jsonb_typeof(r->'details') = 'object' then r->'details' else '{}'::jsonb end;
    v_sku := nullif(trim(coalesce(v_details_in->>'sku', '')), '');

    if v_id is null and v_sku is not null then
      select array_agg(i.id) into v_sku_matches
      from public.items i
      where i.listing_id = p_listing and lower(coalesce(i.details->>'sku', '')) = lower(v_sku);
      if coalesce(array_length(v_sku_matches, 1), 0) > 1 then
        raise exception 'row % (%): multiple items match SKU %, specify id column', idx + 1, v_name, v_sku;
      elsif coalesce(array_length(v_sku_matches, 1), 0) = 1 then
        v_id := v_sku_matches[1];
      end if;
    end if;

    if v_id is not null then
      select * into cur from public.items where id = v_id and listing_id = p_listing;
      if not found then
        raise exception 'row % (%): item % not found on this listing', idx + 1, v_name, v_id;
      end if;
      v_details_merged := (coalesce(cur.details, '{}'::jsonb) - v_managed) || jsonb_strip_nulls(v_details_in);
      update public.items
      set kind = v_kind,
          name = v_name,
          price = v_price,
          mrp = v_mrp,
          unit = v_unit,
          group_name = v_group,
          photo_url = v_photo_url,
          in_stock = v_in_stock,
          sort = v_sort,
          description = v_desc,
          stock = v_stock,
          photos = v_photos,
          details = v_details_merged
      where id = v_id and listing_id = p_listing;

      row_index := idx;
      item_id := v_id;
      operation := 'UPDATE';
      return next;
    else
      v_details_merged := jsonb_strip_nulls(v_details_in);
      insert into public.items (
        listing_id, kind, name, price, mrp, unit, group_name, photo_url, in_stock, sort, description, stock, photos, details
      ) values (
        p_listing, v_kind, v_name, v_price, v_mrp, v_unit, v_group, v_photo_url, v_in_stock, v_sort, v_desc, v_stock, v_photos, v_details_merged
      ) returning id into v_new_id;

      row_index := idx;
      item_id := v_new_id;
      operation := 'INSERT';
      return next;
    end if;
  end loop;
end $$;
revoke execute on function public.bulk_upsert_items(uuid, jsonb) from public, anon;
grant execute on function public.bulk_upsert_items(uuid, jsonb) to authenticated;
