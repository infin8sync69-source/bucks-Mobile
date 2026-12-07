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

-- Buyer changes their mind before the shop answers. After that the shop (or its rider) is already working on it.
create or replace function public.cancel_order(p_order uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare o orders;
begin
  select * into o from orders where id = p_order for update;
  if not found or o.buyer_id is distinct from me() then raise exception 'order not found'; end if;
  if o.status <> 'PLACED' then raise exception 'this order is already %; it can only be cancelled before the shop accepts', lower(o.status); end if;
  update orders set status = 'CANCELLED', cancelled_by = 'BUYER' where id = p_order;
end $$;

-- Shop owner or admin moves an accepted order along: READY (packed / cooked) and, for pick-up orders only,
-- DELIVERED once the buyer collects it. Delivery orders reach PICKED_UP and DELIVERED through the rider's task.
-- CANCELLED closes an accepted order nobody will complete (no rider took the delivery, the buyer cancelled the
-- delivery task, or never came to collect); not once a rider has it. An open delivery task is cancelled with it.
create or replace function public.update_order_status(p_order uuid, p_status text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare o orders;
begin
  select * into o from orders where id = p_order for update;
  if not found or not can_manage_listing(o.listing_id) then raise exception 'order not found'; end if;
  if p_status = 'READY' and o.status = 'ACCEPTED' then null;
  elsif p_status = 'DELIVERED' and o.delivery_mode = 'PICKUP' and o.status in ('ACCEPTED', 'READY') then null;
  elsif p_status = 'DELIVERED' then raise exception 'delivery orders are completed by the rider';
  elsif p_status = 'CANCELLED' and o.status in ('ACCEPTED', 'READY') then
    if exists (select 1 from tasks t where t.order_id = o.id and t.status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS', 'COMPLETED', 'PAID')) then
      raise exception 'a rider already has this order, so it can''t be cancelled now';
    end if;
    update tasks set status = 'CANCELLED' where order_id = o.id and status in ('SEARCHING', 'NO_DRIVER');
  else raise exception 'cannot go from % to %', lower(o.status), lower(p_status); end if;
  update orders set status = p_status, cancelled_by = case when p_status = 'CANCELLED' then 'SHOP' else cancelled_by end where id = p_order;
end $$;

revoke execute on function public.contact_for_order(uuid), public.cancel_order(uuid), public.update_order_status(uuid, text),
  public.place_order(uuid, jsonb, double precision, double precision, text, text, text), public.respond_order(uuid, boolean) from public, anon;
grant execute on function public.contact_for_order(uuid), public.cancel_order(uuid), public.update_order_status(uuid, text),
  public.place_order(uuid, jsonb, double precision, double precision, text, text, text), public.respond_order(uuid, boolean) to authenticated;
