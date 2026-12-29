-- ============================================================================
-- Business Profile Documents: show onboarding listing_documents in the business
-- Documents tab with explicit owner control: PUBLIC / ON_REQUEST / PRIVATE.
--
-- Privacy rule: NO compliance document is ever public by default. Only the
-- listing's owner/admin sees their uploaded onboarding docs here and chooses
-- whether each one should be PUBLIC, ON_REQUEST (locked until approved), or
-- PRIVATE (default, team + staff only). Sensitive ID docs are flagged.
--
-- Reuses listing_showcase_docs + showcase_path_open() + request_doc_access()
-- so private Storage RLS works automatically without duplicating files.
-- Safe to run more than once.
-- ============================================================================
set search_path = public, extensions;

create or replace function public.my_listing_uploaded_docs(p_listing uuid)
returns table (
  id uuid,
  listing_id uuid,
  doc_type text,
  label text,
  number text,
  status text,
  expires_on date,
  sensitive boolean,
  showcase_doc_id uuid,
  visibility text
)
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  if not public.can_manage_listing(p_listing) then
    raise exception 'not allowed';
  end if;
  return query
  select ld.id,
         ld.listing_id,
         ld.doc_type,
         coalesce(nullif(btrim(dt.label), ''), ld.doc_type) as label,
         ld.number,
         ld.status,
         ld.expires_on,
         (not coalesce(dt.asks_number, true)
           or upper(ld.doc_type) in ('OWNER_ID', 'ID', 'DRIVING_LICENCE', 'AADHAAR', 'PAN', 'RC', 'INSURANCE', 'PERMIT')) as sensitive,
         sd.id as showcase_doc_id,
         coalesce(sd.visibility, 'PRIVATE') as visibility
    from public.listing_documents ld
    left join public.doc_types dt on dt.key = ld.doc_type
    left join public.listing_showcase_docs sd on sd.path = ld.path
   where ld.listing_id = p_listing
   order by ld.created_at, ld.doc_type;
end $$;

create or replace function public.publish_listing_doc(
  p_listing_doc uuid,
  p_visibility text
) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare
  ld public.listing_documents;
  dt_label text;
  vis text := upper(btrim(coalesce(p_visibility, 'PRIVATE')));
  clean_title text;
  doc_kind text;
  doc_reg text;
  doc_mime text;
  doc_size int := 1024;
  ext text;
  sd_id uuid;
begin
  if vis not in ('PUBLIC', 'ON_REQUEST', 'PRIVATE') then
    raise exception 'choose Public, On request, or Private';
  end if;

  select * into ld from public.listing_documents where id = p_listing_doc for update;
  if not found or not public.can_manage_listing(ld.listing_id) then
    raise exception 'document not found';
  end if;

  if vis = 'PUBLIC' and upper(coalesce(ld.doc_type, '')) in (
    'OWNER_ID', 'ID', 'AADHAAR', 'PAN', 'DRIVING_LICENCE', 'RC', 'INSURANCE', 'PERMIT'
  ) then
    raise exception 'sensitive identity and vehicle documents cannot be made public; choose On request or Private';
  end if;

  -- If already linked in listing_showcase_docs, simply update visibility (fast path).
  select id into sd_id from public.listing_showcase_docs where path = ld.path for update;
  if found then
    update public.listing_showcase_docs
       set visibility = vis,
           number = coalesce(ld.number, number),
           expires_on = ld.expires_on,
           updated_at = now()
     where id = sd_id;
    if vis = 'PRIVATE' then
      update public.doc_access_requests
         set status = 'REVOKED',
             decided_by = public.me(),
             decided_at = now()
       where doc_id = sd_id
         and status in ('PENDING', 'APPROVED');
    end if;
    return sd_id;
  end if;

  -- Keeping unshared docs PRIVATE needs no showcase row.
  if vis = 'PRIVATE' then
    return null;
  end if;

  select label into dt_label from public.doc_types where key = ld.doc_type;
  clean_title := left(coalesce(nullif(btrim(dt_label), ''), replace(initcap(lower(ld.doc_type)), '_', ' ')), 60);
  clean_title := trim(regexp_replace(clean_title, '(?i)(verified|bucks)', '', 'g'));
  if char_length(clean_title) < 2 then clean_title := 'Business document'; end if;

  doc_kind := case
    when upper(ld.doc_type) in ('GSTIN', 'GST', 'TAX') then 'TAX'
    when upper(ld.doc_type) in ('FSSAI', 'TRADE', 'TRADE_LICENCE', 'LICENCE', 'DRUG_LICENCE', 'SHOP_ACT') then 'LICENCE'
    when upper(ld.doc_type) in ('UDYAM', 'MCA', 'REGISTRATION', 'RERA', 'CERTIFICATE', 'COI') then 'REGISTRATION'
    else 'OTHER'
  end;

  doc_reg := case
    when upper(ld.doc_type) in ('GSTIN', 'GST')
         and upper(trim(coalesce(ld.number, ''))) ~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$' then 'GST'
    when upper(ld.doc_type) = 'FSSAI'
         and trim(coalesce(ld.number, '')) ~ '^[0-9]{14}$' then 'FSSAI'
    else null
  end;

  ext := lower(substring(ld.path from '\.([a-zA-Z0-9]+)$'));
  doc_mime := case ext
    when 'pdf' then 'application/pdf'
    when 'png' then 'image/png'
    when 'webp' then 'image/webp'
    else 'image/jpeg'
  end;

  begin
    if to_regclass('storage.objects') is not null then
      select least(10485760, greatest(1, coalesce((metadata->>'size')::int, 1024)))
        into doc_size
        from storage.objects
       where bucket_id = 'docs' and name = ld.path
       limit 1;
    end if;
  exception when others then
    doc_size := 1024;
  end;

  insert into public.listing_showcase_docs (
    listing_id, kind, title, issuer, number, registry,
    path, mime, size_bytes, visibility, expires_on, bucks_checked
  ) values (
    ld.listing_id, doc_kind, clean_title, '', left(coalesce(ld.number, ''), 40), doc_reg,
    ld.path, doc_mime, coalesce(doc_size, 1024), vis, ld.expires_on, false
  )
  on conflict (path) do update
    set visibility = excluded.visibility,
        updated_at = now()
  returning id into sd_id;

  return sd_id;
end $$;

revoke execute on function
  public.my_listing_uploaded_docs(uuid),
  public.publish_listing_doc(uuid, text)
from public, anon;

grant execute on function
  public.my_listing_uploaded_docs(uuid),
  public.publish_listing_doc(uuid, text)
to authenticated;
