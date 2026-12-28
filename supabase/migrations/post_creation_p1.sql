-- ============================================================================
-- Post Creation & Rich Media P1:
--   1. Expand private 'posts' storage bucket: 15 MB -> 30 MB, add audio & PDF MIME types
--   2. Add posts.edited_at (shows "Edited" badge) & posts.client_id (retry deduplication)
--   3. edit_post(p_post, p_body) RPC (author-only, preserves non-empty check)
-- Safe to run more than once.
-- ============================================================================
set search_path = public, extensions;

do $$ begin
  if to_regclass('storage.buckets') is not null then
    update storage.buckets
       set file_size_limit = 31457280,
           allowed_mime_types = array[
             'image/jpeg', 'image/png', 'image/webp',
             'video/mp4',
             'audio/mp4', 'audio/aac', 'audio/mpeg', 'audio/ogg',
             'application/pdf'
           ]
     where id = 'posts';
  end if;
exception when others then null;
end $$;

alter table public.posts add column if not exists edited_at timestamptz;
alter table public.posts add column if not exists client_id uuid;
create unique index if not exists posts_author_client_id_idx
  on public.posts (author_id, client_id)
  where client_id is not null;

create or replace function public.edit_post(p_post uuid, p_body text)
returns public.posts
language plpgsql security definer
set search_path = public, extensions as $$
declare
  my uuid := public.me();
  clean text := btrim(coalesce(p_body, ''));
  p public.posts;
begin
  if my is null then raise exception 'sign in first'; end if;
  select * into p from public.posts where id = p_post and deleted_at is null for update;
  if not found or p.author_id <> my then raise exception 'post not found'; end if;
  if clean = '' and coalesce(jsonb_array_length(p.media), 0) = 0 then
    raise exception 'a post needs text or an attachment';
  end if;
  if length(clean) > 3000 then raise exception 'post is too long (3000 chars max)'; end if;
  update public.posts
     set body = clean,
         edited_at = now()
   where id = p.id
  returning * into p;
  return p;
end $$;

revoke execute on function public.edit_post(uuid, text) from public, anon;
grant execute on function public.edit_post(uuid, text) to authenticated;
