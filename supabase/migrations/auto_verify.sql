-- Automatic document checks (QA BUG-056).
--
-- Until now every listing document and every vehicle waited in a staff queue (documents_to_review, vehicles_to_review), so nothing
-- went live and no driver went online until somebody at Bucks looked. Now the checks a machine can make run the moment the document
-- arrives, and when all of them pass the document is VERIFIED (a vehicle ACTIVE) straight away:
--   listing documents: the file is in the uploader's own folder of the private docs bucket, the number has the right shape
--     (submit_document already refuses a wrong one), the date is in the future, no other person's document of the same type carries the
--     same number, and the uploader's account is active.
--   vehicles: every required document (RC, insurance, licence; a permit for an auto or cab) is in the docs bucket in the owner's or a
--     driver's folder, the plate reads like an Indian plate, and the owner's account is active.
-- Anything that does not pass simply stays PENDING for staff, as before. Staff can still revoke an automatic decision with
-- review_document / review_vehicle, and once staff have rejected a document or a vehicle its later uploads always go to a person
-- (manual_review), so re-uploading cannot get round a rejection.
-- settings.auto_verify_docs = 0 turns it off. Safe to run more than once. Apply after delivery_assignment.sql and notifications.sql.
set search_path = public, extensions;

insert into public.settings (key, value) values ('auto_verify_docs', 1) on conflict (key) do nothing;

alter table public.listing_documents add column if not exists manual_review boolean not null default false;
alter table public.listing_documents add column if not exists auto_verified boolean not null default false;
alter table public.vehicles add column if not exists manual_review boolean not null default false;
alter table public.vehicles add column if not exists auto_verified boolean not null default false;
grant select (manual_review, auto_verified) on public.vehicles to authenticated;

create or replace function public.docs_file_exists(p_path text) returns boolean language plpgsql stable security definer set search_path = public, extensions as $$
declare ok boolean;
begin
  if coalesce(p_path, '') = '' then return false; end if;
  if to_regclass('storage.objects') is null then return false; end if;
  execute 'select exists (select 1 from storage.objects where bucket_id = ''docs'' and name = $1)' into ok using p_path;
  return ok;
end $$;

-- Why a listing document needs a person, or null when it passes every automatic check.
create or replace function public.document_auto_problem(d public.listing_documents) returns text language sql stable security definer set search_path = public, extensions as $$
  select case
    when coalesce(setting('auto_verify_docs'), 1) < 1 then 'automatic checks are off'
    when d.manual_review then 'staff rejected this document before'
    when coalesce(d.path, '') not like d.uploaded_by::text || '/%' then 'file is not in the uploader''s folder'
    when not docs_file_exists(d.path) then 'file not found'
    when d.expires_on is not null and d.expires_on < current_date then 'expired'
    when (select status from profiles where id = d.uploaded_by) is distinct from 'ACTIVE' then 'account not active'
    when d.number <> '' and exists (select 1 from listing_documents o where o.doc_type = d.doc_type and o.number = d.number
                                      and o.id <> d.id and o.uploaded_by <> d.uploaded_by and o.status <> 'REJECTED') then 'number used by someone else'
  end
$$;

-- Before a new or replaced document is saved: verified at once when it passes, so submit_document returns it VERIFIED. A staff rejection
-- (or a revoke of an automatic decision) marks the row for people from then on.
create or replace function public.listing_document_auto() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if tg_op = 'UPDATE' and new.status = 'REJECTED' and old.status <> 'REJECTED' then new.manual_review := true; new.auto_verified := false; return new; end if;
  if new.status <> 'PENDING' then
    if new.reviewed_by is not null then new.auto_verified := false; end if;   -- a person decided
    return new;
  end if;
  -- Only a new upload is checked (submit_document changes the file, number or date); a status change on its own is a person's decision.
  if tg_op = 'UPDATE' and new.path = old.path and new.number = old.number and new.expires_on is not distinct from old.expires_on then return new; end if;
  if document_auto_problem(new) is null then
    new.status := 'VERIFIED'; new.auto_verified := true; new.note := ''; new.reviewed_by := null; new.reviewed_at := now();
  else
    new.auto_verified := false;
  end if;
  return new;
end $$;
drop trigger if exists listing_document_auto on public.listing_documents;
create trigger listing_document_auto before insert or update on public.listing_documents for each row execute function public.listing_document_auto();

-- After an automatic verification the listing may go live (try_go_live), as after a staff approval.
create or replace function public.listing_document_auto_live() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  perform try_go_live(new.listing_id);
  return null;
end $$;
drop trigger if exists listing_document_auto_live on public.listing_documents;
create trigger listing_document_auto_live after insert or update on public.listing_documents for each row
  when (new.status = 'VERIFIED' and new.auto_verified) execute function public.listing_document_auto_live();

-- Why a vehicle needs a person, or null when it passes every automatic check.
create or replace function public.vehicle_auto_problem(v public.vehicles) returns text language plpgsql stable security definer set search_path = public, extensions as $$
declare need text[] := array['RC', 'INSURANCE', 'DL'] || case when v.kind = 'BIKE' then '{}'::text[] else array['PERMIT'] end; k text;
  allowed uuid[];
begin
  if coalesce(setting('auto_verify_docs'), 1) < 1 then return 'automatic checks are off'; end if;
  if v.manual_review then return 'staff rejected this vehicle before'; end if;
  if (select status from profiles where id = v.owner_id) is distinct from 'ACTIVE' then return 'owner account not active'; end if;
  if v.plate !~ '^([A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{4}|[0-9]{2}BH[0-9]{4}[A-Z]{1,2})$' then return 'plate does not look like an Indian plate'; end if;
  select array_agg(distinct x) into allowed from (select v.owner_id x union all select profile_id from vehicle_members where vehicle_id = v.id) s;
  foreach k in array need loop
    if not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(v.docs) = 'array' then v.docs else '[]'::jsonb end) e
                   where e->>'kind' = k and docs_file_exists(e->>'path')
                     and split_part(e->>'path', '/', 1) = any (select a::text from unnest(allowed) a)) then
      return 'missing ' || k;
    end if;
  end loop;
  return null;
end $$;

-- After a vehicle is added or changed while PENDING: approve it when every check passes. The owner is told when someone else's change
-- (a driver adding their licence) completed it; the owner's own app shows the new status straight away.
create or replace function public.vehicle_auto() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if vehicle_auto_problem(new) is not null then return null; end if;
  update vehicles set status = 'ACTIVE', auto_verified = true where id = new.id and status = 'PENDING';
  perform push_note(new.owner_id, 'VEHICLE_REVIEW', 'Your ' || new.plate || ' is approved',
    case when new.kind = 'BIKE' then 'Go online to take deliveries.' else 'Go online to take rides.' end, 'my/vehicles');
  return null;
end $$;
drop trigger if exists vehicle_auto on public.vehicles;
create trigger vehicle_auto after insert or update on public.vehicles for each row when (new.status = 'PENDING') execute function public.vehicle_auto();

-- A staff rejection marks the vehicle for people from then on.
create or replace function public.vehicle_manual_flag() returns trigger language plpgsql set search_path = public, extensions as $$
begin
  if new.status = 'SUSPENDED' and old.status <> 'SUSPENDED' then new.manual_review := true; new.auto_verified := false; end if;
  if new.status = 'PENDING' then new.auto_verified := false; end if;
  return new;
end $$;
drop trigger if exists vehicle_z_manual_flag on public.vehicles;
create trigger vehicle_z_manual_flag before update on public.vehicles for each row execute function public.vehicle_manual_flag();

-- Staff can see what was approved automatically and revoke it (review_document / review_vehicle with p_approve false).
create or replace function public.auto_verified_recent(lim int default 50)
returns table (what text, id uuid, label text, detail text, owner_id uuid, at timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  select * from (
    select 'DOCUMENT'::text, d.id, t.label, l.title || case when d.number <> '' then ' · ' || d.number else '' end, d.uploaded_by, d.reviewed_at
    from listing_documents d join doc_types t on t.key = d.doc_type join listings l on l.id = d.listing_id
    where is_staff() and d.auto_verified and d.status = 'VERIFIED'
    union all
    select 'VEHICLE', v.id, v.kind, v.plate, v.owner_id, v.created_at from vehicles v where is_staff() and v.auto_verified and v.status = 'ACTIVE'
  ) s order by 6 desc nulls last limit greatest(1, least(coalesce(lim, 50), 200))
$$;

revoke execute on function public.docs_file_exists(text), public.document_auto_problem(public.listing_documents),
  public.vehicle_auto_problem(public.vehicles), public.listing_document_auto(), public.listing_document_auto_live(), public.vehicle_auto(),
  public.vehicle_manual_flag() from public, anon, authenticated;
revoke execute on function public.auto_verified_recent(int) from public, anon;
grant execute on function public.auto_verified_recent(int) to authenticated;
