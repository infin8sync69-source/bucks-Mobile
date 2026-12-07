-- Consent to the privacy policy and terms of use (India's DPDP Act 2023: consent is a clear yes to a notice, and the business must be
-- able to show it was given). Each person's yes is kept per version; raising legal_version asks everyone again the next time they open
-- the app. Safe to re-run. Apply after the other migrations (supabase/apply_all.sh does). Tests: supabase/tests/consent_scenarios.sql.
--
--   legal_status()        the version people must accept now, and the latest version I accepted (0: none)
--   accept_legal(version) I agree to that version (only the current one can be accepted)
--
-- The policy and terms themselves are the pages in web/ (privacy.html, terms.html); their version line must match legal_version.
-- A consent row outlives "Delete my account" (the profile row is kept, anonymised): it is the record that consent was given while the
-- account existed.
set search_path = public, extensions;

insert into public.settings (key, value) values
  ('legal_version', 1)   -- the privacy policy and terms version everyone must have accepted; raise it when either changes materially
on conflict (key) do nothing;

create table if not exists public.consents (
  profile_id  uuid not null references public.profiles on delete cascade,
  version     int not null check (version > 0),
  accepted_at timestamptz not null default now(),
  primary key (profile_id, version)
);
alter table public.consents enable row level security;
revoke all on public.consents from public, anon, authenticated;

create or replace function public.legal_status() returns table (required int, accepted int)
language sql stable security definer set search_path = public, extensions as $$
  select coalesce(setting('legal_version'), 1)::int,
         coalesce((select max(c.version) from consents c where c.profile_id = public.me()), 0)
  where public.me() is not null
$$;

create or replace function public.accept_legal(p_version int) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := public.me(); cur int := coalesce(setting('legal_version'), 1)::int;
begin
  if my is null then raise exception 'not signed in'; end if;
  if p_version is distinct from cur then raise exception 'the terms have changed; please read the latest version'; end if;
  insert into consents (profile_id, version) values (my, cur) on conflict do nothing;
end $$;

revoke execute on function public.legal_status(), public.accept_legal(int) from public, anon;
grant execute on function public.legal_status(), public.accept_legal(int) to authenticated;
