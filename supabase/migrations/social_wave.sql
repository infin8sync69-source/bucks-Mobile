-- Bucks social wave 1 (docs/SOCIAL_WAVE.md): the shared backend contract for chat cards, Save, Share to Moment, Ask my Syncs and chat
-- Plans. Additive only (released apps keep working), and every feature is off until its switch in settings is set to 1. Safe to run more
-- than once. Functions this wave changes in the files that define them: guard_message and can_see_moment (schema.sql), note_comment
-- (interactions.sql), push_notify (push.sql), rescreen_one / rescreen_all / the COMMENT kind (content_screen.sql), delete_my_account
-- (dispatch.sql).
--
--   1. Cards            messages.card and post_comments.card hold only {"kind", "id"} (kinds listing, item, job, post, plan), so a card can
--                       never carry a stale or forged price and the same payload fits an encrypted message body later. The body is the
--                       readable fallback older builds and push previews show. A sent card can't be changed; deleting the message clears it.
--                       resolve_cards() turns references into what the viewer may see now, or UNAVAILABLE, never an error.
--   2. Save             post_saves, private to the person who saved (save_post, my_saved_posts).
--   3. Share to Moment  moments.post_id: a Moment made from a PUBLIC post. The phone draws the sticker card into the Moment's image, so older
--                       builds show it as a normal Moment; can_see_moment hides it from anyone who can't see the post any more.
--   4. Ask my Syncs     posts.is_ask and posts.solved_comment_id; comment cards; ask_state, ask_answers, ask_suggestions; an opt-in alert to
--                       the asker's Syncs (user_settings.notify.asks), at most one a day each. Comments are content-screened from now on.
--   5. Plans            chat_plans and chat_plan_replies, readable only by the chat's current members; create_plan posts the plan card.
--
-- Privacy: counts of Syncs' ↑ are counts only (no names), adults' votes only, and ↓ is never read. Reports go through the existing kinds:
-- a plan is reported as its MESSAGE, an answer as a COMMENT, an ask as a POST.
set search_path = public, extensions;

insert into public.settings (key, value) values
  ('social_cards_on', 0), ('post_saves_on', 0), ('share_to_moment_on', 0), ('social_asks_on', 0), ('chat_plans_on', 0),
  ('ask_min_sync_up', 2), ('rate_card_per_hour', 120), ('rate_ask_per_hour', 5), ('rate_plan_per_hour', 20)
on conflict (key) do nothing;

-- A switch that is missing counts as off.
create or replace function public.wave_on(k text) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select coalesce(setting(k), 0) >= 1
$$;

-- ---------- 1. cards ----------

-- Exactly {"kind", "id"}: a known kind and a uuid, nothing else.
create or replace function public.card_ok(c jsonb) returns boolean language sql immutable set search_path = public, extensions as $$
  select c is null or (jsonb_typeof(c) = 'object'
    and (select array_agg(k order by k) from jsonb_object_keys(c) k) = array['id', 'kind']
    and jsonb_typeof(c -> 'kind') = 'string' and jsonb_typeof(c -> 'id') = 'string'
    and c ->> 'kind' in ('listing', 'item', 'job', 'post', 'plan')
    and c ->> 'id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
$$;

alter table public.messages add column if not exists card jsonb;
alter table public.post_comments add column if not exists card jsonb;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'messages_card_ok') then
    alter table public.messages add constraint messages_card_ok check (public.card_ok(card));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'post_comments_card_ok') then
    alter table public.post_comments add constraint post_comments_card_ok check (public.card_ok(card));
  end if;
end $$;

-- ---------- 5. plans (tables first: cards can point at them) ----------

create table if not exists public.chat_plans (
  id              uuid primary key default public.uuid_v7(),
  conversation_id uuid not null references public.conversations on delete cascade,
  created_by      uuid not null references public.profiles on delete cascade,
  title           text not null check (length(btrim(title)) between 1 and 80),
  options         jsonb not null check (jsonb_typeof(options) = 'array' and jsonb_array_length(options) between 1 and 3),  -- [{"place","at","listing_id"?,"lat"?,"lng"?}]
  message_id      uuid references public.messages on delete set null,
  cancelled_at    timestamptz,
  created_at      timestamptz not null default now()
);
create index if not exists chat_plans_conv_idx on public.chat_plans (conversation_id, created_at desc);
create index if not exists chat_plans_creator_idx on public.chat_plans (created_by);

create table if not exists public.chat_plan_replies (
  plan_id    uuid not null references public.chat_plans on delete cascade,
  profile_id uuid not null references public.profiles on delete cascade,
  choice     smallint not null check (choice between -1 and 2),   -- the option's index, or -1 for "Can't"
  updated_at timestamptz not null default now(),
  primary key (plan_id, profile_id)
);
create index if not exists chat_plan_replies_profile_idx on public.chat_plan_replies (profile_id);

-- May the signed-in person see and answer this plan? A member of its chat, while its card message stands (a sender's delete or a
-- staff takedown of that MESSAGE removes the plan too), and, in a direct chat, while neither side has blocked the other.
create or replace function public.plan_readable(p_plan uuid) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select exists (
    select 1 from chat_plans pl join conversations c on c.id = pl.conversation_id
    where pl.id = p_plan and is_member(pl.conversation_id)
      and (pl.message_id is null or exists (select 1 from messages m where m.id = pl.message_id and m.deleted_at is null))
      and not (c.kind = 'DIRECT' and exists (select 1 from conversation_members o where o.conversation_id = c.id and o.profile_id <> me()
                                                                                    and blocked_between(me(), o.profile_id))))
$$;

alter table public.chat_plans enable row level security;
alter table public.chat_plan_replies enable row level security;
drop policy if exists chat_plans_read on public.chat_plans;
create policy chat_plans_read on public.chat_plans for select to authenticated using (public.plan_readable(id));
drop policy if exists chat_plan_replies_read on public.chat_plan_replies;
create policy chat_plan_replies_read on public.chat_plan_replies for select to authenticated
  using (public.plan_readable(plan_id));
-- Writes go through create_plan, reply_plan and cancel_plan only.
revoke all on public.chat_plans, public.chat_plan_replies from anon;
revoke insert, update, delete on public.chat_plans, public.chat_plan_replies from authenticated;
grant select on public.chat_plans, public.chat_plan_replies to authenticated;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'chat_plans') then
      alter publication supabase_realtime add table public.chat_plans;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'chat_plan_replies') then
      alter publication supabase_realtime add table public.chat_plan_replies;
    end if;
  end if;
end $$;

-- A page as a card may show it: its own team always; anyone else while it is LIVE, not screened, and nobody is blocked.
create or replace function public.card_listing_ok(l public.listings) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select listing_role(l.id) is not null
      or (l.status = 'LIVE' and not blocked_between(me(), l.owner_id) and not is_screened('LISTING', l.id))
$$;

-- What the signed-in person may see of one shared thing, now. state: OK, SOLD_OUT (an item out of stock), CLOSED (a job no longer hiring, a
-- cancelled plan) or UNAVAILABLE (gone, not live, screened, blocked, or not theirs to see: then every other column is null).
-- up is the public ↑ count (↓ is never shown); my_vote is the viewer's own vote on a post.
create or replace function public.card_view(p_kind text, p_id uuid)
returns table (state text, title text, subtitle text, thumb text, price int, currency text, route text, up int, my_vote smallint)
language plpgsql stable security definer set search_path = public, extensions as $$
declare l listings; i items; j jobs; p posts; pl chat_plans; going int;
begin
  if me() is null or p_id is null then return query select 'UNAVAILABLE'::text, null::text, null::text, null::text, null::int, null::text, null::text, null::int, null::smallint; return; end if;
  if p_kind = 'listing' then
    select * into l from listings where id = p_id;
    if found and card_listing_ok(l) then
      return query select 'OK'::text, l.title, concat_ws(' · ', nullif(l.category, ''), nullif(l.area, '')), l.photo_url, null::int, l.currency,
                          'listing/' || l.id, l.trust_up, null::smallint;
      return;
    end if;
  elsif p_kind = 'item' then
    select * into i from items where id = p_id;
    if found then select * into l from listings where id = i.listing_id; end if;
    if i.id is not null and card_listing_ok(l) and (listing_role(l.id) is not null or not is_screened('ITEM', i.id)) then
      return query select case when not i.in_stock or coalesce(i.stock, 1) <= 0 then 'SOLD_OUT' else 'OK' end, i.name, l.title,
                          coalesce(i.photo_url, l.photo_url), i.price, l.currency, 'listing/' || l.id || '?item=' || i.id, null::int, null::smallint;
      return;
    end if;
  elsif p_kind = 'job' then
    select * into j from jobs where id = p_id;
    if found then select * into l from listings where id = j.listing_id; end if;
    if j.id is not null and card_listing_ok(l) and (listing_role(l.id) is not null or not is_screened('JOB', j.id)) then
      if not j.open and listing_role(l.id) is null then
        return query select 'CLOSED'::text, null::text, null::text, null::text, null::int, null::text, null::text, null::int, null::smallint;
        return;
      end if;
      return query select case when j.open then 'OK' else 'CLOSED' end, j.title, concat_ws(' · ', l.title, nullif(j.pay, '')), l.photo_url,
                          null::int, l.currency, 'job/' || j.id, null::int, null::smallint;
      return;
    end if;
  elsif p_kind = 'post' then
    select * into p from posts where id = p_id;
    if found and can_see_post(p) then
      return query select 'OK'::text,
                          coalesce((select x.title from listings x where x.id = p.listing_id), nullif((select a.name from profiles a where a.id = p.author_id), ''), 'Someone'),
                          left(p.body, 140), p.media -> 0 ->> 'path', null::int, null::text, 'post/' || p.id, p.up,
                          (select v.vote from post_votes v where v.post_id = p.id and v.profile_id = me());
      return;
    end if;
  elsif p_kind = 'plan' then
    select * into pl from chat_plans where id = p_id;
    if found and plan_readable(pl.id) then
      select count(*)::int into going from chat_plan_replies r where r.plan_id = pl.id and r.choice >= 0;
      return query select case when pl.cancelled_at is null then 'OK' else 'CLOSED' end, pl.title,
                          going || ' going', null::text, null::int, null::text,
                          'chat/' || pl.conversation_id || '?plan=' || pl.id, going, null::smallint;
      return;
    end if;
  end if;
  return query select 'UNAVAILABLE'::text, null::text, null::text, null::text, null::int, null::text, null::text, null::int, null::smallint;
end $$;

-- Many cards in one call (a chat screen's worth): [{"kind","id"}, ...], at most 100; anything malformed is skipped.
create or replace function public.resolve_cards(p_cards jsonb)
returns table (kind text, id uuid, state text, title text, subtitle text, thumb text, price int, currency text, route text, up int, my_vote smallint)
language sql stable security definer set search_path = public, extensions as $$
  select c.kind, c.id, v.state, v.title, v.subtitle, v.thumb, v.price, v.currency, v.route, v.up, v.my_vote
  from (select distinct e ->> 'kind' as kind, lower(e ->> 'id')::uuid as id
        from (select e from jsonb_array_elements(case when jsonb_typeof(p_cards) = 'array' then p_cards else '[]'::jsonb end) e limit 100) x
        where jsonb_typeof(e) = 'object' and card_ok(e)) c
  cross join lateral card_view(c.kind, c.id) v
$$;

-- BEFORE INSERT on messages and post_comments: a card is normalised, must come with fallback text, and may only point at something the
-- sender can see (and, for a plan, one in the same chat). Writes by the system (no caller) are trusted.
create or replace function public.card_guard() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.card is null then return new; end if;
  if not card_ok(new.card) then raise exception 'that card is not valid' using errcode = '23514'; end if;
  new.card := jsonb_build_object('kind', new.card ->> 'kind', 'id', lower(new.card ->> 'id'));
  if me() is null then return new; end if;
  if not wave_on(case when new.card ->> 'kind' = 'plan' then 'chat_plans_on' else 'social_cards_on' end) then
    raise exception 'sharing to chat is not switched on yet' using detail = 'BK_FEATURE_OFF';
  end if;
  -- The readable text older builds and push previews show, with a link to the thing (e.g. bucks.app/p/<id>).
  if coalesce(new.body, '') !~* '(https?://|bucks\.app/)[^[:space:]]+' then raise exception 'a card needs its fallback text with a link'; end if;
  if new.card ->> 'kind' = 'plan' then
    if tg_table_name <> 'messages' then raise exception 'a plan can only be shared in its own chat'; end if;
    if not exists (select 1 from chat_plans p where p.id = (new.card ->> 'id')::uuid and p.conversation_id = (to_jsonb(new) ->> 'conversation_id')::uuid) then
      raise exception 'that plan belongs to another chat';
    end if;
  end if;
  if (select v.state from card_view(new.card ->> 'kind', (new.card ->> 'id')::uuid) v) = 'UNAVAILABLE' then
    raise exception 'you can''t share this: it was removed or you can''t see it';
  end if;
  perform rate_hit('card');
  return new;
end $$;
drop trigger if exists card_guard on public.messages;
create trigger card_guard before insert on public.messages for each row execute function public.card_guard();
drop trigger if exists card_guard on public.post_comments;
create trigger card_guard before insert on public.post_comments for each row execute function public.card_guard();

-- ---------- 2. save ----------

create table if not exists public.post_saves (
  profile_id uuid not null references public.profiles on delete cascade,
  post_id    uuid not null references public.posts on delete cascade,
  created_at timestamptz not null default now(),
  primary key (profile_id, post_id)
);
create index if not exists post_saves_recent_idx on public.post_saves (profile_id, created_at desc);
alter table public.post_saves enable row level security;
drop policy if exists post_saves_own on public.post_saves;
create policy post_saves_own on public.post_saves for select to authenticated using (profile_id = public.me());
revoke all on public.post_saves from anon;
revoke insert, update, delete on public.post_saves from authenticated;
grant select on public.post_saves to authenticated;

-- Save or unsave a post; returns whether it is saved now. Only a post you can see can be saved; at most 2000 saves.
create or replace function public.save_post(p_post uuid, p_on boolean default true) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me();
begin
  if my is null then raise exception 'not signed in'; end if;
  if not coalesce(p_on, true) then delete from post_saves where profile_id = my and post_id = p_post; return false; end if;
  if not wave_on('post_saves_on') then raise exception 'saving posts is not switched on yet' using detail = 'BK_FEATURE_OFF'; end if;
  if not exists (select 1 from posts p where p.id = p_post and can_see_post(p)) then raise exception 'nothing to save: it was removed or you can''t see it'; end if;
  if (select count(*) from post_saves where profile_id = my) >= 2000 then raise exception 'you have saved 2000 posts: remove some first'; end if;
  insert into post_saves (profile_id, post_id) values (my, p_post) on conflict do nothing;
  return true;
end $$;

-- My saved posts that I can still see, newest first (the app loads the posts by id).
create or replace function public.my_saved_posts(lim int default 30, before timestamptz default null)
returns table (post_id uuid, saved_at timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  select s.post_id, s.created_at from post_saves s join posts p on p.id = s.post_id
  where s.profile_id = me() and (before is null or s.created_at < before) and can_see_post(p)
  order by s.created_at desc limit least(greatest(coalesce(lim, 30), 1), 100)
$$;

-- ---------- 3. share to moment ----------

alter table public.moments add column if not exists post_id uuid references public.posts on delete cascade;
create index if not exists moments_post_idx on public.moments (post_id) where post_id is not null;

create or replace function public.moment_share_guard() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare p posts;
begin
  if new.post_id is null or me() is null then return new; end if;
  if not wave_on('share_to_moment_on') then raise exception 'sharing posts to Moments is not switched on yet' using detail = 'BK_FEATURE_OFF'; end if;
  select * into p from posts where id = new.post_id;
  if not found or p.deleted_at is not null or not can_see_post(p) then raise exception 'you can''t share this post: it was removed or you can''t see it'; end if;
  if p.visibility <> 'PUBLIC' then raise exception 'only public posts can be shared to a Moment'; end if;
  return new;
end $$;
drop trigger if exists moment_share_guard on public.moments;
create trigger moment_share_guard before insert on public.moments for each row execute function public.moment_share_guard();

create or replace function public.note_moment_share() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare a uuid;
begin
  select author_id into a from posts where id = new.post_id;
  if a is not null and a <> new.author_id and not blocked_between(new.author_id, a)
     and not (is_minor(new.author_id) and not synced(new.author_id, a)) then
    perform push_note(a, 'MOMENT_SHARE', pname(new.author_id) || ' shared your post to their Moment', '', 'post/' || new.post_id);
  end if;
  return null;
end $$;
drop trigger if exists note_moment_share on public.moments;
create trigger note_moment_share after insert on public.moments for each row when (new.post_id is not null) execute function public.note_moment_share();

-- ---------- 4. ask my syncs ----------

alter table public.posts add column if not exists is_ask boolean not null default false;
alter table public.posts add column if not exists solved_comment_id uuid references public.post_comments on delete set null;
create index if not exists posts_ask_idx on public.posts (author_id, created_at desc) where is_ask;

-- An ask is made as an ask (it can't become one or stop being one later); only its author marks a comment on it as the answer.
create or replace function public.ask_guard() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if tg_op = 'INSERT' then
    if new.is_ask and me() is not null then
      if not wave_on('social_asks_on') then raise exception 'Ask my Syncs is not switched on yet' using detail = 'BK_FEATURE_OFF'; end if;
      perform rate_hit('ask');
    end if;
    new.solved_comment_id := null;
    return new;
  end if;
  if me() is null then return new; end if;
  if new.is_ask is distinct from old.is_ask then raise exception 'a post can''t change into or out of an ask'; end if;
  if new.solved_comment_id is distinct from old.solved_comment_id and new.solved_comment_id is not null
     and (not new.is_ask or not exists (select 1 from post_comments c where c.id = new.solved_comment_id and c.post_id = new.id)) then
    raise exception 'pick an answer from this ask';
  end if;
  return new;
end $$;
drop trigger if exists ask_guard on public.posts;
create trigger ask_guard before insert or update of is_ask, solved_comment_id on public.posts for each row execute function public.ask_guard();

-- The asker marks an answer as solved (or clears it with null).
create or replace function public.mark_solved(p_post uuid, p_comment uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if me() is null then raise exception 'not signed in'; end if;
  update posts set solved_comment_id = p_comment where id = p_post and author_id = me() and is_ask and deleted_at is null;
  if not found then raise exception 'only the person who asked can mark the answer'; end if;
end $$;

-- Alert the asker's Syncs who turned ask alerts on (user_settings.notify.asks), at most one ask alert a day each.
create or replace function public.note_ask() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare s uuid; who text;
begin
  if me() is null or is_screened('POST', new.id) then return null; end if;
  who := pname(new.author_id);
  for s in
    select case when y.requester_id = new.author_id then y.addressee_id else y.requester_id end
    from syncs y where y.status = 'ACCEPTED' and new.author_id in (y.requester_id, y.addressee_id) limit 500
  loop
    if exists (select 1 from user_settings u where u.profile_id = s and coalesce((u.notify ->> 'asks')::boolean, false))
       and not blocked_between(new.author_id, s)
       and not exists (select 1 from notifications n where n.profile_id = s and n.kind = 'ASK' and n.created_at > now() - interval '24 hours') then
      perform push_note(s, 'ASK', who || ' asked their Syncs', left(new.body, 120), 'post/' || new.id);
    end if;
  end loop;
  return null;
end $$;
drop trigger if exists note_ask on public.posts;
drop trigger if exists zz_note_ask on public.posts;
create trigger zz_note_ask after insert on public.posts for each row when (new.is_ask) execute function public.note_ask();

-- feed_v2 returns fixed columns, so the app asks for the ask state of the posts it shows. Only asks come back.
create or replace function public.ask_state(p_posts uuid[]) returns table (post_id uuid, solved_comment_id uuid, answers int)
language sql stable security definer set search_path = public, extensions as $$
  select p.id, p.solved_comment_id, p.comments from posts p
  where p.id = any(p_posts[1:200]) and p.is_ask and can_see_post(p)
$$;

-- How many of my Syncs (adults only) ↑ what a card points at. A count, never names; ↓ is never read.
create or replace function public.syncs_up(p_kind text, p_id uuid) returns int language sql stable security definer set search_path = public, extensions as $$
  select case when not personalised_for(me()) or (select v.state from card_view(p_kind, p_id) v) = 'UNAVAILABLE' then 0 else case p_kind
    when 'listing' then (select count(*) from reviews r where r.listing_id = p_id and r.vote = 1 and r.author_id <> me() and synced(me(), r.author_id) and not is_minor(r.author_id))
    when 'item'    then (select count(*) from items i join product_ratings r on r.listing_id = i.listing_id and r.product_key = item_product_key(i.details, i.id)
                          where i.id = p_id and r.vote = 1 and r.profile_id <> me() and synced(me(), r.profile_id) and not is_minor(r.profile_id))
    when 'job'     then (select count(*) from jobs j join reviews r on r.listing_id = j.listing_id
                          where j.id = p_id and r.vote = 1 and r.author_id <> me() and synced(me(), r.author_id) and not is_minor(r.author_id))
    when 'post'    then (select count(*) from post_votes v where v.post_id = p_id and v.vote = 1 and v.profile_id <> me() and synced(me(), v.profile_id) and not is_minor(v.profile_id))
    else 0 end end::int
$$;

-- The answers to an ask, best first: the solved one, then by how many of the viewer's Syncs ↑ what the answer points at, then the public ↑
-- count, then oldest first. Screened answers and people on either side of a block are left out (the author of an answer always sees theirs).
create or replace function public.ask_answers(p_post uuid)
returns table (comment_id uuid, author_id uuid, author_name text, author_photo text, body text, card jsonb, created_at timestamptz, syncs_up int, up int, solved boolean)
language sql stable security definer set search_path = public, extensions as $$
  with a as (
    select c.*, p.solved_comment_id as solved_id
    from posts p join post_comments c on c.post_id = p.id
    where p.id = p_post and p.is_ask and can_see_post(p) and not blocked_between(me(), c.author_id)
      and (c.author_id = me() or not is_screened('COMMENT', c.id))
  )
  select a.id, a.author_id, nullif(pr.name, ''), pr.photo_url, a.body, a.card, a.created_at,
         case when a.card is null then 0 else syncs_up(a.card ->> 'kind', (a.card ->> 'id')::uuid) end,
         coalesce(v.up, 0), a.id = a.solved_id
  from a join profiles pr on pr.id = a.author_id
  left join lateral (select x.up from card_view(a.card ->> 'kind', (a.card ->> 'id')::uuid) x where a.card is not null) v on true
  order by (a.id = a.solved_id) desc nulls last, 8 desc, 9 desc, a.created_at
  limit 100
$$;

-- Pages that at least ask_min_sync_up (never under 2) of my Syncs recommended (↑), for a question: shown above the answers and on an
-- empty search. Empty while the switch is off.
create or replace function public.ask_suggestions(q text, lat double precision, lng double precision)
returns table (listing_id uuid, title text, category text, photo_url text, area text, distance_m double precision, syncs_up int)
language sql stable security definer set search_path = public, extensions as $$
  select s.id, s.title, s.category, s.photo_url, s.area, s.distance_m, n.c
  from search_listings(q, lat, lng, 50000, null, 40) s
  cross join lateral (select syncs_up('listing', s.id) c) n
  where wave_on('social_asks_on') and personalised_for(me()) and length(btrim(coalesce(q, ''))) > 1
    and n.c >= greatest(coalesce(setting('ask_min_sync_up'), 2), 2)
  order by n.c desc, s.distance_m nulls last
  limit 5
$$;

-- ---------- 5. plans ----------

-- Make a plan in a direct or group chat and post its card. p_options: up to 3 of {"place" (1-120 chars), "at" (a time, at most an hour
-- ago), "listing_id"?, "lat"?, "lng"?}: a place, never a person's position. p_fallback is the readable text (the phone writes it with
-- local times); without it the server writes one without times.
create or replace function public.create_plan(p_conv uuid, p_title text, p_options jsonb, p_fallback text default null) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me(); c conversations; opts jsonb := '[]'; o jsonb; t timestamptz; pid uuid; mid uuid; body text;
begin
  if my is null then raise exception 'not signed in'; end if;
  if not wave_on('chat_plans_on') then raise exception 'Plans are not switched on yet' using detail = 'BK_FEATURE_OFF'; end if;
  select * into c from conversations where id = p_conv;
  if not found or not is_member(p_conv) then raise exception 'you are not in this chat'; end if;
  if c.kind not in ('DIRECT', 'GROUP') then raise exception 'plans are for chats with people'; end if;
  if exists (select 1 from conversation_members o where o.conversation_id = p_conv and o.profile_id <> my and blocked_between(my, o.profile_id)) and c.kind = 'DIRECT' then
    raise exception 'you can''t message this person';
  end if;
  if length(btrim(coalesce(p_title, ''))) not between 1 and 80 then raise exception 'give the plan a title (up to 80 characters)'; end if;
  if jsonb_typeof(p_options) <> 'array' or jsonb_array_length(p_options) not between 1 and 3 then raise exception 'a plan has one to three options'; end if;
  for o in select * from jsonb_array_elements(p_options) loop
    if jsonb_typeof(o) <> 'object' or length(btrim(coalesce(o ->> 'place', ''))) not between 1 and 120 then raise exception 'each option needs a place'; end if;
    begin t := (o ->> 'at')::timestamptz; exception when others then t := null; end;
    if t is null or t < now() - interval '1 hour' or t > now() + interval '365 days' then raise exception 'each option needs a time that is still to come'; end if;
    if (o ? 'lat') <> (o ? 'lng') or (o ? 'lat' and ((o ->> 'lat')::double precision not between -90 and 90 or (o ->> 'lng')::double precision not between -180 and 180)) then
      raise exception 'that place''s position is not valid';
    end if;
    -- A place to meet, never someone's position: about 100 m for adults; a minor's plan keeps a page, not coordinates.
    opts := opts || jsonb_strip_nulls(jsonb_build_object('place', btrim(o ->> 'place'), 'at', t,
              'listing_id', case when o ->> 'listing_id' ~* '^[0-9a-f-]{36}$' then lower(o ->> 'listing_id') end,
              'lat', case when o ? 'lat' and not is_minor(my) then round((o ->> 'lat')::numeric, 3) end,
              'lng', case when o ? 'lng' and not is_minor(my) then round((o ->> 'lng')::numeric, 3) end));
  end loop;
  if screen_hit(btrim(p_title) || ' ' || (select string_agg(x ->> 'place', ' ') from jsonb_array_elements(opts) x), 'ALL') then
    raise exception 'this plan can''t be posted';
  end if;
  perform rate_hit('plan');
  insert into chat_plans (conversation_id, created_by, title, options) values (p_conv, my, btrim(p_title), opts) returning id into pid;
  -- The server writes the first line (so a report always shows the real plan); the phone's text with local times follows.
  body := '📅 Plan: ' || btrim(p_title) || ' · ' || (select string_agg(x ->> 'place', ' / ') from jsonb_array_elements(opts) x)
          || ' · bucks.app/plan/' || pid
          || coalesce(E'\n' || nullif(left(btrim(coalesce(p_fallback, '')), 300), ''), '');
  insert into messages (conversation_id, sender_id, body, card) values (p_conv, my, body, jsonb_build_object('kind', 'plan', 'id', pid::text)) returning id into mid;
  update chat_plans set message_id = mid where id = pid;
  return pid;
end $$;

-- Pick an option (0, 1 or 2) or -1 for "Can't". Members of the chat only, while the plan stands.
create or replace function public.reply_plan(p_plan uuid, p_choice int) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare pl chat_plans;
begin
  if me() is null then raise exception 'not signed in'; end if;
  select * into pl from chat_plans where id = p_plan;
  if not found or not plan_readable(p_plan) then raise exception 'you are not in this chat, or this plan was removed'; end if;
  if pl.cancelled_at is not null then raise exception 'this plan was cancelled'; end if;
  if p_choice is null or p_choice < -1 or p_choice >= jsonb_array_length(pl.options) then raise exception 'pick one of the options'; end if;
  insert into chat_plan_replies (plan_id, profile_id, choice) values (p_plan, me(), p_choice)
  on conflict (plan_id, profile_id) do update set choice = excluded.choice, updated_at = now();
end $$;

create or replace function public.cancel_plan(p_plan uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  update chat_plans set cancelled_at = now() where id = p_plan and created_by = me() and cancelled_at is null and plan_readable(id);
  if not found then raise exception 'only the person who made the plan can cancel it'; end if;
end $$;

-- One plan with everyone's replies, for members of its chat.
create or replace function public.plan_view(p_plan uuid)
returns table (id uuid, conversation_id uuid, created_by uuid, title text, options jsonb, cancelled_at timestamptz, created_at timestamptz, my_choice smallint, replies jsonb)
language sql stable security definer set search_path = public, extensions as $$
  select pl.id, pl.conversation_id, pl.created_by, pl.title, pl.options, pl.cancelled_at, pl.created_at,
         (select r.choice from chat_plan_replies r where r.plan_id = pl.id and r.profile_id = me()),
         coalesce((select jsonb_agg(jsonb_build_object('profile_id', r.profile_id, 'name', nullif(p.name, ''), 'choice', r.choice) order by r.updated_at)
                   from chat_plan_replies r join profiles p on p.id = r.profile_id where r.plan_id = pl.id), '[]')
  from chat_plans pl
  where pl.id = p_plan and plan_readable(pl.id)
$$;

-- ---------- consent gate on the new tables (guardian_gate.sql runs before this file) ----------
do $$
declare t text;
begin
  foreach t in array array['chat_plans', 'chat_plan_replies'] loop
    execute format('drop trigger if exists a1_guardian on public.%I', t);
    execute format('create trigger a1_guardian before insert on public.%I for each row execute function public.guardian_guard(%L)', t, 'consent');
  end loop;
end $$;

-- ---------- grants ----------
revoke execute on function public.wave_on(text), public.card_listing_ok(public.listings), public.card_view(text, uuid), public.card_guard(),
  public.moment_share_guard(), public.note_moment_share(), public.ask_guard(), public.note_ask(), public.syncs_up(text, uuid)
  from public, anon, authenticated;
revoke execute on function public.plan_readable(uuid) from public, anon;
grant execute on function public.plan_readable(uuid) to authenticated;
revoke execute on function public.resolve_cards(jsonb), public.save_post(uuid, boolean), public.my_saved_posts(int, timestamptz), public.mark_solved(uuid, uuid),
  public.ask_state(uuid[]), public.ask_answers(uuid), public.ask_suggestions(text, double precision, double precision),
  public.create_plan(uuid, text, jsonb, text), public.reply_plan(uuid, int), public.cancel_plan(uuid), public.plan_view(uuid) from public, anon;
grant execute on function public.resolve_cards(jsonb), public.save_post(uuid, boolean), public.my_saved_posts(int, timestamptz), public.mark_solved(uuid, uuid),
  public.ask_state(uuid[]), public.ask_answers(uuid), public.ask_suggestions(text, double precision, double precision),
  public.create_plan(uuid, text, jsonb, text), public.reply_plan(uuid, int), public.cancel_plan(uuid), public.plan_view(uuid) to authenticated;

-- ---------- this wave's edits elsewhere must be in place ----------
-- The rest of the contract lives where those functions are defined (see the top of this file). Applying this file alone would leave sent
-- cards editable, comments unscreened and deleted accounts' saves and plans behind, so stop instead.
do $$
declare missing text[] := '{}';
begin
  if pg_get_functiondef('public.guard_message()'::regprocedure) not like '%card%' then missing := array_append(missing, 'guard_message (schema.sql)'); end if;
  if pg_get_functiondef('public.can_see_moment(public.moments, double precision, double precision)'::regprocedure) not like '%post_id%' then missing := array_append(missing, 'can_see_moment (schema.sql)'); end if;
  if pg_get_functiondef('public.note_comment()'::regprocedure) not like '%COMMENT%' then missing := array_append(missing, 'note_comment (interactions.sql)'); end if;
  if pg_get_functiondef('public.push_notify()'::regprocedure) not like '%post_comments%' then missing := array_append(missing, 'push_notify (push.sql)'); end if;
  if pg_get_functiondef('public.rescreen_one(text, uuid)'::regprocedure) not like '%COMMENT%' then missing := array_append(missing, 'rescreen_one (content_screen.sql)'); end if;
  if not exists (select 1 from pg_trigger where tgname = 'a0_screen_row' and tgrelid = 'public.post_comments'::regclass) then missing := array_append(missing, 'a0_screen_row trigger (content_screen.sql)'); end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'post_comments' and policyname = 'comments_screen') then missing := array_append(missing, 'comments_screen policy (content_screen.sql)'); end if;
  if pg_get_functiondef('public.delete_my_account()'::regprocedure) not like '%chat_plans%' then missing := array_append(missing, 'delete_my_account (dispatch.sql)'); end if;
  if cardinality(missing) > 0 then
    raise exception 'social_wave.sql needs its edits in other files first: %', array_to_string(missing, ', ');
  end if;
end $$;
