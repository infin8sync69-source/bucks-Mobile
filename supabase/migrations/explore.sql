-- Explore (the tab that was "For you"), revision 1 after the first closed test.
--   explore()        posts from beyond my own feed that I'm allowed to see: public ones, ones from people and pages I sync with, and
--                    ones the people I'm synced with voted up. Those come first, with how many of them did and the name of one, so the
--                    app can say "Asha and 22 others recommended". Filtered by what the post carries (VIDEO, IMAGE, FILE) and by words.
--   for_you_named()  for_you()'s shops, pros and products, with the name of one synced person who recommends each.
-- This changes one rule of social_lenses.sql on purpose: for_you() gave counts only, never names. A name shown here is always someone
-- I'm synced with, and only on something they recommended. for_you() itself is unchanged, for app builds that still call it.
-- Safe to run more than once. Apply after social_lenses.sql (supabase/apply_all.sh does).
set search_path = public, extensions;

-- A video's still frame (posts.media[].poster, saved beside the video when it is posted) is readable by exactly the people who can read
-- the video: whoever can see the post, and only when the post's author owns the folder. Added beside bucks_posts_read
-- (hardening_platform.sql), which matches media[].path and is left as it is.
do $$ begin
  if to_regclass('storage.objects') is not null then
    drop policy if exists bucks_posts_poster_read on storage.objects;
    create policy bucks_posts_poster_read on storage.objects for select to authenticated
      using (bucket_id = 'posts' and exists (select 1 from public.posts p
               where public.can_see_post(p) and (storage.foldername(name))[1] = p.author_id::text
                 and p.media @> jsonb_build_array(jsonb_build_object('poster', name))));
  end if;
end $$;
