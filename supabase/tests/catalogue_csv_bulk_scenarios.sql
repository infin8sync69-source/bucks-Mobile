\set ON_ERROR_STOP 1
\pset format unaligned
\pset tuples_only on
-- Scenario suite for bulk_upsert_items() and extended catalog_items() projection (catalogue_csv_bulk.sql).
-- Every check prints "ok, ..." or "FAIL ...".

create or replace function pg_temp.as_user(u text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u)::text, false)
$$;
create or replace function pg_temp.check(ok boolean, what text) returns text language sql as $$
  select case when coalesce(ok, false) then 'ok, ' || what else 'FAIL ' || what end
$$;

select pg_temp.check(
  exists (select 1 from pg_proc where proname = 'bulk_upsert_items' and pronamespace = 'public'::regnamespace),
  'bulk_upsert_items exists'
);
select pg_temp.check(
  not has_function_privilege('anon', 'public.bulk_upsert_items(uuid, jsonb)', 'execute'),
  'anon cannot execute bulk_upsert_items'
);
select pg_temp.check(
  has_function_privilege('authenticated', 'public.bulk_upsert_items(uuid, jsonb)', 'execute'),
  'authenticated can execute bulk_upsert_items'
);

set role authenticated;
select pg_temp.as_user('csv_owner'); select (public.ensure_profile('Asha (CSV owner)', '9000000501')).id is not null;
select pg_temp.as_user('csv_other'); select (public.ensure_profile('Ravi (stranger)', '9000000502')).id is not null;

select pg_temp.as_user('csv_owner');
insert into public.listings (kind, owner_id, title, category, area, type_key)
values ('BUSINESS', public.me(), 'CSV Test Store', 'Grocery', 'Indiranagar', 'RETAIL_SHOP');

-- 1. Bulk insert two rows (one with stock=0 forcing in_stock=false)
-- The function's writes are not visible to the statement that called it, so the checks run in the next statement.
create temp table csv_ins on commit preserve rows as
  select * from public.bulk_upsert_items(
    (select id from public.listings where title = 'CSV Test Store' limit 1),
    jsonb_build_array(
      jsonb_build_object(
        'kind', 'PRODUCT',
        'name', 'Sona Masoori Rice',
        'price', 62,
        'mrp', 75,
        'unit', '1 kg',
        'group', 'Grains',
        'description', 'Aged raw rice',
        'stock', 20,
        'in_stock', true,
        'sort', 0,
        'photos', '[]'::jsonb,
        'details', jsonb_build_object(
          'sku', 'RICE-1KG',
          'brand', 'Organic Valley',
          'veg', true,
          'tags', 'rice,organic',
          'specs', jsonb_build_object('Grain', 'Medium')
        )
      ),
      jsonb_build_object(
        'kind', 'PRODUCT',
        'name', 'Toor Dal',
        'price', 140,
        'stock', 0,
        'in_stock', true,
        'details', jsonb_build_object('sku', 'DAL-1KG')
      )
    )
  );
select pg_temp.check(
  (select count(*) from csv_ins where operation = 'INSERT') = 2
  and (select not in_stock from public.items where listing_id = (select id from public.listings where title = 'CSV Test Store' limit 1) and name = 'Toor Dal'),
  'bulk_upsert_items inserts 2 rows and forces stock=0 in_stock=false'
);

-- 2. SKU-matched case-insensitive update preserves identity and updates details + catalog_items projection
create temp table csv_upd on commit preserve rows as
  select * from public.bulk_upsert_items(
    (select id from public.listings where title = 'CSV Test Store' limit 1),
    jsonb_build_array(
      jsonb_build_object(
        'kind', 'PRODUCT',
        'name', 'Sona Masoori Rice Premium',
        'price', 68,
        'mrp', 80,
        'unit', '1 kg',
        'group', 'Grains',
        'description', 'New crop aged rice',
        'stock', 12,
        'in_stock', true,
        'details', jsonb_build_object(
          'sku', 'rice-1kg',
          'brand', 'Organic Valley',
          'veg', true,
          'tags', 'rice,organic,premium',
          'specs', jsonb_build_object('Grain', 'Medium', 'Origin', 'Karnataka')
        )
      )
    )
  );
select pg_temp.check(
  (select operation from csv_upd limit 1) = 'UPDATE'
  and (select count(*) from public.items where listing_id = (select id from public.listings where title = 'CSV Test Store' limit 1)) = 2
  and (select details->'specs'->>'Origin' from public.catalog_items((select id from public.listings where title = 'CSV Test Store' limit 1)) where price = 68 limit 1) = 'Karnataka'
  and (select details->>'tags' from public.catalog_items((select id from public.listings where title = 'CSV Test Store' limit 1)) where price = 68 limit 1) = 'rice,organic,premium',
  'case-insensitive SKU update and catalog_items projection for tags and specs'
);

-- 3. Permission check: non-manager cannot upsert. The id is taken as the owner (a stranger may not see the listing at all), so the
-- call really reaches the manager check.
select set_config('csv.lid', (select id::text from public.listings where title = 'CSV Test Store' limit 1), false) is not null;
select pg_temp.as_user('csv_other');
do $$
declare
  v_lid uuid;
  v_denied boolean := false;
  v_err text := 'no error';
begin
  v_lid := current_setting('csv.lid')::uuid;
  begin
    perform public.bulk_upsert_items(v_lid, jsonb_build_array(jsonb_build_object('name', 'Hacked', 'price', 1)));
  exception when others then
    v_err := sqlerrm;
    v_denied := position('do not manage' in sqlerrm) > 0;
  end;
  if not v_denied then raise exception 'FAIL non-manager was not refused as expected (listing %, got: %)', v_lid, v_err; end if;
end $$;
select 'ok, non-manager blocked from bulk_upsert_items';

-- 4. MRP validation check: rejects mrp < price
select pg_temp.as_user('csv_owner');
do $$
declare
  v_lid uuid;
  v_rejected boolean := false;
begin
  select id into v_lid from public.listings where title = 'CSV Test Store' limit 1;
  begin
    perform public.bulk_upsert_items(v_lid, jsonb_build_array(jsonb_build_object('name', 'Bad Price', 'price', 100, 'mrp', 80)));
  exception when others then
    v_rejected := position('cannot be below price' in sqlerrm) > 0;
  end;
  if not v_rejected then raise exception 'FAIL mrp below price was not rejected'; end if;
end $$;
select 'ok, mrp below price rejected cleanly';
