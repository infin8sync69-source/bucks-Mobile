-- ============================================================================
-- Bucks: open go-live at launch (owner decision, 2026-12-01)
--  Pages (business, skill, property) go live as soon as they are created: no in-person recommendations and no documents needed.
--  Drivers are NOT affected:
--   - a driver goes online only with a vehicle whose vehicles.status is ACTIVE (staff check of RC, insurance and permit); this file
--     does not touch vehicles;
--   - DRIVER-kind listings keep the old gate (recommendations + documents).
--  Documents can still be uploaded and verified; they just stop gating go-live, and the nightly expiry job stops suspending pages
--  (it still marks documents EXPIRED).
--  Switch the old gate back on, for everyone, with:  update public.settings set value = 1 where key = 'golive_gate';
--  Pages that are already LIVE stay LIVE when the gate is switched back on; only new pages are gated again.
--  Safe to run more than once. Apply after services.sql (supabase/apply_all.sh does).
-- ============================================================================
set search_path = public, extensions;

-- 0 = open (launch), 1 = recommendations + documents required (the original rule).
insert into public.settings values ('golive_gate', 0) on conflict (key) do nothing;

create or replace function public.golive_open(k text) returns boolean language sql stable set search_path = public, extensions as $$
  select coalesce(public.setting('golive_gate'), 1) < 1 and coalesce(k, '') <> 'DRIVER'
$$;

-- New pages go live on creation while the gate is open.
-- After-insert triggers fire in name order, so this one (listing_open_golive) runs before listing_owner adds the creator to the
-- team. The "<page> is live" alert goes to the team, so the owner is added here first, or nobody gets it (QA BUG-026).
create or replace function public.listing_open_golive() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.status = 'PENDING' and public.golive_open(new.kind) then
    insert into public.listing_members values (new.id, new.owner_id, 'OWNER') on conflict do nothing;
    perform public.try_go_live(new.id);
  end if;
  return null;
end $$;
drop trigger if exists listing_open_golive on public.listings;
create trigger listing_open_golive after insert on public.listings for each row execute function public.listing_open_golive();

revoke execute on function public.try_go_live(uuid), public.expire_documents(), public.listing_open_golive() from public, anon, authenticated;
revoke execute on function public.golive_open(text) from public, anon;

-- Pages already waiting (PENDING, or held only for a document) go live now.
select public.try_go_live(l.id) from public.listings l
where public.golive_open(l.kind) and (l.status = 'PENDING' or (l.status = 'SUSPENDED' and l.compliance_hold));
