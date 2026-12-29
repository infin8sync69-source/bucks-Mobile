-- ============================================================================
-- Order Issue Resolution RPC (closes the direct-UPI dispute reporting loop)
-- Allows the buyer or a listing owner/admin to mark an open issue_flag resolved
-- with an optional resolution note, notifying the counterparty.
-- Safe to run more than once.
-- ============================================================================
set search_path = public, extensions;

alter table public.orders add column if not exists issue_raised_by text;
alter table public.orders drop constraint if exists orders_issue_raised_by_ok;
alter table public.orders add constraint orders_issue_raised_by_ok
  check (issue_raised_by is null or issue_raised_by in ('BUYER', 'SHOP', 'DRIVER', 'SYSTEM'));

create or replace function public.resolve_order_issue(
  p_order uuid,
  p_note text default ''
) returns void
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  o public.orders;
  actor text;
  clean_note text := left(btrim(coalesce(p_note, '')), 260);
  target_note text;
  old_flag text;
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'order not found'; end if;
  if o.buyer_id = my then
    actor := 'BUYER';
  elsif public.can_manage_listing(o.listing_id) then
    actor := 'SHOP';
  else
    raise exception 'order not found';
  end if;
  if o.issue_flag is null or btrim(o.issue_flag) = '' then
    raise exception 'no active issue on this order';
  end if;

  old_flag := o.issue_flag;
  if actor = 'BUYER' then
    if old_flag = 'PAYMENT_ISSUE' and coalesce(o.issue_raised_by, 'SHOP') <> 'BUYER' then
      raise exception 'only the shop can confirm a payment issue is resolved';
    end if;
    if old_flag = 'ITEM_UNAVAILABLE' and o.item_change is not null then
      raise exception 'respond to the item update before resolving this issue';
    end if;
  end if;

  target_note := case
    when clean_note <> '' then 'Resolved (' || actor || '): ' || clean_note
    else ''
  end;

  update public.orders
     set issue_flag = null,
         issue_note = target_note,
         issue_raised_by = null,
         resolution_actor = actor
   where id = o.id;

  if actor = 'BUYER' then
    perform public.push_note_team(
      o.listing_id,
      'ORDER_RESILIENCE',
      'Order issue marked resolved',
      'Customer resolved ' || lower(replace(old_flag, '_', ' ')) || ' on order #' || upper(left(o.id::text, 6)) || '.',
      'cloud-order/' || o.id
    );
  else
    perform public.push_note(
      o.buyer_id,
      'ORDER_RESILIENCE',
      'Order issue resolved by shop',
      'The shop resolved ' || lower(replace(old_flag, '_', ' ')) || ' on order #' || upper(left(o.id::text, 6)) || '.',
      'cloud-order/' || o.id
    );
  end if;
end $$;

revoke execute on function public.resolve_order_issue(uuid, text) from public, anon;
grant execute on function public.resolve_order_issue(uuid, text) to authenticated;
