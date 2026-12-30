-- ============================================================================
-- Vendor Catalogue & Price Agent (staging, circuit breakers, 24h Undo)
-- All catalogue edits proposed by the Vendor Agent go through a two-phase flow:
--   1. stage_vendor_catalogue_diff(...) creates a 10-min nonce in
--      agent_staged_actions with before/after diff and server-computed risk.
--   2. apply_staged_catalogue_action(...) atomically consumes the nonce (after
--      physical tap confirmation; high-risk edits require explicit ack) and
--      records a 24h rollback snapshot in catalogue_change_log.
--   3. undo_catalogue_change(...) restores the previous prices/stock or
--      removes newly drafted items within 24 hours.
-- Safe to run more than once. Register at the end of supabase/apply_all.sh.
-- ============================================================================
set search_path = public, extensions;

create table if not exists public.agent_staged_actions (
  id           uuid primary key default public.uuid_v7(),
  actor_id     uuid not null references public.profiles on delete cascade,
  listing_id   uuid not null references public.listings on delete cascade,
  kind         text not null default 'CATALOGUE_DIFF'
               check (kind in ('CATALOGUE_DIFF')),
  summary      text not null default '',
  diff_rows    jsonb not null,
  risk_level   text not null check (risk_level in ('LOW', 'MEDIUM', 'HIGH')),
  risk_reasons jsonb not null default '[]'::jsonb,
  item_count   int not null default 0,
  expires_at   timestamptz not null,
  applied_at   timestamptz,
  created_at   timestamptz not null default now()
);
create index if not exists agent_staged_actor_idx
  on public.agent_staged_actions (actor_id, created_at desc);

create table if not exists public.catalogue_change_log (
  id               uuid primary key default public.uuid_v7(),
  listing_id       uuid not null references public.listings on delete cascade,
  actor_id         uuid not null references public.profiles on delete cascade,
  staged_action_id uuid references public.agent_staged_actions
                   on delete set null,
  summary          text not null default '',
  before_snapshot  jsonb not null,
  after_snapshot   jsonb not null,
  undo_until       timestamptz not null,
  undone_at        timestamptz,
  created_at       timestamptz not null default now()
);
create index if not exists catalogue_change_log_listing_idx
  on public.catalogue_change_log (listing_id, created_at desc);

alter table public.agent_staged_actions enable row level security;
alter table public.catalogue_change_log enable row level security;
revoke all on public.agent_staged_actions from public, anon, authenticated;
revoke all on public.catalogue_change_log from public, anon, authenticated;

-- Fuzzy lookup of a vendor's own items for the agent (strictly scoped).
create or replace function public.vendor_find_items_for_agent(
  p_listing uuid,
  p_query text default ''
) returns table (
  id uuid,
  kind text,
  name text,
  price int,
  mrp int,
  unit text,
  group_name text,
  stock int,
  in_stock boolean
)
language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  q text := btrim(coalesce(p_query, ''));
begin
  if public.me() is null then raise exception 'sign in first'; end if;
  if p_listing is null or not public.can_manage_listing(p_listing) then
    raise exception 'you do not manage this page';
  end if;

  if q = '' then
    return query
      select i.id, i.kind, i.name, i.price, i.mrp, i.unit,
             i.group_name, i.stock, i.in_stock
        from public.items i
       where i.listing_id = p_listing
       order by i.sort, i.name
       limit 51;
  else
    return query
      select i.id, i.kind, i.name, i.price, i.mrp, i.unit,
             i.group_name, i.stock, i.in_stock
        from public.items i
       where i.listing_id = p_listing
         and (
           i.name ilike '%' || q || '%'
           or i.group_name ilike '%' || q || '%'
           or extensions.similarity(lower(i.name), lower(q)) > 0.22
         )
       order by
         case when lower(i.name) = lower(q) then 0
              when i.name ilike q || '%' then 1
              when i.name ilike '%' || q || '%' then 2
              else 3 end,
         extensions.similarity(lower(i.name), lower(q)) desc,
         i.name
       limit 51;
  end if;
end $$;

-- Read-only today's summary (IST) + latest undoable catalogue change banner.
create or replace function public.vendor_daily_summary(p_listing uuid)
returns jsonb
language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_orders_today int := 0;
  v_revenue_today bigint := 0;
  v_pending int := 0;
  v_active int := 0;
  v_delivered int := 0;
  v_cancelled int := 0;
  v_total_items int := 0;
  v_oos int := 0;
  v_low int := 0;
  v_undo jsonb := null;
  v_log record;
begin
  if public.me() is null then raise exception 'sign in first'; end if;
  if p_listing is null or not public.can_manage_listing(p_listing) then
    raise exception 'you do not manage this page';
  end if;

  select
    coalesce(count(*) filter (where (o.created_at at time zone 'Asia/Kolkata')::date = v_today), 0),
    coalesce(sum(o.subtotal) filter (
      where (o.created_at at time zone 'Asia/Kolkata')::date = v_today
        and o.status in ('ACCEPTED', 'READY', 'PICKED_UP', 'SHIPPED', 'DELIVERED')
    ), 0),
    coalesce(count(*) filter (where o.status in ('PLACED', 'FINDING_RIDER')), 0),
    coalesce(count(*) filter (where o.status in ('ACCEPTED', 'READY', 'PICKED_UP', 'SHIPPED')), 0),
    coalesce(count(*) filter (
      where (o.created_at at time zone 'Asia/Kolkata')::date = v_today
        and o.status = 'DELIVERED'
    ), 0),
    coalesce(count(*) filter (
      where (o.created_at at time zone 'Asia/Kolkata')::date = v_today
        and o.status in ('CANCELLED', 'REJECTED')
    ), 0)
  into v_orders_today, v_revenue_today, v_pending, v_active, v_delivered, v_cancelled
  from public.orders o
  where o.listing_id = p_listing;

  select
    coalesce(count(*), 0),
    coalesce(count(*) filter (where not i.in_stock or coalesce(i.stock, 1) = 0), 0),
    coalesce(count(*) filter (where i.stock is not null and i.stock between 1 and 5), 0)
  into v_total_items, v_oos, v_low
  from public.items i
  where i.listing_id = p_listing;

  select l.id, l.summary, jsonb_array_length(l.before_snapshot) as item_count, l.undo_until
    into v_log
    from public.catalogue_change_log l
   where l.listing_id = p_listing
     and l.undone_at is null
     and l.undo_until > now()
   order by l.created_at desc
   limit 1;

  if found then
    v_undo := jsonb_build_object(
      'log_id', v_log.id,
      'summary', v_log.summary,
      'item_count', v_log.item_count,
      'undo_until', v_log.undo_until
    );
  end if;

  return jsonb_build_object(
    'listing_id', p_listing,
    'date_ist', v_today,
    'orders_today', coalesce(v_orders_today, 0),
    'revenue_today', coalesce(v_revenue_today, 0),
    'pending_orders', coalesce(v_pending, 0),
    'active_orders', coalesce(v_active, 0),
    'delivered_today', coalesce(v_delivered, 0),
    'cancelled_today', coalesce(v_cancelled, 0),
    'total_items', coalesce(v_total_items, 0),
    'out_of_stock_count', coalesce(v_oos, 0),
    'low_stock_count', coalesce(v_low, 0),
    'last_undo', v_undo
  );
end $$;

-- Stage up to 50 catalogue edits/drafts with server-side circuit breakers.
create or replace function public.stage_vendor_catalogue_diff(
  p_listing uuid,
  p_changes jsonb,
  p_summary text default ''
) returns jsonb
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  v_len int;
  rec record;
  r jsonb;
  v_op text;
  v_item_id uuid;
  v_seen_ids uuid[] := '{}'::uuid[];
  cur public.items;
  v_kind text;
  v_name text;
  v_unit text;
  v_group text;
  v_price int;
  v_mrp int;
  v_stock int;
  v_in_stock boolean;
  v_pct numeric;
  v_row_high boolean;
  v_any_high boolean := false;
  v_any_med boolean := false;
  v_reasons jsonb := '[]'::jsonb;
  v_diff jsonb := '[]'::jsonb;
  v_risk text := 'LOW';
  v_sum text := left(btrim(coalesce(p_summary, '')), 180);
  v_staged_id uuid;
  v_exp timestamptz := now() + interval '10 minutes';
begin
  if my is null then raise exception 'sign in first'; end if;
  if p_listing is null or not public.can_manage_listing(p_listing) then
    raise exception 'you do not manage this page';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    raise exception 'changes must be an array';
  end if;
  v_len := jsonb_array_length(p_changes);
  if v_len < 1 then raise exception 'no changes to stage'; end if;
  if v_len > 50 then raise exception 'max 50 items per batch'; end if;

  for rec in
    select value as row_val, ordinality::int as idx
      from jsonb_array_elements(p_changes) with ordinality
  loop
    r := rec.row_val;
    if jsonb_typeof(r) <> 'object' then
      raise exception 'item %: expected object', rec.idx;
    end if;
    v_op := upper(coalesce(nullif(btrim(coalesce(r->>'op', '')), ''), 'UPDATE'));
    if v_op not in ('UPDATE', 'INSERT') then
      raise exception 'item %: unsupported op %', rec.idx, v_op;
    end if;

    v_pct := null;
    v_row_high := false;

    if v_op = 'UPDATE' then
      begin
        v_item_id := (r->>'item_id')::uuid;
      exception when others then
        raise exception 'item %: valid item_id required', rec.idx;
      end;
      select * into cur from public.items
       where id = v_item_id and listing_id = p_listing;
      if not found then
        raise exception 'item %: not found on this listing', rec.idx;
      end if;
      if v_item_id = any(v_seen_ids) then
        raise exception 'item %: duplicate item_id % for %', rec.idx, v_item_id, cur.name;
      end if;
      v_seen_ids := array_append(v_seen_ids, v_item_id);

      v_price := case when r ? 'price' and nullif(btrim(coalesce(r->>'price', '')), '') is not null
        then (r->>'price')::int else cur.price end;
      if v_price < 1 then
        raise exception '%: price must be at least ₹1', cur.name;
      end if;

      if r ? 'mrp' then
        if nullif(btrim(coalesce(r->>'mrp', '')), '') is null then
          v_mrp := null;
        else
          v_mrp := (r->>'mrp')::int;
        end if;
      else
        v_mrp := cur.mrp;
      end if;
      if v_mrp is not null and v_mrp < v_price then
        raise exception '%: MRP (₹%) cannot be below price (₹%)', cur.name, v_mrp, v_price;
      end if;

      if r ? 'stock' then
        if nullif(btrim(coalesce(r->>'stock', '')), '') is null then
          v_stock := null;
        else
          v_stock := (r->>'stock')::int;
        end if;
      else
        v_stock := cur.stock;
      end if;
      if v_stock is not null and v_stock < 0 then
        raise exception '%: stock cannot be negative', cur.name;
      end if;

      if r ? 'in_stock' and jsonb_typeof(r->'in_stock') = 'boolean' then
        v_in_stock := (r->>'in_stock')::boolean;
      else
        v_in_stock := cur.in_stock;
      end if;
      if v_stock = 0 then
        v_in_stock := false;
      elsif r ? 'stock' and v_stock is not null and v_stock > 0
            and not (r ? 'in_stock' and jsonb_typeof(r->'in_stock') = 'boolean') then
        v_in_stock := true;
      end if;

      if cur.price > 0 and v_price <> cur.price then
        v_pct := round((((v_price - cur.price)::numeric / cur.price::numeric) * 100)::numeric, 1);
        if abs(v_pct) > 25 then
          v_row_high := true;
          v_any_high := true;
          v_reasons := v_reasons || jsonb_build_array(
            cur.name || ': ' || case when v_pct > 0 then '+' else '' end || v_pct || '% price change'
          );
        elsif abs(v_pct) >= 15 then
          v_any_med := true;
        end if;
      end if;
      if v_price < 5 and v_price <> cur.price then
        v_row_high := true;
        v_any_high := true;
        v_reasons := v_reasons || jsonb_build_array(cur.name || ': price below ₹5');
      end if;

      v_diff := v_diff || jsonb_build_array(jsonb_build_object(
        'op', 'UPDATE',
        'item_id', cur.id,
        'name', cur.name,
        'unit', cur.unit,
        'kind', cur.kind,
        'before', jsonb_build_object(
          'price', cur.price, 'mrp', cur.mrp,
          'stock', cur.stock, 'in_stock', cur.in_stock
        ),
        'after', jsonb_build_object(
          'price', v_price, 'mrp', v_mrp,
          'stock', v_stock, 'in_stock', v_in_stock
        ),
        'price_change_pct', v_pct,
        'high_risk', v_row_high
      ));
    else
      v_kind := upper(coalesce(nullif(btrim(coalesce(r->>'kind', '')), ''), 'PRODUCT'));
      if v_kind not in ('PRODUCT', 'SERVICE') then v_kind := 'PRODUCT'; end if;
      v_name := left(btrim(coalesce(r->>'name', '')), 80);
      if v_name = '' then raise exception 'item %: name is required', rec.idx; end if;
      if nullif(btrim(coalesce(r->>'price', '')), '') is null then
        raise exception '%: price is required', v_name;
      end if;
      v_price := (r->>'price')::int;
      if v_price is null or v_price < 1 then
        raise exception '%: price must be at least ₹1', v_name;
      end if;
      v_mrp := case when r ? 'mrp' and nullif(btrim(coalesce(r->>'mrp', '')), '') is not null
        then (r->>'mrp')::int else null end;
      if v_mrp is not null and v_mrp < v_price then
        raise exception '%: MRP (₹%) cannot be below price (₹%)', v_name, v_mrp, v_price;
      end if;
      v_unit := left(btrim(coalesce(r->>'unit', '')), 30);
      v_group := left(btrim(coalesce(r->>'group_name', '')), 40);
      v_stock := case when r ? 'stock' and nullif(btrim(coalesce(r->>'stock', '')), '') is not null
        then (r->>'stock')::int else null end;
      if v_stock is not null and v_stock < 0 then
        raise exception '%: stock cannot be negative', v_name;
      end if;
      if r ? 'in_stock' and jsonb_typeof(r->'in_stock') = 'boolean' then
        v_in_stock := (r->>'in_stock')::boolean;
      else
        v_in_stock := true;
      end if;
      if v_stock = 0 then v_in_stock := false; end if;
      if v_price < 5 then
        v_row_high := true;
        v_any_high := true;
        v_reasons := v_reasons || jsonb_build_array(v_name || ': new item priced below ₹5');
      end if;
      v_any_med := true;

      v_diff := v_diff || jsonb_build_array(jsonb_build_object(
        'op', 'INSERT',
        'name', v_name,
        'unit', v_unit,
        'group_name', v_group,
        'kind', v_kind,
        'after', jsonb_build_object(
          'price', v_price, 'mrp', v_mrp,
          'stock', v_stock, 'in_stock', v_in_stock
        ),
        'high_risk', v_row_high
      ));
    end if;
  end loop;

  if v_len > 10 then
    v_any_high := true;
    v_reasons := v_reasons || jsonb_build_array('Bulk edit affects ' || v_len || ' items (> 10)');
  end if;
  if v_any_high then
    v_risk := 'HIGH';
  elsif v_any_med or v_len >= 4 then
    v_risk := 'MEDIUM';
  else
    v_risk := 'LOW';
  end if;

  if v_sum = '' then
    v_sum := v_len || ' catalogue ' || case when v_len = 1 then 'change' else 'changes' end;
  end if;

  insert into public.agent_staged_actions (
    actor_id, listing_id, kind, summary, diff_rows, risk_level, risk_reasons, item_count, expires_at
  ) values (
    my, p_listing, 'CATALOGUE_DIFF', v_sum, v_diff, v_risk, v_reasons, v_len, v_exp
  ) returning id into v_staged_id;

  return jsonb_build_object(
    'staged_id', v_staged_id,
    'listing_id', p_listing,
    'summary', v_sum,
    'risk_level', v_risk,
    'risk_reasons', v_reasons,
    'item_count', v_len,
    'expires_at', v_exp,
    'diff_rows', v_diff
  );
end $$;

-- Consume staged nonce atomically and log 24h Undo snapshot.
create or replace function public.apply_staged_catalogue_action(
  p_staged uuid,
  p_ack_high_risk boolean default false
) returns jsonb
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  st public.agent_staged_actions;
  r jsonb;
  v_op text;
  v_id uuid;
  cur public.items;
  v_before jsonb;
  v_before_price int;
  v_after jsonb;
  v_new_price int;
  v_new_mrp int;
  v_new_stock int;
  v_new_in_stock boolean;
  v_pct numeric;
  v_row_high boolean;
  v_before_snap jsonb := '[]'::jsonb;
  v_after_snap jsonb := '[]'::jsonb;
  v_applied int := 0;
  v_skipped int := 0;
  v_skipped_items jsonb := '[]'::jsonb;
  v_result_summary text;
  v_log_id uuid;
  v_undo_until timestamptz := now() + interval '24 hours';
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into st from public.agent_staged_actions where id = p_staged for update;
  if not found or st.actor_id <> my then
    raise exception 'staged change not found';
  end if;
  if not public.can_manage_listing(st.listing_id) then
    raise exception 'you do not manage this page';
  end if;
  if st.applied_at is not null then
    raise exception 'this change was already applied';
  end if;
  if st.expires_at <= now() then
    raise exception 'this preview expired; please ask again';
  end if;
  if st.risk_level = 'HIGH' and not coalesce(p_ack_high_risk, false) then
    raise exception 'confirm high-risk warning before applying';
  end if;

  for r in select value from jsonb_array_elements(st.diff_rows) loop
    v_op := r->>'op';
    v_after := r->'after';
    if v_op = 'UPDATE' then
      v_id := (r->>'item_id')::uuid;
      select * into cur from public.items
       where id = v_id and listing_id = st.listing_id for update;
      if not found then
        v_skipped := v_skipped + 1;
        v_skipped_items := v_skipped_items || jsonb_build_array(
          coalesce(nullif(btrim(coalesce(r->>'name', '')), ''), v_id::text, 'unknown item')
        );
        continue;
      end if;

      v_before := r->'before';
      v_before_price := case
        when v_before is not null and jsonb_typeof(v_before->'price') = 'number'
          then (v_before->>'price')::int
        else null
      end;
      if v_before_price is not null and cur.price is distinct from v_before_price then
        raise exception 'price changed since preview; please preview again';
      end if;

      v_new_price := (v_after->>'price')::int;
      v_new_mrp := case when v_after->'mrp' = 'null'::jsonb or v_after->>'mrp' is null
                        then null else (v_after->>'mrp')::int end;
      v_new_stock := case when v_after->'stock' = 'null'::jsonb or v_after->>'stock' is null
                          then null else (v_after->>'stock')::int end;
      v_new_in_stock := case when jsonb_typeof(v_after->'in_stock') = 'boolean'
                             then (v_after->>'in_stock')::boolean else cur.in_stock end;
      if v_new_mrp is not null and v_new_mrp < v_new_price then
        raise exception '%: MRP (₹%) cannot be below price (₹%)', cur.name, v_new_mrp, v_new_price;
      end if;

      v_pct := null;
      v_row_high := false;
      if cur.price > 0 and v_new_price <> cur.price then
        v_pct := round((((v_new_price - cur.price)::numeric / cur.price::numeric) * 100)::numeric, 1);
        if abs(v_pct) > 25 then
          v_row_high := true;
        end if;
      end if;
      if v_new_price < 5 and v_new_price <> cur.price then
        v_row_high := true;
      end if;
      if v_row_high and st.risk_level <> 'HIGH' and not coalesce(p_ack_high_risk, false) then
        raise exception 'price changed since preview; please preview again';
      end if;

      v_before_snap := v_before_snap || jsonb_build_array(jsonb_build_object(
        'op', 'UPDATE',
        'item_id', cur.id,
        'price', cur.price,
        'mrp', cur.mrp,
        'stock', cur.stock,
        'before_stock', cur.stock,
        'after_stock', v_new_stock,
        'in_stock', cur.in_stock
      ));

      update public.items
         set price = v_new_price,
             mrp = v_new_mrp,
             stock = v_new_stock,
             in_stock = v_new_in_stock
       where id = cur.id and listing_id = st.listing_id;

      v_after_snap := v_after_snap || jsonb_build_array(jsonb_build_object(
        'op', 'UPDATE',
        'item_id', cur.id,
        'price', v_new_price,
        'mrp', v_new_mrp,
        'stock', v_new_stock,
        'in_stock', v_new_in_stock
      ));
      v_applied := v_applied + 1;
    else
      v_new_price := (v_after->>'price')::int;
      v_new_mrp := case when v_after->'mrp' = 'null'::jsonb or v_after->>'mrp' is null
                        then null else (v_after->>'mrp')::int end;
      v_new_stock := case when v_after->'stock' = 'null'::jsonb or v_after->>'stock' is null
                          then null else (v_after->>'stock')::int end;
      v_new_in_stock := case when jsonb_typeof(v_after->'in_stock') = 'boolean'
                             then (v_after->>'in_stock')::boolean else true end;
      if v_new_mrp is not null and v_new_mrp < v_new_price then
        raise exception '%: MRP (₹%) cannot be below price (₹%)',
          left(btrim(coalesce(r->>'name', '')), 80), v_new_mrp, v_new_price;
      end if;

      insert into public.items (
        listing_id, kind, name, price, mrp, unit, group_name, stock, in_stock
      ) values (
        st.listing_id,
        coalesce(nullif(r->>'kind', ''), 'PRODUCT'),
        left(btrim(r->>'name'), 80),
        v_new_price,
        v_new_mrp,
        left(btrim(coalesce(r->>'unit', '')), 30),
        left(btrim(coalesce(r->>'group_name', '')), 40),
        v_new_stock,
        v_new_in_stock
      ) returning id into v_id;

      v_before_snap := v_before_snap || jsonb_build_array(jsonb_build_object(
        'op', 'INSERT',
        'item_id', v_id
      ));
      v_after_snap := v_after_snap || jsonb_build_array(jsonb_build_object(
        'op', 'INSERT',
        'item_id', v_id,
        'name', r->>'name',
        'price', v_new_price
      ));
      v_applied := v_applied + 1;
    end if;
  end loop;

  update public.agent_staged_actions set applied_at = now() where id = st.id;

  insert into public.catalogue_change_log (
    listing_id, actor_id, staged_action_id, summary, before_snapshot, after_snapshot, undo_until
  ) values (
    st.listing_id, my, st.id, st.summary, v_before_snap, v_after_snap, v_undo_until
  ) returning id into v_log_id;

  if v_skipped > 0 then
    v_result_summary := st.summary || ' (' || v_skipped || ' skipped: ' ||
      case when v_skipped = 1 then 'item deleted' else 'items deleted' end || ')';
  else
    v_result_summary := st.summary;
  end if;

  return jsonb_build_object(
    'log_id', v_log_id,
    'listing_id', st.listing_id,
    'applied_count', v_applied,
    'skipped_count', v_skipped,
    'skipped_items', v_skipped_items,
    'summary', v_result_summary,
    'undo_until', v_undo_until
  );
end $$;

-- 24-hour 1-tap rollback for the last catalogue edit batch.
create or replace function public.undo_catalogue_change(p_log uuid)
returns jsonb
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  lg public.catalogue_change_log;
  r jsonb;
  v_op text;
  v_id uuid;
  cur public.items;
  v_before_stock int;
  v_after_stock_json jsonb;
  v_after_stock int;
  v_target_stock int;
  v_target_in_stock boolean;
  v_stock_adjusted boolean := false;
  v_adjusted_count int := 0;
  v_stock_note text := null;
  v_restored int := 0;
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into lg from public.catalogue_change_log where id = p_log for update;
  if not found or not public.can_manage_listing(lg.listing_id) then
    raise exception 'change log not found';
  end if;
  if lg.undone_at is not null then
    raise exception 'already undone';
  end if;
  if lg.undo_until <= now() then
    raise exception 'undo window (24 hours) has passed';
  end if;

  for r in select value from jsonb_array_elements(lg.before_snapshot) loop
    v_op := r->>'op';
    v_id := (r->>'item_id')::uuid;
    if v_op = 'UPDATE' then
      select * into cur from public.items
       where id = v_id and listing_id = lg.listing_id for update;
      if not found then continue; end if;

      v_before_stock := case
        when r ? 'before_stock' then
          case when r->'before_stock' = 'null'::jsonb or r->>'before_stock' is null
               then null else (r->>'before_stock')::int end
        when r->'stock' = 'null'::jsonb or r->>'stock' is null then null
        else (r->>'stock')::int
      end;

      if r ? 'after_stock' then
        v_after_stock_json := r->'after_stock';
      else
        select a->'stock' into v_after_stock_json
          from jsonb_array_elements(lg.after_snapshot) a
         where a->>'op' = 'UPDATE' and a->>'item_id' = r->>'item_id'
         limit 1;
      end if;
      v_after_stock := case
        when v_after_stock_json is null or v_after_stock_json = 'null'::jsonb
          or nullif(btrim(coalesce(v_after_stock_json #>> '{}', '')), '') is null
        then null
        else (v_after_stock_json #>> '{}')::int
      end;

      if cur.stock is distinct from v_after_stock then
        v_stock_adjusted := true;
        v_adjusted_count := v_adjusted_count + 1;
        if cur.stock is not null and v_before_stock is not null and v_after_stock is not null then
          v_target_stock := greatest(0, cur.stock + (v_before_stock - v_after_stock));
          v_target_in_stock := case
            when v_target_stock = 0 then false
            when v_before_stock = v_after_stock then cur.in_stock
            else coalesce((r->>'in_stock')::boolean, true)
          end;
        else
          v_target_stock := cur.stock;
          v_target_in_stock := case when cur.stock = 0 then false else cur.in_stock end;
        end if;
      else
        v_target_stock := v_before_stock;
        v_target_in_stock := coalesce((r->>'in_stock')::boolean, true);
      end if;

      update public.items
         set price = (r->>'price')::int,
             mrp = case when r->'mrp' = 'null'::jsonb or r->>'mrp' is null
                        then null else (r->>'mrp')::int end,
             stock = v_target_stock,
             in_stock = v_target_in_stock
       where id = cur.id and listing_id = lg.listing_id;
      v_restored := v_restored + 1;
    elsif v_op = 'INSERT' then
      delete from public.items where id = v_id and listing_id = lg.listing_id;
      if found then v_restored := v_restored + 1; end if;
    end if;
  end loop;

  update public.catalogue_change_log set undone_at = now() where id = lg.id;

  if v_stock_adjusted then
    v_stock_note := 'Stock changed since apply — adjusted safely for ' || v_adjusted_count ||
      ' item' || case when v_adjusted_count = 1 then '' else 's' end || '; please review stock.';
  end if;

  return jsonb_build_object(
    'log_id', lg.id,
    'listing_id', lg.listing_id,
    'restored_count', v_restored,
    'summary', lg.summary,
    'stock_adjusted', v_stock_adjusted,
    'stock_note', v_stock_note
  );
end $$;

revoke execute on function
  public.vendor_find_items_for_agent(uuid, text),
  public.vendor_daily_summary(uuid),
  public.stage_vendor_catalogue_diff(uuid, jsonb, text),
  public.apply_staged_catalogue_action(uuid, boolean),
  public.undo_catalogue_change(uuid)
  from public, anon;
grant execute on function
  public.vendor_find_items_for_agent(uuid, text),
  public.vendor_daily_summary(uuid),
  public.stage_vendor_catalogue_diff(uuid, jsonb, text),
  public.apply_staged_catalogue_action(uuid, boolean),
  public.undo_catalogue_change(uuid)
  to authenticated;
