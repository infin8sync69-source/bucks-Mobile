-- Bucks: commerce (cart, checkout, orders, vendor inbox). Applied after schema.sql; safe to re-run.
set search_path = public, extensions;

-- Who cancelled an order, so the buyer and the shop each get the right words (and the buyer who already paid knows to ask for a refund).
alter table public.orders add column if not exists cancelled_by text check (cancelled_by in ('BUYER', 'SHOP'));

-- The shop side sees the buyer from PLACED. The buyer gets the owner's phone and UPI link once the shop has accepted (or cancelled
-- an accepted order, so a buyer who paid can call about the refund). SHIPPED (ecommerce.sql) counts as live for both sides.
create or replace function public.contact_for_order(p_order uuid) returns table (phone text, upi_uri text, name text)
language sql stable security definer set search_path = public, extensions as $$
  select pp.phone,
         case when o.buyer_id = public.me() then pp.upi_uri else null end,
         p.name
  from orders o
  join listings l on l.id = o.listing_id
  join profiles p on p.id = case when o.buyer_id = public.me() then l.owner_id else o.buyer_id end
  left join profile_private pp on pp.profile_id = p.id
  where o.id = p_order
    and ((o.buyer_id = public.me() and (o.status in ('ACCEPTED', 'READY', 'PICKED_UP', 'SHIPPED', 'DELIVERED') or (o.status = 'CANCELLED' and o.cancelled_by = 'SHOP')))
      or (public.can_manage_listing(o.listing_id) and (o.status in ('PLACED', 'ACCEPTED', 'READY', 'PICKED_UP', 'SHIPPED', 'DELIVERED') or (o.status = 'CANCELLED' and o.cancelled_by = 'SHOP'))))
$$;

revoke execute on function public.contact_for_order(uuid),
  public.place_order(uuid, jsonb, double precision, double precision, text, text, text) from public, anon;
grant execute on function public.contact_for_order(uuid),
  public.place_order(uuid, jsonb, double precision, double precision, text, text, text) to authenticated;
