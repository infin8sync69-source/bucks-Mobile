-- Persistent order ring alerts: RPC returning live PLACED orders awaiting action for the signed-in shop owner/admin.
-- Safe to re-run (create or replace). Pair with redeploying `supabase/functions/notify`.

create or replace function public.pending_shop_orders()
returns table (
  id uuid,
  listing_id uuid,
  listing_title text,
  buyer_id uuid,
  buyer_name text,
  subtotal integer,
  delivery_fee integer,
  delivery_mode text,
  payment text,
  status text,
  accept_by timestamptz,
  created_at timestamptz,
  assigned_to uuid,
  lines_summary text
)
language sql stable security definer set search_path = public, extensions as $$
  select
    o.id,
    o.listing_id,
    coalesce(nullif(l.title, ''), 'Your shop') as listing_title,
    o.buyer_id,
    public.pname(o.buyer_id) as buyer_name,
    o.subtotal,
    coalesce(o.delivery_fee, 0) as delivery_fee,
    coalesce(o.delivery_mode, 'MARKETPLACE') as delivery_mode,
    coalesce(o.payment, 'UPI') as payment,
    o.status,
    o.accept_by,
    o.created_at,
    o.assigned_to,
    coalesce(
      (select string_agg(coalesce(x->>'name', 'Item') || ' × ' || coalesce(x->>'qty', '1'), ', ')
       from (select jsonb_array_elements(coalesce(o.lines, '[]'::jsonb)) as x limit 3) s),
      'Order'
    ) as lines_summary
  from public.orders o
  join public.listings l on l.id = o.listing_id
  where public.me() is not null
    and o.status = 'PLACED'
    and (o.accept_by is null or o.accept_by > now() - interval '30 seconds')
    and (
      o.assigned_to = public.me()
      or exists (
        select 1 from public.listing_members lm
        where lm.listing_id = o.listing_id
          and lm.profile_id = public.me()
          and lm.role in ('OWNER', 'ADMIN')
      )
    )
  order by o.created_at desc
  limit 10;
$$;

revoke all on function public.pending_shop_orders() from public, anon;
grant execute on function public.pending_shop_orders() to authenticated;
