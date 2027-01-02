-- One-shot live apply bundle: alerts open the exact person or moment they are about (safe to re-run).
-- Additive only: a new nullable column, one new function, and two trigger functions that still write the same route as before.
-- Older apps keep reading route ('sync', 'feed'); newer apps prefer open_route ('person/<id>', 'moments/<id>').
-- The trigger bodies below are the live definitions with only the push_note call changed.

-- Do NOT add to supabase/apply_all.sh (the same changes live in migrations/notifications.sql and migrations/interactions.sql).

begin;
set local search_path = public, extensions;

alter table public.notifications add column if not exists open_route text;

create or replace function public.push_note_to(p uuid, k text, t text, b text, r text, o text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if p is null or p = public.me() then return; end if;
  insert into notifications (profile_id, kind, title, body, route, open_route) values (p, k, left(t, 120), left(coalesce(b, ''), 240), r, o);
end $$;
revoke execute on function public.push_note_to(uuid, text, text, text, text, text) from authenticated, anon, public;

create or replace function public.note_sync() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if tg_op = 'INSERT' and new.status = 'PENDING' then
    perform push_note_to(new.addressee_id, 'SYNC_REQUEST', pname(new.requester_id) || ' wants to sync with you', 'Accept to message each other and see each other''s posts.', 'sync', 'person/' || new.requester_id);
  elsif tg_op = 'UPDATE' and new.status = 'ACCEPTED' and old.status = 'PENDING' then
    perform push_note_to(new.requester_id, 'SYNC_ACCEPTED', pname(new.addressee_id) || ' accepted your sync request', 'You can message each other now.', 'sync', 'person/' || new.addressee_id);
  end if;
  return null;
end $$;

create or replace function public.note_reaction() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare a uuid; who text;
begin
  if coalesce(new.reaction, '') = '' or (tg_op = 'UPDATE' and old.reaction is not distinct from new.reaction) then return null; end if;
  select author_id into a from moments where id = new.moment_id;
  if a is null or a = new.viewer_id or blocked_between(new.viewer_id, a) then return null; end if;
  who := pname(new.viewer_id);
  -- Changing a reaction over and over must not ring the author each time: one note per person per hour.
  if exists (select 1 from notifications where profile_id = a and kind = 'MOMENT_REACTION' and starts_with(title, who || ' reacted ') and created_at > now() - interval '1 hour') then return null; end if;
  perform push_note_to(a, 'MOMENT_REACTION', who || ' reacted ' || new.reaction || ' to your moment', 'Your moment is up for 24 hours.', 'feed', 'moments/' || a);
  return null;
end $$;

commit;
