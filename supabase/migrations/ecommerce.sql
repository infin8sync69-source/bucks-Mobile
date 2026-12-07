-- ============================================================================
-- Bucks: e-commerce (ship anywhere in India) and direct recommendations (bucks_29)
--  1. A store can ship: details.ships_india = true, with details.ship_fee, details.free_ship_above, details.dispatch_days.
--     Such a store shows up in search for everybody, not only nearby.
--  2. Orders can be delivery_mode SHIP: the buyer gives an address (kept in the address book), the store accepts (24 hours), ships it with a
--     carrier and tracking number (or delivers it itself), and either side marks it delivered. No Bucks rider is involved.
--  3. Local delivery (Bucks rider or the store's rider) only inside the store's delivery radius; farther away the buyer ships or picks up.
--  4. Anyone can recommend / not recommend any live listing with a comment (rate_listing); it is a review, so it shows on the Reviews tab
--     and counts in the trust numbers. One per person per listing, editable and removable. Order and trip reviews stay as they were.
-- ============================================================================

-- ---------- orders ----------
alter table public.orders drop constraint if exists orders_delivery_mode_check;
alter table public.orders add constraint orders_delivery_mode_check check (delivery_mode in ('MARKETPLACE', 'STORE_RIDER', 'PICKUP', 'SHIP'));
alter table public.orders drop constraint if exists orders_status_check;
alter table public.orders add constraint orders_status_check check (status in ('PLACED', 'ACCEPTED', 'REJECTED', 'READY', 'PICKED_UP', 'SHIPPED', 'DELIVERED', 'CANCELLED'));
alter table public.orders add column if not exists ship_to jsonb;
alter table public.orders add column if not exists carrier text not null default '';
alter table public.orders add column if not exists tracking_no text not null default '';
alter table public.orders add column if not exists tracking_url text not null default '';
alter table public.orders add column if not exists shipped_at timestamptz;
alter table public.orders add column if not exists delivered_at timestamptz;
alter table public.orders drop constraint if exists orders_ship_to_ok;
alter table public.orders add constraint orders_ship_to_ok check (delivery_mode <> 'SHIP' or (ship_to is not null and jsonb_typeof(ship_to) = 'object'));

-- ---------- address book ----------
create table if not exists public.addresses (
  id         uuid primary key default public.uuid_v7(),
  profile_id uuid not null references public.profiles on delete cascade,
  label      text not null default '' check (length(label) <= 30),
  name       text not null check (length(btrim(name)) between 1 and 80),
  phone      text not null check (phone ~ '^[6-9][0-9]{9}$'),
  line1      text not null check (length(btrim(line1)) between 3 and 150),
  line2      text not null default '' check (length(line2) <= 150),
  city       text not null check (length(btrim(city)) between 1 and 60),
  state      text not null check (length(btrim(state)) between 1 and 60),
  pincode    text not null check (pincode ~ '^[1-9][0-9]{5}$'),
  is_default boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists addresses_owner on public.addresses (profile_id, created_at desc);
alter table public.addresses enable row level security;
drop policy if exists addresses_own on public.addresses;
create policy addresses_own on public.addresses for all to authenticated using (profile_id = public.me()) with check (profile_id = public.me());
revoke all on public.addresses from anon;
create or replace function public.address_guard() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if tg_op = 'INSERT' and (select count(*) from public.addresses where profile_id = new.profile_id) >= 10 then raise exception 'you can save up to 10 addresses'; end if;
  if new.is_default then update public.addresses set is_default = false where profile_id = new.profile_id and id <> new.id and is_default; end if;
  return new;
end $$;
drop trigger if exists address_guard on public.addresses;
create trigger address_guard before insert or update on public.addresses for each row execute function public.address_guard();
revoke execute on function public.address_guard() from authenticated, anon, public;

-- ---------- place_order_ship: an order to an address anywhere ----------
-- Only shops with details.ships_india. The address is checked and trimmed (a courier needs all of it); the fee is the shop's ship_fee, free
-- above free_ship_above. The same limits as place_order.
create or replace function public.place_order_ship(p_listing uuid, p_lines jsonb, p_address jsonb, p_payment text)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare l listings; lines jsonb := '[]'; sub int := 0; line jsonb; it items; q int; fee int := 0; oid uuid; free_above int; a jsonb; my uuid := public.me();
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into l from listings where id = p_listing and kind = 'BUSINESS' and status = 'LIVE';
  if not found then raise exception 'this shop is not taking orders'; end if;
  if not l.online then raise exception 'this shop is closed right now'; end if;
  if lower(coalesce(l.details->>'ships_india', '')) <> 'true' then raise exception 'this shop does not ship; choose pick-up or delivery nearby'; end if;
  if l.owner_id = my or listing_role(p_listing) is not null then raise exception 'you cannot order from your own shop'; end if;
  if p_payment is null or p_payment not in ('UPI', 'COD') then raise exception 'choose UPI or cash on delivery'; end if;
  if p_payment = 'COD' and lower(coalesce(l.details->>'cod', '')) <> 'true' then raise exception 'this shop does not take cash on delivery'; end if;
  if p_address is null or jsonb_typeof(p_address) <> 'object' then raise exception 'enter the delivery address'; end if;
  -- the address, checked and trimmed: a courier needs all of it
  a := jsonb_build_object('name', btrim(coalesce(p_address->>'name', '')), 'phone', btrim(coalesce(p_address->>'phone', '')), 'line1', btrim(coalesce(p_address->>'line1', '')),
                          'line2', btrim(coalesce(p_address->>'line2', '')), 'city', btrim(coalesce(p_address->>'city', '')), 'state', btrim(coalesce(p_address->>'state', '')), 'pincode', btrim(coalesce(p_address->>'pincode', '')));
  if length(a->>'name') not between 1 and 80 then raise exception 'enter the name of the person receiving it'; end if;
  if (a->>'phone') !~ '^[6-9][0-9]{9}$' then raise exception 'enter a 10-digit mobile number the courier can call'; end if;
  if length(a->>'line1') not between 3 and 150 or length(a->>'line2') > 150 then raise exception 'enter the house or flat number and street'; end if;
  if length(a->>'city') not between 1 and 60 or length(a->>'state') not between 1 and 60 then raise exception 'enter the city and state'; end if;
  if (a->>'pincode') !~ '^[1-9][0-9]{5}$' then raise exception 'enter a 6-digit pincode'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'your cart is empty'; end if;
  if jsonb_array_length(p_lines) > 30 then raise exception 'too many items in one order (30 lines at most)'; end if;
  perform pg_advisory_xact_lock(hashtextextended('order:' || my::text, 0));
  if (select count(*) from orders where buyer_id = my and status = 'PLACED' and accept_by > now()) >= 3 then
    raise exception 'you already have 3 orders waiting for a shop to answer; wait for them first';
  end if;
  if (select count(*) from orders where buyer_id = my and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'you have placed 10 orders in the last hour; try again later';
  end if;
  for line in select * from jsonb_array_elements(p_lines) loop
    if jsonb_typeof(line) <> 'object' or coalesce(line->>'item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'an item is no longer available'; end if;
    if (line->>'qty') is null then q := 1;
    elsif (line->>'qty') ~ '^[0-9]{1,4}$' then q := (line->>'qty')::int;
    else raise exception 'quantity must be between 1 and 99'; end if;
    if q < 1 or q > 99 then raise exception 'quantity must be between 1 and 99'; end if;
    select * into it from items where id = (line->>'item_id')::uuid and listing_id = p_listing and in_stock for update;
    if not found then raise exception 'an item is no longer available'; end if;
    if it.stock is not null and q > it.stock then raise exception 'only % left of %', it.stock, it.name; end if;
    if it.stock is not null then update items set stock = stock - q where id = it.id; end if;
    lines := lines || jsonb_build_object('item_id', it.id, 'name', it.name, 'price', it.price, 'qty', q);
    sub := sub + it.price * q;
  end loop;
  fee := coalesce(nullif(l.details->>'ship_fee', '')::int, 0); free_above := coalesce(nullif(l.details->>'free_ship_above', '')::int, 0);
  if free_above > 0 and sub >= free_above then fee := 0; end if;
  insert into orders (listing_id, buyer_id, lines, subtotal, delivery_fee, fee_paid_by, delivery_mode, payment, drop_label, ship_to, accept_by)
  values (p_listing, my, lines, sub, fee, 'BUYER', 'SHIP', p_payment, left((a->>'city') || ', ' || (a->>'state') || ' ' || (a->>'pincode'), 120), a, now() + interval '24 hours')
  returning id into oid;
  return oid;
end $$;

-- ---------- vendor: ship, then delivered ----------
create or replace function public.ship_order(p_order uuid, p_carrier text, p_tracking text default '', p_url text default '') returns void
language plpgsql security definer set search_path = public, extensions as $$
declare o orders; c text := btrim(coalesce(p_carrier, '')); t text := btrim(coalesce(p_tracking, '')); u text := btrim(coalesce(p_url, ''));
begin
  select * into o from orders where id = p_order for update;
  if not found or not can_manage_listing(o.listing_id) then raise exception 'order not found'; end if;
  if o.delivery_mode <> 'SHIP' then raise exception 'only shipped orders take a tracking number'; end if;
  if o.status <> 'ACCEPTED' then raise exception 'accept the order first (it is %)', lower(o.status); end if;
  if length(c) not between 1 and 60 then raise exception 'enter the carrier, or "Self delivery"'; end if;
  if length(t) > 60 then raise exception 'the tracking number is too long'; end if;
  if u <> '' and (length(u) > 300 or u !~* '^https?://[^ ]+$') then raise exception 'the tracking link must start with http:// or https://'; end if;
  update orders set status = 'SHIPPED', carrier = c, tracking_no = t, tracking_url = u, shipped_at = now() where id = p_order;
end $$;

-- The store (having delivered it itself, or on the courier's word) or the buyer (having received it) closes a shipped order.
create or replace function public.mark_delivered(p_order uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare o orders;
begin
  select * into o from orders where id = p_order for update;
  if not found or not (o.buyer_id = me() or can_manage_listing(o.listing_id)) then raise exception 'order not found'; end if;
  if o.delivery_mode <> 'SHIP' then raise exception 'this order is completed another way'; end if;
  if o.status <> 'SHIPPED' then raise exception 'it can be marked delivered once it has shipped (it is %)', lower(o.status); end if;
  update orders set status = 'DELIVERED', delivered_at = now() where id = p_order;
end $$;

-- ---------- direct recommendations: up / down with a comment, on any live listing ----------
alter table public.reviews drop constraint if exists reviews_comment_check;
alter table public.reviews drop constraint if exists reviews_comment_len;
alter table public.reviews add constraint reviews_comment_len check (length(comment) <= 500);
create unique index if not exists reviews_direct_once on public.reviews (listing_id, author_id) where task_id is null and order_id is null;

create or replace function public.rate_listing(p_listing uuid, p_vote int, p_comment text default '') returns void
language plpgsql security definer set search_path = public, extensions as $$
declare c text := btrim(coalesce(p_comment, '')); n int; old reviews;
begin
  if me() is null then raise exception 'sign in first'; end if;
  if p_vote not in (1, -1) then raise exception 'choose recommend or not recommend'; end if;
  if length(c) > 500 then raise exception 'keep the comment under 500 characters'; end if;
  if not exists (select 1 from listings l where l.id = p_listing and l.status = 'LIVE') then raise exception 'this profile is not live'; end if;
  if listing_role(p_listing) is not null then raise exception 'you cannot rate your own profile'; end if;
  select count(*) into n from reviews where author_id = me() and created_at > now() - interval '1 hour';
  if n >= 30 then raise exception 'too many ratings this hour, try again later'; end if;
  select * into old from reviews where listing_id = p_listing and author_id = me() and task_id is null and order_id is null for update;
  if found then
    update reviews set vote = p_vote::smallint, comment = c, created_at = now() where id = old.id;
    update listings set trust_up = trust_up - (old.vote > 0)::int + (p_vote > 0)::int, trust_down = trust_down - (old.vote < 0)::int + (p_vote < 0)::int where id = p_listing;
  else
    insert into reviews (listing_id, author_id, vote, comment) values (p_listing, me(), p_vote::smallint, c);
    update listings set trust_up = trust_up + (p_vote > 0)::int, trust_down = trust_down + (p_vote < 0)::int where id = p_listing;
  end if;
end $$;

create or replace function public.clear_listing_rating(p_listing uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare old reviews;
begin
  select * into old from reviews where listing_id = p_listing and author_id = me() and task_id is null and order_id is null for update;
  if not found then return; end if;
  delete from reviews where id = old.id;
  update listings set trust_up = greatest(0, trust_up - (old.vote > 0)::int), trust_down = greatest(0, trust_down - (old.vote < 0)::int) where id = p_listing;
end $$;

-- ---------- grants ----------
revoke execute on function public.place_order_ship(uuid, jsonb, jsonb, text), public.ship_order(uuid, text, text, text), public.mark_delivered(uuid),
  public.rate_listing(uuid, int, text), public.clear_listing_rating(uuid) from public, anon;
grant execute on function public.place_order_ship(uuid, jsonb, jsonb, text), public.ship_order(uuid, text, text, text), public.mark_delivered(uuid),
  public.rate_listing(uuid, int, text), public.clear_listing_rating(uuid) to authenticated;

