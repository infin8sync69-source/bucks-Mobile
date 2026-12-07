-- Reports and moderation: anyone can report a post, comment, Moment, message, profile, listing, review or job; Bucks staff review the
-- reports and act on them. Store policy expects this of an app with user content (Apple 1.2, Google Play UGC), and so do India's
-- IT Rules 2021 (a complaint is acknowledged at once and decided within a fixed time; the person whose content is removed is told why).
-- Safe to re-run. Apply after the other migrations (supabase/apply_all.sh does). Tests: supabase/tests/reports_scenarios.sql.
--
--   report(type, id, reason, note)   file a report; the reporter stops seeing that post, comment, Moment or review at once
--   my_reports()                     what I reported and what Bucks decided
--   reports_to_review()              staff: open reports, one row per reported thing, most serious and oldest first
--   resolve_report(type, id, action) staff: DISMISS, REMOVE (take it down) or BAN (take it down and ban its author)
--   staff_unban(profile, note)       staff: lift a ban (an appeal that succeeded)
--
-- What a report keeps: a copy of what was reported (text, names, file paths) taken when it was filed, so the evidence survives an edit or
-- a delete. While a report is open, staff can open its files. Resolved reports are deleted after report_keep_days (180: the IT Rules
-- retention); the moderation log keeps who did what to which id, without the content.
--
-- Holds: a post, comment, Moment or review that report_hide_threshold different people (3) have reported is hidden from everyone but its
-- author until staff decide. Profiles, listings, jobs and messages are never hidden by reports alone: one group of people must not be
-- able to take a shop or a person off Bucks by reporting it. Banned people's posts, comments, Moments and reviews are hidden everywhere.
set search_path = public, extensions;

insert into public.settings (key, value) values
  ('report_hide_threshold', 3),   -- different people whose reports hide a post, comment, Moment or review until staff decide
  ('reports_per_day', 20),        -- reports one person may file in 24 hours
  ('report_keep_days', 180)       -- days a resolved report (and its copy of the content) is kept
on conflict (key) do nothing;

-- ---------- tables (read and written only through the functions below) ----------
create table if not exists public.reports (
  id           uuid primary key default public.uuid_v7(),
  reporter_id  uuid references public.profiles on delete set null,             -- null once the reporter deleted their account
  target_type  text not null check (target_type in ('POST', 'COMMENT', 'MOMENT', 'MESSAGE', 'PROFILE', 'LISTING', 'REVIEW', 'JOB')),
  target_id    uuid not null,
  author_id    uuid references public.profiles on delete set null,             -- whose content it is (for PROFILE: that person)
  reason       text not null check (reason in ('SPAM', 'SCAM', 'HARASSMENT', 'HATE', 'SEXUAL', 'CHILD_SAFETY', 'VIOLENCE', 'SELF_HARM',
                                                 'IMPERSONATION', 'ILLEGAL', 'PRIVACY', 'OTHER')),
  note         text not null default '' check (length(note) <= 500),
  snapshot     jsonb not null default '{}',
  media        text[] not null default '{}',                                    -- 'bucket/path' of the reported files
  status       text not null default 'OPEN' check (status in ('OPEN', 'ACTIONED', 'DISMISSED')),
  outcome      text not null default '',                                        -- what the reporter is told
  created_at   timestamptz not null default now(),
  resolved_at  timestamptz,
  resolved_by  uuid references public.profiles on delete set null
);
create unique index if not exists reports_one_open on public.reports (reporter_id, target_type, target_id) where status = 'OPEN';
create index if not exists reports_by_reporter on public.reports (reporter_id, target_type, target_id);
create index if not exists reports_open_target on public.reports (target_type, target_id) where status = 'OPEN';
create index if not exists reports_resolved on public.reports (resolved_at) where status <> 'OPEN';
alter table public.reports enable row level security;
revoke all on public.reports from public, anon, authenticated;

-- Things hidden while staff decide (see "Holds" above).
create table if not exists public.content_holds (
  target_type text not null,
  target_id   uuid not null,
  held_at     timestamptz not null default now(),
  primary key (target_type, target_id)
);
alter table public.content_holds enable row level security;
revoke all on public.content_holds from public, anon, authenticated;

-- Every hold and every staff decision: who, what, to which id, and the note. No copy of the content.
create table if not exists public.moderation_actions (
  id          uuid primary key default public.uuid_v7(),
  staff_id    uuid references public.profiles on delete set null,             -- null for an automatic hold
  target_type text not null,
  target_id   uuid not null,
  author_id   uuid references public.profiles on delete set null,
  action      text not null check (action in ('HOLD', 'DISMISS', 'REMOVE', 'BAN', 'UNBAN')),
  reports     int not null default 0,
  note        text not null default '' check (length(note) <= 500),
  created_at  timestamptz not null default now()
);
alter table public.moderation_actions enable row level security;
revoke all on public.moderation_actions from public, anon, authenticated;

-- ---------- what the caller should not see ----------
-- Used by can_see_post and can_see_moment (schema.sql) and the comments_read and reviews_read policies: content of a banned person,
-- content on hold (except to its author), and anything the caller reported.
create or replace function public.hidden_for_me(p_type text, p_id uuid, p_author uuid) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (select 1 from profiles a where a.id = p_author and a.status = 'BANNED')
      or (p_author is distinct from public.me() and exists (select 1 from content_holds h where h.target_type = p_type and h.target_id = p_id))
      or exists (select 1 from reports r where r.reporter_id = public.me() and r.target_type = p_type and r.target_id = p_id)
$$;

create or replace function public.report_reason_label(r text) returns text language sql immutable set search_path = public, extensions as $$
  select case r when 'SPAM' then 'spam' when 'SCAM' then 'a scam or fraud' when 'HARASSMENT' then 'harassment or bullying'
    when 'HATE' then 'hate speech' when 'SEXUAL' then 'sexual content' when 'CHILD_SAFETY' then 'endangering a child'
    when 'VIOLENCE' then 'violence or threats' when 'SELF_HARM' then 'self-harm' when 'IMPERSONATION' then 'pretending to be someone else'
    when 'ILLEGAL' then 'illegal goods or services' when 'PRIVACY' then 'sharing someone''s private information' else 'breaking the rules' end
$$;
create or replace function public.report_type_label(t text) returns text language sql immutable set search_path = public, extensions as $$
  select case t when 'POST' then 'post' when 'COMMENT' then 'comment' when 'MOMENT' then 'Moment' when 'MESSAGE' then 'message'
    when 'PROFILE' then 'profile' when 'LISTING' then 'listing' when 'REVIEW' then 'review' when 'JOB' then 'job' else 'content' end
$$;

-- A notification to anyone, the caller included (push_note skips the caller).
create or replace function public.report_note(p uuid, t text, b text) returns void language sql security definer set search_path = public, extensions as $$
  insert into notifications (profile_id, kind, title, body, route) select p, 'REPORT', left(t, 120), left(b, 240), 'my/reports' where p is not null
$$;

-- Comments and reviews are read straight from their tables; the same rule goes into their read policies (schema.sql made them).
drop policy if exists comments_read on public.post_comments;
create policy comments_read on public.post_comments for select to authenticated
  using (exists (select 1 from public.posts p where p.id = post_id) and not public.hidden_for_me('COMMENT', id, author_id));
drop policy if exists reviews_read on public.reviews;
create policy reviews_read on public.reviews for select to authenticated using (not public.hidden_for_me('REVIEW', id, author_id));

-- ---------- filing a report ----------
create or replace function public.report(p_type text, p_target uuid, p_reason text, p_note text default '') returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := public.me(); author uuid; snap jsonb; files text[] := '{}'; rid uuid; held int; mine reports;
        v_note text := left(btrim(coalesce(p_note, '')), 500);
begin
  if my is null then raise exception 'not signed in'; end if;
  if p_type is null or p_type not in ('POST', 'COMMENT', 'MOMENT', 'MESSAGE', 'PROFILE', 'LISTING', 'REVIEW', 'JOB') then raise exception 'this cannot be reported'; end if;
  if p_reason is null or p_reason not in ('SPAM', 'SCAM', 'HARASSMENT', 'HATE', 'SEXUAL', 'CHILD_SAFETY', 'VIOLENCE', 'SELF_HARM',
                                          'IMPERSONATION', 'ILLEGAL', 'PRIVACY', 'OTHER') then raise exception 'choose a reason'; end if;
  if p_reason = 'OTHER' and v_note = '' then raise exception 'tell us what is wrong'; end if;
  perform pg_advisory_xact_lock(hashtextextended('report:' || my::text, 0));

  -- Reporting the same thing again: an open report takes the new reason; a decided one stays decided.
  select * into mine from reports where reporter_id = my and target_type = p_type and target_id = p_target order by created_at desc limit 1;
  if found then
    if mine.status = 'OPEN' then update reports set reason = p_reason, note = coalesce(nullif(v_note, ''), reports.note) where id = mine.id; end if;
    return mine.id;
  end if;

  if (select count(*) from reports where reporter_id = my and created_at > now() - interval '24 hours') >= coalesce(setting('reports_per_day'), 20) then
    raise exception 'you have sent a lot of reports today; try again tomorrow';
  end if;

  -- Only what the caller can see, and never their own.
  if p_type = 'POST' then
    select p.author_id, jsonb_build_object('body', p.body, 'listing_id', p.listing_id, 'created_at', p.created_at),
           coalesce((select array_agg('posts/' || (e->>'path')) from jsonb_array_elements(case when jsonb_typeof(p.media) = 'array' then p.media else '[]' end) e
                     where e->>'path' is not null), '{}')
      into author, snap, files from posts p where p.id = p_target and public.can_see_post(p);
  elsif p_type = 'COMMENT' then
    select c.author_id, jsonb_build_object('body', c.body, 'post_id', c.post_id, 'created_at', c.created_at)
      into author, snap from post_comments c join posts p on p.id = c.post_id where c.id = p_target and public.can_see_post(p);
  elsif p_type = 'MOMENT' then
    select m.author_id, jsonb_build_object('caption', m.caption, 'media_type', m.media_type, 'created_at', m.created_at),
           case when m.media_path is not null then array['moments/' || m.media_path] else '{}' end
      into author, snap, files from moments m
      where m.id = p_target and (public.can_see_moment(m, null, null) or exists (select 1 from moment_views v where v.moment_id = m.id and v.viewer_id = my));
  elsif p_type = 'MESSAGE' then
    select m.sender_id, jsonb_build_object('body', m.body, 'attachment', m.attachment->>'name', 'conversation_id', m.conversation_id, 'created_at', m.created_at),
           case when m.attachment->>'path' is not null then array['chat/' || (m.attachment->>'path')] else '{}' end
      into author, snap, files from messages m where m.id = p_target and m.deleted_at is null and public.is_member(m.conversation_id);
  elsif p_type = 'PROFILE' then
    select p.id, jsonb_build_object('name', p.name, 'bio', p.bio, 'area', p.area, 'photo_url', p.photo_url, 'short_code', p.short_code)
      into author, snap from profiles p where p.id = p_target and p.status = 'ACTIVE';
  elsif p_type = 'LISTING' then
    if public.listing_role(p_target) is not null then raise exception 'you cannot report your own listing'; end if;
    select l.owner_id, jsonb_build_object('title', l.title, 'kind', l.kind, 'category', l.category, 'description', l.description, 'area', l.area, 'photo_url', l.photo_url)
      into author, snap from listings l where l.id = p_target and l.status = 'LIVE';
  elsif p_type = 'REVIEW' then
    select r.author_id, jsonb_build_object('comment', r.comment, 'vote', r.vote, 'listing_id', r.listing_id, 'created_at', r.created_at)
      into author, snap from reviews r where r.id = p_target;
  elsif p_type = 'JOB' then
    if exists (select 1 from jobs j where j.id = p_target and public.listing_role(j.listing_id) is not null) then raise exception 'you cannot report your own listing''s job'; end if;
    select j.created_by, jsonb_build_object('title', j.title, 'description', j.description, 'pay', j.pay, 'listing_id', j.listing_id)
      into author, snap from jobs j join listings l on l.id = j.listing_id where j.id = p_target and l.status = 'LIVE';
  end if;
  if snap is null then raise exception 'this is no longer on Bucks'; end if;
  if author = my then raise exception 'you cannot report your own %', report_type_label(p_type); end if;

  insert into reports (reporter_id, target_type, target_id, author_id, reason, note, snapshot, media)
  values (my, p_type, p_target, author, p_reason, v_note, snap, files) returning id into rid;

  if p_type in ('POST', 'COMMENT', 'MOMENT', 'REVIEW')
     and (select count(distinct reporter_id) from reports where target_type = p_type and target_id = p_target and status = 'OPEN') >= coalesce(setting('report_hide_threshold'), 3) then
    insert into content_holds (target_type, target_id) values (p_type, p_target) on conflict do nothing;
    get diagnostics held = row_count;
    if held > 0 then
      insert into moderation_actions (staff_id, target_type, target_id, author_id, action, reports)
      values (null, p_type, p_target, author, 'HOLD', (select count(*) from reports where target_type = p_type and target_id = p_target and status = 'OPEN'));
    end if;
  end if;

  perform report_note(my, 'We got your report', 'Thanks for telling us about this ' || report_type_label(p_type) || '. Bucks will look at it and let you know what we decided.');
  return rid;
end $$;

-- ---------- my reports ----------
create or replace function public.my_reports(lim int default 50)
returns table (id uuid, target_type text, target_id uuid, reason text, status text, outcome text, summary text, created_at timestamptz, resolved_at timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  select r.id, r.target_type, r.target_id, r.reason, r.status, r.outcome,
         left(coalesce(nullif(r.snapshot->>'body', ''), nullif(r.snapshot->>'comment', ''), nullif(r.snapshot->>'title', ''),
                       nullif(r.snapshot->>'name', ''), nullif(r.snapshot->>'caption', ''), nullif(r.snapshot->>'attachment', ''), ''), 140),
         r.created_at, r.resolved_at
  from reports r where r.reporter_id = public.me()
  order by r.created_at desc limit least(greatest(coalesce(lim, 50), 1), 100)
$$;

-- ---------- staff: the queue ----------
-- One row per reported thing. Most serious first (a child at risk, then sexual content, violence and self-harm), then oldest.
create or replace function public.reports_to_review(lim int default 50)
returns table (target_type text, target_id uuid, author_id uuid, author_name text, reports int, reasons text[], notes text[], snapshot jsonb, media text[],
               held boolean, priority int, first_at timestamptz, last_at timestamptz)
language sql stable security definer set search_path = public, extensions as $$
  with g as (
    select r.target_type, r.target_id, count(*)::int as n, array_agg(distinct r.reason) as reasons,
           coalesce(array_agg(r.note order by r.created_at) filter (where r.note <> ''), '{}') as notes,
           max(case when r.reason = 'CHILD_SAFETY' then 3 when r.reason in ('SEXUAL', 'VIOLENCE', 'SELF_HARM') then 2 else 1 end)::int as priority,
           min(r.created_at) as first_at, max(r.created_at) as last_at
    from reports r where public.is_staff() and r.status = 'OPEN' group by r.target_type, r.target_id)
  select g.target_type, g.target_id, l.author_id, coalesce(nullif(a.name, ''), 'Someone'), g.n, g.reasons, g.notes, l.snapshot, l.media,
         exists (select 1 from content_holds h where h.target_type = g.target_type and h.target_id = g.target_id),
         g.priority, g.first_at, g.last_at
  from g
  cross join lateral (select r.author_id, r.snapshot, r.media from reports r
                      where r.target_type = g.target_type and r.target_id = g.target_id and r.status = 'OPEN' order by r.created_at desc limit 1) l
  left join profiles a on a.id = l.author_id
  order by g.priority desc, g.first_at
  limit least(greatest(coalesce(lim, 50), 1), 200)
$$;

-- ---------- staff: deciding ----------
-- DISMISS: it stays (a hold is lifted). REMOVE: it is taken down. BAN: taken down and its author is banned (signed out of everything,
-- their listings suspended, off the driver map; their posts, comments, Moments and reviews hidden). A profile can be dismissed or banned,
-- a listing dismissed or suspended (REMOVE). Every open report on it is closed, each reporter is told the outcome and the author is told
-- what was removed and why. Returns how many reports were closed.
create or replace function public.resolve_report(p_type text, p_target uuid, p_action text, p_note text default '') returns int
language plpgsql security definer set search_path = public, extensions as $$
declare v_staff uuid := public.me(); author uuid; n int; why text; what text := report_type_label(p_type); v_outcome text; rv reviews; rep uuid;
        v_note text := left(btrim(coalesce(p_note, '')), 500);
begin
  if not public.is_staff() then raise exception 'only Bucks staff can decide reports'; end if;
  if p_action is null or p_action not in ('DISMISS', 'REMOVE', 'BAN') then raise exception 'choose dismiss, remove or ban'; end if;
  if p_type = 'PROFILE' and p_action = 'REMOVE' then raise exception 'a profile is dismissed or banned'; end if;
  if p_type = 'LISTING' and p_action = 'BAN' then raise exception 'suspend the listing (remove); ban its owner from their profile'; end if;
  perform pg_advisory_xact_lock(hashtextextended('resolve:' || p_type || ':' || p_target::text, 0));
  select count(*), (array_agg(r.author_id order by r.created_at desc))[1], report_reason_label(mode() within group (order by r.reason))
    into n, author, why from reports r where r.target_type = p_type and r.target_id = p_target and r.status = 'OPEN';
  if n = 0 then raise exception 'there are no open reports on this'; end if;

  if p_action in ('REMOVE', 'BAN') then
    if p_type = 'POST' then update posts set deleted_at = now() where id = p_target and deleted_at is null;
    elsif p_type = 'COMMENT' then delete from post_comments where id = p_target;
    elsif p_type = 'MOMENT' then delete from moments where id = p_target;
    elsif p_type = 'MESSAGE' then update messages set deleted_at = now() where id = p_target and deleted_at is null;
    elsif p_type = 'REVIEW' then
      delete from reviews where id = p_target returning * into rv;
      if rv.id is not null then
        update listings set trust_up = greatest(0, trust_up - (rv.vote > 0)::int), trust_down = greatest(0, trust_down - (rv.vote < 0)::int) where id = rv.listing_id;
      end if;
    elsif p_type = 'JOB' then update jobs set open = false where id = p_target;
    elsif p_type = 'LISTING' then update listings set status = 'SUSPENDED', online = false where id = p_target and status <> 'SUSPENDED';
    end if;
  end if;
  if p_action = 'BAN' and author is not null then
    update profiles set status = 'BANNED' where id = author and status = 'ACTIVE';
    update listings set status = 'SUSPENDED', online = false where owner_id = author and status <> 'SUSPENDED';
    delete from driver_presence where profile_id = author;
  end if;
  delete from content_holds where target_type = p_type and target_id = p_target;

  v_outcome := case p_action
    when 'DISMISS' then 'We looked at this ' || what || ' and it doesn''t break the Bucks rules, so it stays up.'
    when 'REMOVE' then case when p_type = 'LISTING' then 'We suspended this listing. Thanks for telling us.' else 'We removed this ' || what || '. Thanks for telling us.' end
    else 'We removed this ' || what || ' and banned the account behind it. Thanks for telling us.' end;
  for rep in select distinct r.reporter_id from reports r where r.target_type = p_type and r.target_id = p_target and r.status = 'OPEN' and r.reporter_id is not null loop
    perform report_note(rep, case p_action when 'DISMISS' then 'We reviewed your report' else 'We acted on your report' end, v_outcome);
  end loop;
  update reports set status = case p_action when 'DISMISS' then 'DISMISSED' else 'ACTIONED' end, outcome = v_outcome,
                     resolved_at = now(), resolved_by = v_staff
    where target_type = p_type and target_id = p_target and status = 'OPEN';
  insert into moderation_actions (staff_id, target_type, target_id, author_id, action, reports, note) values (v_staff, p_type, p_target, author, p_action, n, v_note);

  if p_action <> 'DISMISS' and author is not null then
    perform report_note(author,
      case when p_action = 'BAN' then 'Your Bucks account is banned' when p_type = 'LISTING' then 'Your listing is suspended' else 'We removed your ' || what end,
      'People reported it for ' || why || ', and Bucks found it breaks the rules.' || case when v_note <> '' then ' ' || v_note else '' end
      || ' If you think this is a mistake, contact Bucks support.');
  end if;
  return n;
end $$;

-- Lifting a ban after a successful appeal. Listings stay suspended until their owner asks for them back (staff review them again).
create or replace function public.staff_unban(p_profile uuid, p_note text default '') returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.is_staff() then raise exception 'only Bucks staff can lift a ban'; end if;
  update profiles set status = 'ACTIVE' where id = p_profile and status = 'BANNED';
  if not found then raise exception 'that account is not banned'; end if;
  insert into moderation_actions (staff_id, target_type, target_id, author_id, action, note) values (public.me(), 'PROFILE', p_profile, p_profile, 'UNBAN', left(btrim(coalesce(p_note, '')), 500));
  perform report_note(p_profile, 'Your Bucks account is back', 'We lifted the ban on your account. Your listings stay paused until Bucks checks them again.');
end $$;

-- ---------- staff can open a reported file while its report is open ----------
create or replace function public.staff_can_open(p_bucket text, p_name text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select public.is_staff() and exists (select 1 from reports r where r.status = 'OPEN' and r.media @> array[p_bucket || '/' || p_name])
$$;
do $$
begin
  if to_regclass('storage.objects') is not null then
    drop policy if exists bucks_reported_read on storage.objects;
    create policy bucks_reported_read on storage.objects for select to authenticated
      using (bucket_id in ('posts', 'moments', 'chat') and public.staff_can_open(bucket_id, name));
  end if;
end $$;

-- ---------- retention ----------
create or replace function public.purge_reports() returns int language sql security definer set search_path = public, extensions as $$
  with x as (delete from reports where status <> 'OPEN' and resolved_at < now() - make_interval(days => coalesce(setting('report_keep_days'), 180)::int) returning 1)
  select count(*)::int from x
$$;
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.schedule('bucks-purge-reports', '25 21 * * *', 'select public.purge_reports()');
  end if;
end $$;

-- ---------- grants ----------
revoke execute on function public.report_reason_label(text), public.report_type_label(text), public.report_note(uuid, text, text), public.purge_reports()
  from public, anon, authenticated;
revoke execute on function public.hidden_for_me(text, uuid, uuid), public.staff_can_open(text, text), public.report(text, uuid, text, text), public.my_reports(int), public.reports_to_review(int),
  public.resolve_report(text, uuid, text, text), public.staff_unban(uuid, text) from public, anon;
grant execute on function public.hidden_for_me(text, uuid, uuid), public.staff_can_open(text, text), public.report(text, uuid, text, text), public.my_reports(int), public.reports_to_review(int),
  public.resolve_report(text, uuid, text, text), public.staff_unban(uuid, text) to authenticated;
