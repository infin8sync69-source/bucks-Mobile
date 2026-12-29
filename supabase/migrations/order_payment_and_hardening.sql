-- Order payment confirmation (UPI / COD manual verification without gateway fees),
-- rate-limit triggers on referral_invites & demand_pings (reuses public.rate_guard),
-- and partial hot-path indexes for multi-city scale.
-- Safe to run more than once. Registered in supabase/apply_all.sh after referral_invites.sql.
set search_path = public, extensions;

-- ---------- 1. In-app order payment confirmation ----------
alter table public.orders
  add column if not exists payment_state text not null default 'UNPAID',
  add column if not exists payment_ref text,
  add column if not exists payment_claimed_at timestamptz,
  add column if not exists payment_confirmed_at timestamptz,
  add column if not exists payment_confirmed_by uuid references public.profiles(id) on delete set null;

do $$
begin
  if not exists (
    select 1 from pg_constraint
     where conname = 'orders_payment_state_check'
       and conrelid = 'public.orders'::regclass
  ) then
    alter table public.orders
      add constraint orders_payment_state_check
      check (payment_state in ('UNPAID', 'CLAIMED', 'CONFIRMED', 'DISPUTED'));
  end if;
  if not exists (
    select 1 from pg_constraint
     where conname = 'orders_payment_ref_len_check'
       and conrelid = 'public.orders'::regclass
  ) then
    alter table public.orders
      add constraint orders_payment_ref_len_check
      check (payment_ref is null or length(payment_ref) <= 64);
  end if;
end $$;

create or replace function public.buyer_claim_payment(p_order uuid, p_ref text default '')
returns text
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  o public.orders;
  ref_clean text := nullif(left(btrim(coalesce(p_ref, '')), 64), '');
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or o.buyer_id <> my then raise exception 'order not found'; end if;
  if o.payment <> 'UPI' then raise exception 'only UPI orders can be marked sent'; end if;
  if o.status not in ('ACCEPTED', 'READY', 'PICKED_UP', 'SHIPPED', 'DELIVERED') then
    raise exception 'wait until the shop accepts the order before paying';
  end if;
  if o.payment_state = 'CONFIRMED' then return 'CONFIRMED'; end if;
  if o.payment_state = 'DISPUTED' and (ref_clean is null or ref_clean is not distinct from o.payment_ref) then
    raise exception 'enter a new payment reference (UTR) to re-confirm';
  end if;

  update public.orders
     set payment_state = 'CLAIMED',
         payment_ref = ref_clean,
         payment_claimed_at = now(),
         issue_flag = case when issue_flag = 'PAYMENT_ISSUE' then null else issue_flag end,
         issue_note = case when issue_flag = 'PAYMENT_ISSUE' then null else issue_note end,
         issue_raised_by = case when issue_flag = 'PAYMENT_ISSUE' then null else issue_raised_by end
   where id = o.id;

  perform public.push_note_team(
    o.listing_id, 'ORDER_RESILIENCE',
    'Customer sent payment · ₹' || o.subtotal,
    'Order #' || upper(left(o.id::text, 6))
      || case when ref_clean is not null then ' (Ref: ' || ref_clean || ')' else '' end
      || '. Check your UPI app and confirm.',
    'cloud-order/' || o.id
  );
  return 'CLAIMED';
end $$;

create or replace function public.vendor_confirm_payment(p_order uuid, p_received boolean)
returns text
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  o public.orders;
  next_state text := case when p_received then 'CONFIRMED' else 'DISPUTED' end;
begin
  if my is null then raise exception 'not signed in'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or not public.can_manage_listing(o.listing_id) then
    raise exception 'order not found';
  end if;
  if o.status = 'CANCELLED' then
    raise exception 'cannot update payment on a cancelled order';
  end if;

  if p_received then
    update public.orders
       set payment_state = 'CONFIRMED',
           payment_confirmed_at = now(),
           payment_confirmed_by = my,
           issue_flag = case when issue_flag = 'PAYMENT_ISSUE' then null else issue_flag end,
           issue_note = case when issue_flag = 'PAYMENT_ISSUE' then null else issue_note end,
           issue_raised_by = case when issue_flag = 'PAYMENT_ISSUE' then null else issue_raised_by end
     where id = o.id;
    perform public.push_note(
      o.buyer_id, 'ORDER_RESILIENCE',
      'Payment confirmed · ₹' || o.subtotal,
      'Order #' || upper(left(o.id::text, 6)) || ' payment was confirmed by the shop.',
      'cloud-order/' || o.id
    );
  else
    update public.orders
       set payment_state = 'DISPUTED',
           issue_flag = 'PAYMENT_ISSUE',
           issue_note = 'Shop has not received payment yet.',
           issue_raised_by = 'SHOP'
     where id = o.id;
    perform public.push_note(
      o.buyer_id, 'ORDER_RESILIENCE',
      'Payment not received yet',
      'The shop could not verify payment for order #' || upper(left(o.id::text, 6))
        || '. Check your UPI app or call the shop.',
      'cloud-order/' || o.id
    );
  end if;
  return next_state;
end $$;

revoke execute on function
  public.buyer_claim_payment(uuid, text),
  public.vendor_confirm_payment(uuid, boolean)
  from public, anon;
grant execute on function
  public.buyer_claim_payment(uuid, text),
  public.vendor_confirm_payment(uuid, boolean)
  to authenticated;

-- ---------- 2. Rate limits (reuses public.rate_guard, zero redefined RPCs) ----------
insert into public.settings (key, value) values
  ('rate_invite_per_hour', 20),
  ('rate_supply_gap_per_hour', 15)
on conflict (key) do nothing;

drop trigger if exists aa_rate_limit_invite on public.referral_invites;
create trigger aa_rate_limit_invite
  before insert on public.referral_invites
  for each row execute function public.rate_guard('invite');

drop trigger if exists aa_rate_limit_supply_gap on public.demand_pings;
create trigger aa_rate_limit_supply_gap
  before insert on public.demand_pings
  for each row execute function public.rate_guard('supply_gap');

-- ---------- 3. Partial hot-path indexes ----------
create index if not exists driver_presence_online_geo_idx
  on public.driver_presence using gist (location)
  where online = true;

create index if not exists orders_open_listing_idx
  on public.orders (listing_id, status)
  where status in ('PLACED', 'FINDING_RIDER', 'ACCEPTED', 'READY', 'PICKED_UP');

create index if not exists tasks_active_driver_idx
  on public.tasks (driver_id)
  where status in ('MATCHED', 'ARRIVED', 'IN_PROGRESS');

create index if not exists tasks_delivery_order_idx
  on public.tasks (order_id, created_at desc)
  where type = 'DELIVERY';

do $$
begin
  if to_regclass('public.listing_documents') is not null then
    execute 'create index if not exists listing_documents_listing_idx on public.listing_documents (listing_id)';
  end if;
  if to_regclass('public.listing_showcase_docs') is not null then
    execute 'create index if not exists listing_showcase_docs_path_idx on public.listing_showcase_docs (path)';
  end if;
end $$;
