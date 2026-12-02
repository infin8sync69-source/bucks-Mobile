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

-- try_go_live from services.sql, with the open branch first.
create or replace function public.try_go_live(p_listing uuid) returns text language plpgsql security definer set search_path = public, extensions as $$
declare l listings; recs int;
begin
  select * into l from listings where id = p_listing for update;
  if not found then return null; end if;
  if public.golive_open(l.kind) then
    -- Open: a new page goes live; a page held only for a document comes back. A page suspended for any other reason
    -- (compliance_hold false: staff or safety action) stays suspended.
    if l.status = 'PENDING' or (l.status = 'SUSPENDED' and l.compliance_hold) then
      update listings set status = 'LIVE', compliance_hold = false where id = l.id;
      return 'LIVE';
    end if;
    return l.status;
  end if;
  if l.status = 'PENDING' then
    select count(*) into recs from recommendations where listing_id = l.id;
    if recs >= setting('min_recommendations') and listing_compliant(l.id) then update listings set status = 'LIVE' where id = l.id; return 'LIVE'; end if;
  elsif l.status = 'SUSPENDED' and l.compliance_hold and listing_compliant(l.id) then
    update listings set status = 'LIVE', compliance_hold = false where id = l.id; return 'LIVE';
  end if;
  return l.status;
end $$;

-- New pages go live on creation while the gate is open.
create or replace function public.listing_open_golive() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.status = 'PENDING' and public.golive_open(new.kind) then perform public.try_go_live(new.id); end if;
  return null;
end $$;
drop trigger if exists listing_open_golive on public.listings;
create trigger listing_open_golive after insert on public.listings for each row execute function public.listing_open_golive();

-- expire_documents from services.sql: documents still expire; pages are only suspended while the gate is on (or for DRIVER pages).
create or replace function public.expire_documents() returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  update listing_documents set status = 'EXPIRED', updated_at = now() where status in ('VERIFIED', 'PENDING') and expires_on < current_date;
  update listings l set status = 'SUSPENDED', compliance_hold = true, online = false
  where l.status = 'LIVE' and not public.golive_open(l.kind) and exists (
    select 1 from service_doc_rules r where r.service = l.service and r.required and not exists (
      select 1 from listing_documents d where d.listing_id = l.id and d.doc_type = r.doc_type
        and (d.expires_on is null or d.expires_on >= current_date - 7) and d.status <> 'REJECTED'));
end $$;

revoke execute on function public.try_go_live(uuid), public.expire_documents(), public.listing_open_golive() from public, anon, authenticated;
revoke execute on function public.golive_open(text) from public, anon;

-- Pages already waiting (PENDING, or held only for a document) go live now.
select public.try_go_live(l.id) from public.listings l
where public.golive_open(l.kind) and (l.status = 'PENDING' or (l.status = 'SUSPENDED' and l.compliance_hold));
