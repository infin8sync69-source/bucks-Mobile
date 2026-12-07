-- Placing an order exactly once. Apply after the other migrations (supabase/apply_all.sh does). Idempotent; additive only.
--
-- Checkout used to call place_order / place_order_ship with nothing that identifies the attempt. When the order went in but the answer
-- was lost (a dropped mobile connection, a timeout), the shop's part stayed in the cart and "Place order" again made a second order and
-- took the stock a second time. The apps now send a reference (a UUID made once per shop's part of the cart, and kept until that part
-- changes) through place_order_once / place_order_ship_once: the same reference from the same buyer returns the order it already made.
--
-- place_order and place_order_ship are not touched, so app versions that still call them keep working, and the order rules stay in one
-- place (place_order in schema.sql, place_order_ship in ecommerce.sql). The wrappers take the buyer's order lock first (the same key place_order takes again, which is
-- re-entrant within a transaction), so two copies of one request arriving together cannot both get past the lookup.

alter table public.orders add column if not exists client_ref uuid;
create unique index if not exists orders_buyer_client_ref_idx on public.orders (buyer_id, client_ref) where client_ref is not null;

-- The order this buyer already placed with this reference, or null. Refuses a reference reused for another shop (a client bug, not a retry).
create or replace function public.order_by_ref(p_buyer uuid, p_ref uuid, p_listing uuid) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare o orders;
begin
  if p_ref is null then raise exception 'this order has no reference; update Bucks and try again'; end if;
  perform pg_advisory_xact_lock(hashtextextended('order:' || p_buyer::text, 0));
  select * into o from orders where buyer_id = p_buyer and client_ref = p_ref;
  if not found then return null; end if;
  if o.listing_id <> p_listing then raise exception 'this order reference was already used for another shop'; end if;
  return o.id;
end $$;

create or replace function public.place_order_once(p_ref uuid, p_listing uuid, p_lines jsonb, p_lat double precision, p_lng double precision,
                                                   p_drop_label text, p_payment text, p_mode text)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := public.me(); oid uuid;
begin
  if my is null then raise exception 'not signed in'; end if;
  oid := public.order_by_ref(my, p_ref, p_listing);
  if oid is not null then return oid; end if;
  oid := public.place_order(p_listing, p_lines, p_lat, p_lng, p_drop_label, p_payment, p_mode);
  update orders set client_ref = p_ref where id = oid;
  return oid;
end $$;

create or replace function public.place_order_ship_once(p_ref uuid, p_listing uuid, p_lines jsonb, p_address jsonb, p_payment text)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := public.me(); oid uuid;
begin
  if my is null then raise exception 'sign in first'; end if;
  oid := public.order_by_ref(my, p_ref, p_listing);
  if oid is not null then return oid; end if;
  oid := public.place_order_ship(p_listing, p_lines, p_address, p_payment);
  update orders set client_ref = p_ref where id = oid;
  return oid;
end $$;

revoke execute on function public.order_by_ref(uuid, uuid, uuid) from public, anon, authenticated;
revoke execute on function public.place_order_once(uuid, uuid, jsonb, double precision, double precision, text, text, text),
  public.place_order_ship_once(uuid, uuid, jsonb, jsonb, text) from public, anon;
grant execute on function public.place_order_once(uuid, uuid, jsonb, double precision, double precision, text, text, text),
  public.place_order_ship_once(uuid, uuid, jsonb, jsonb, text) to authenticated;
