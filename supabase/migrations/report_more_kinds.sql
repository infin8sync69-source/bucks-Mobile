-- Report business pages, reviews and recommendations, jobs and feedback-board posts (Play UGC policy: every surface where people
-- publish something can be reported). Extends social_safety.sql: the reports.target_kind check, report_content, report_queue and
-- review_report. Product ratings have no row id and stay out (their comments are short and shown only on the product).
--
-- Takedowns: LISTING → status SUSPENDED (the team is notified by note_listing_status); REVIEW → deleted (reviews_recount fixes the
-- trust counts); JOB → closed; FEEDBACK → deleted. BAN also suspends the owner's account, as for the other kinds.

do $$
declare c text;
begin
  for c in select conname from pg_constraint where conrelid = 'public.reports'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%target_kind%' loop
    execute format('alter table public.reports drop constraint %I', c);
  end loop;
end $$;
alter table public.reports add constraint reports_target_kind_check
  check (target_kind in ('POST', 'COMMENT', 'MOMENT', 'MESSAGE', 'PROFILE', 'LISTING', 'REVIEW', 'JOB', 'FEEDBACK'));

-- Staff decision on a report. REMOVE takes the content down (and closes every open report on it); BAN also suspends the owner;
-- DISMISS closes this report only.
create or replace function public.review_report(p_report uuid, p_action text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare r public.reports; a text := upper(p_action);
begin
  if not is_staff() then raise exception 'staff only'; end if;
  select * into r from reports where id = p_report for update;
  if not found then raise exception 'no such report'; end if;
  if a = 'DISMISS' then
    update reports set status = 'DISMISSED', action = 'NONE', reviewed_by = me(), reviewed_at = now() where id = p_report; return;
  end if;
  if a not in ('REMOVE', 'BAN') then raise exception 'action must be REMOVE, BAN or DISMISS'; end if;
  case r.target_kind
    when 'POST'     then update posts set deleted_at = now() where id = r.target_id and deleted_at is null;
    when 'COMMENT'  then delete from post_comments where id = r.target_id;
    when 'MOMENT'   then delete from moments where id = r.target_id;
    when 'MESSAGE'  then update messages set deleted_at = now() where id = r.target_id and deleted_at is null;
    when 'LISTING'  then update listings set status = 'SUSPENDED', online = false where id = r.target_id and status in ('LIVE', 'PENDING');
    when 'REVIEW'   then delete from reviews where id = r.target_id;
    when 'JOB'      then update jobs set open = false where id = r.target_id;
    when 'FEEDBACK' then delete from feedback_posts where id = r.target_id;
    else null;
  end case;
  if a = 'BAN' and r.target_owner is not null then update profiles set status = 'BANNED' where id = r.target_owner and status = 'ACTIVE'; end if;
  update reports set status = 'ACTIONED', action = case a when 'BAN' then 'BANNED' else 'REMOVED' end, reviewed_by = me(), reviewed_at = now()
   where target_kind = r.target_kind and target_id = r.target_id and status = 'OPEN';
end $$;

revoke execute on function public.review_report(uuid, text) from public, anon;
grant execute on function public.review_report(uuid, text) to authenticated;
