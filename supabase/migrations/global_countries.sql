-- Global: build the code, switch on India only (docs/design/GLASS_REDESIGN_HANDOFF.md §1.3, §6d; CROSSRUN_USE_CASES.md C1–C3;
-- docs/backend/GLOBAL.md).
--
--   1. countries: one row per country with its on/off switch (enabled; only IN is on), dialling code, mobile number pattern, currency,
--      time zone and address format. Staff switch a country with set_country_enabled. currencies: code, minor units, symbol.
--   2. Phone numbers: phone_e164 turns what a person typed (with or without +, spaces, a leading 0) into +<code><number> and checks it
--      against the country's mobile pattern. sign_in_check says whether a number may have a profile: a valid number of a country that
--      is switched on. ensure_profile refuses to create a new profile for a number whose country is off
--      (BK_COUNTRY_OFF); people who already have a profile are never locked out. A new profile's country is set from the number.
--      set_my_locale stores only a country that is on.
--   3. A currency on every price: listings.currency (the page's prices and its items' prices), orders.currency (copied from the page),
--      tasks.currency (from the order, else INR: today's platform fares are rupees), vehicle_rates and bookings (fleet_phase2.sql), all
--      checked against currencies. Every existing row is INR, so nothing changes for India. A page may change its currency only before
--      its first order, and only to the currency of a country that is on (set_listing_currency).
--   4. Addresses in any format: addresses.country (default IN). Indian addresses keep exactly today's rules (10-digit mobile starting
--      6–9, 6-digit PIN, state). Others are checked against their country's format (mobile pattern, postal code pattern, region
--      required or not) and must be in a country that is on. Shipping (place_order_ship) stays India-only.
--   5. The switch is enforced at: sign-up, set_my_locale, addresses, bookings (pick-up and drop country; the booking takes the
--      pick-up country's currency), vehicle areas (every listed country) and set_listing_currency.
-- Safe to run more than once. Apply after fleet_phase2.sql (supabase/apply_all.sh does).
set search_path = public, extensions;

-- ---------- 1. currencies and countries ----------
create table if not exists public.currencies (
  code        text primary key check (code ~ '^[A-Z]{3}$'),
  minor_units int not null check (minor_units between 0 and 3),
  symbol      text not null check (length(symbol) between 1 and 5)
);
insert into public.currencies (code, minor_units, symbol) values
  ('INR', 2, '₹'), ('AED', 2, 'د.إ'), ('GBP', 2, '£'), ('USD', 2, '$'), ('CAD', 2, '$'), ('EUR', 2, '€'), ('SGD', 2, '$'), ('SAR', 2, '﷼'),
  ('AUD', 2, '$'), ('BDT', 2, '৳'), ('NPR', 2, 'रु'), ('LKR', 2, 'Rs'), ('JPY', 0, '¥')
on conflict (code) do update set minor_units = excluded.minor_units, symbol = excluded.symbol;

create table if not exists public.countries (
  code           text primary key check (code ~ '^[A-Z]{2}$'),
  name           text not null,
  enabled        boolean not null default false,
  dial_code      text not null check (dial_code ~ '^[0-9]{1,4}$'),
  mobile_regex   text not null,                     -- the national mobile number, without the dialling code or a leading 0
  currency       text not null references public.currencies (code),
  tz             text not null,
  address_format jsonb not null,                    -- {fields, region_required, region_label, postal_label, postal_regex}
  updated_at     timestamptz not null default now()
);
-- Starting values (mobile and postal patterns are the common forms, not a numbering authority's full rules). enabled is never
-- changed by a re-run: switch countries with set_country_enabled.
insert into public.countries (code, name, enabled, dial_code, mobile_regex, currency, tz, address_format) values
  ('IN', 'India', true, '91', '^[6-9][0-9]{9}$', 'INR', 'Asia/Kolkata',
   '{"fields": ["name", "phone", "line1", "line2", "city", "region", "postal"], "region_required": true, "region_label": "State", "postal_label": "PIN code", "postal_regex": "^[1-9][0-9]{5}$"}'),
  ('AE', 'United Arab Emirates', false, '971', '^5[0-9]{8}$', 'AED', 'Asia/Dubai',
   '{"fields": ["name", "phone", "line1", "line2", "city", "region"], "region_required": true, "region_label": "Emirate", "postal_label": null, "postal_regex": null}'),
  ('GB', 'United Kingdom', false, '44', '^7[0-9]{9}$', 'GBP', 'Europe/London',
   '{"fields": ["name", "phone", "line1", "line2", "city", "postal"], "region_required": false, "region_label": "County", "postal_label": "Postcode", "postal_regex": "^[A-Z]{1,2}[0-9][A-Z0-9]? ?[0-9][A-Z]{2}$"}'),
  ('US', 'United States', false, '1', '^[2-9][0-9]{2}[2-9][0-9]{6}$', 'USD', 'America/New_York',
   '{"fields": ["name", "phone", "line1", "line2", "city", "region", "postal"], "region_required": true, "region_label": "State", "postal_label": "ZIP code", "postal_regex": "^[0-9]{5}(-[0-9]{4})?$"}'),
  ('CA', 'Canada', false, '1', '^[2-9][0-9]{2}[2-9][0-9]{6}$', 'CAD', 'America/Toronto',
   '{"fields": ["name", "phone", "line1", "line2", "city", "region", "postal"], "region_required": true, "region_label": "Province", "postal_label": "Postal code", "postal_regex": "^[A-Z][0-9][A-Z] ?[0-9][A-Z][0-9]$"}'),
  ('PT', 'Portugal', false, '351', '^9[1236][0-9]{7}$', 'EUR', 'Europe/Lisbon',
   '{"fields": ["name", "phone", "line1", "line2", "postal", "city"], "region_required": false, "region_label": "District", "postal_label": "Código postal", "postal_regex": "^[0-9]{4}-[0-9]{3}$"}'),
  ('DE', 'Germany', false, '49', '^1[5-7][0-9]{8,10}$', 'EUR', 'Europe/Berlin',
   '{"fields": ["name", "phone", "line1", "line2", "postal", "city"], "region_required": false, "region_label": "State", "postal_label": "PLZ", "postal_regex": "^[0-9]{5}$"}'),
  ('FR', 'France', false, '33', '^[67][0-9]{8}$', 'EUR', 'Europe/Paris',
   '{"fields": ["name", "phone", "line1", "line2", "postal", "city"], "region_required": false, "region_label": "Region", "postal_label": "Code postal", "postal_regex": "^[0-9]{5}$"}'),
  ('ES', 'Spain', false, '34', '^[67][0-9]{8}$', 'EUR', 'Europe/Madrid',
   '{"fields": ["name", "phone", "line1", "line2", "postal", "city", "region"], "region_required": false, "region_label": "Province", "postal_label": "Código postal", "postal_regex": "^[0-9]{5}$"}'),
  ('SG', 'Singapore', false, '65', '^[89][0-9]{7}$', 'SGD', 'Asia/Singapore',
   '{"fields": ["name", "phone", "line1", "line2", "postal"], "region_required": false, "region_label": null, "postal_label": "Postal code", "postal_regex": "^[0-9]{6}$"}'),
  ('SA', 'Saudi Arabia', false, '966', '^5[0-9]{8}$', 'SAR', 'Asia/Riyadh',
   '{"fields": ["name", "phone", "line1", "line2", "city", "region", "postal"], "region_required": false, "region_label": "Region", "postal_label": "Postal code", "postal_regex": "^[0-9]{5}$"}'),
  ('AU', 'Australia', false, '61', '^4[0-9]{8}$', 'AUD', 'Australia/Sydney',
   '{"fields": ["name", "phone", "line1", "line2", "city", "region", "postal"], "region_required": true, "region_label": "State", "postal_label": "Postcode", "postal_regex": "^[0-9]{4}$"}'),
  ('BD', 'Bangladesh', false, '880', '^1[3-9][0-9]{8}$', 'BDT', 'Asia/Dhaka',
   '{"fields": ["name", "phone", "line1", "line2", "city", "region", "postal"], "region_required": false, "region_label": "Division", "postal_label": "Postcode", "postal_regex": "^[0-9]{4}$"}'),
  ('NP', 'Nepal', false, '977', '^9[78][0-9]{8}$', 'NPR', 'Asia/Kathmandu',
   '{"fields": ["name", "phone", "line1", "line2", "city", "region", "postal"], "region_required": false, "region_label": "Province", "postal_label": "Postal code", "postal_regex": "^[0-9]{5}$"}'),
  ('LK', 'Sri Lanka', false, '94', '^7[0-9]{8}$', 'LKR', 'Asia/Colombo',
   '{"fields": ["name", "phone", "line1", "line2", "city", "region", "postal"], "region_required": false, "region_label": "Province", "postal_label": "Postal code", "postal_regex": "^[0-9]{5}$"}'),
  ('JP', 'Japan', false, '81', '^[789]0[0-9]{8}$', 'JPY', 'Asia/Tokyo',
   '{"fields": ["name", "phone", "postal", "region", "city", "line1", "line2"], "region_required": true, "region_label": "Prefecture", "postal_label": "Postal code", "postal_regex": "^[0-9]{3}-?[0-9]{4}$"}')
on conflict (code) do update set name = excluded.name, dial_code = excluded.dial_code, mobile_regex = excluded.mobile_regex, currency = excluded.currency,
                                 tz = excluded.tz, address_format = excluded.address_format;
alter table public.countries enable row level security;
alter table public.currencies enable row level security;
revoke all on public.countries, public.currencies from public, anon, authenticated;   -- read through countries_list

create or replace function public.country_enabled(c text) returns boolean language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select enabled from countries where code = upper(btrim(c))), false)
$$;

-- For the country picker once signed in (address forms, Settings). Only countries that are on, unless p_all.
create or replace function public.countries_list(p_all boolean default false)
returns table (code text, name text, enabled boolean, dial_code text, currency text, minor_units int, currency_symbol text, tz text, address_format jsonb)
language sql stable security definer set search_path = public, extensions as $$
  select c.code, c.name, c.enabled, c.dial_code, c.currency, cu.minor_units, cu.symbol, c.tz, c.address_format
  from countries c join currencies cu on cu.code = c.currency
  where c.enabled or coalesce(p_all, false)
  order by (c.code = 'IN') desc, c.name
$$;

create or replace function public.set_country_enabled(p_code text, p_on boolean) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not is_staff() then raise exception 'staff only' using errcode = '42501'; end if;
  update countries set enabled = coalesce(p_on, false), updated_at = now() where code = upper(btrim(p_code));
  if not found then raise exception 'unknown country %', p_code; end if;
  return coalesce(p_on, false);
end $$;

-- ---------- 2. phone numbers ----------
-- The country of a +<digits> number by its dialling code (the longest that matches). +1 is the United States unless p_hint says CA.
create or replace function public.phone_country(p_e164 text, p_hint text default null) returns text
language sql stable security definer set search_path = public, extensions as $$
  select c.code from countries c
  where left(regexp_replace(coalesce(p_e164, ''), '[^0-9]', '', 'g'), length(c.dial_code)) = c.dial_code and coalesce(p_e164, '') like '+%'
  order by length(c.dial_code) desc, (c.code = upper(coalesce(p_hint, ''))) desc, (c.code = 'US') desc, c.code
  limit 1
$$;

-- What a person typed → +<code><number>, or null when it is not a valid mobile number of that country. Spaces, dashes, brackets and
-- one leading 0 (a trunk prefix) are dropped; without a + the country p_country (default IN) is assumed.
create or replace function public.phone_e164(p_raw text, p_country text default 'IN') returns text
language plpgsql stable security definer set search_path = public, extensions as $$
declare s text := btrim(coalesce(p_raw, '')); digits text; c countries; nat text;
begin
  digits := regexp_replace(s, '[^0-9]', '', 'g');
  if digits = '' then return null; end if;
  if left(s, 1) = '+' or left(s, 2) = '00' then
    if left(s, 2) = '00' then digits := substr(digits, 3); end if;
    select * into c from countries where code = phone_country('+' || digits, p_country);
    if not found then return null; end if;
    nat := substr(digits, length(c.dial_code) + 1);
  else
    select * into c from countries where code = upper(coalesce(nullif(btrim(p_country), ''), 'IN'));
    if not found then return null; end if;
    nat := digits;
  end if;
  if left(nat, 1) = '0' then nat := substr(nat, 2); end if;
  if nat !~ c.mobile_regex then return null; end if;
  return '+' || c.dial_code || nat;
end $$;

-- Whether a number may have a Bucks profile: {ok, e164, country, reason: null | INVALID | COUNTRY_OFF}. Callable once signed in (for
-- example to explain the refusal ensure_profile gives); see the grants at the end.
create or replace function public.sign_in_check(p_phone text, p_country text default 'IN') returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  with x as (select public.phone_e164(p_phone, p_country) e),
       y as (select x.e, public.phone_country(x.e, p_country) c from x)
  select jsonb_build_object('ok', y.e is not null and public.country_enabled(y.c), 'e164', y.e, 'country', y.c,
                            'reason', case when y.e is null then 'INVALID' when not public.country_enabled(y.c) then 'COUNTRY_OFF' end)
  from y
$$;

-- risk_hardening.sql's ensure_profile, plus: a new profile needs a number from a country that is on (by its dialling code), and takes
-- that country. Existing profiles are never refused. Only numbers in +<code> form are checked (Firebase tokens always carry that form);
-- a token without a number, or with a bare national number (older test tokens), is not.
create or replace function public.ensure_profile(p_name text, p_phone text default null) returns public.profiles
language plpgsql security definer set search_path = public, extensions as $$
declare p public.profiles; uid text := auth.jwt()->>'sub';
        ph text := nullif(auth.jwt()->>'phone_number', '');   -- p_phone is kept for older apps and ignored
        cc text;
begin
  if uid is null then raise exception 'not signed in'; end if;
  select * into p from profiles where auth_uid = uid;
  if not found then
    if ph like '+%' then
      cc := phone_country(ph);
      if not country_enabled(cc) then
        raise exception 'Bucks is not available in your country yet' using detail = 'BK_COUNTRY_OFF';
      end if;
    end if;
    loop
      begin insert into profiles (auth_uid, name, country) values (uid, left(coalesce(p_name, ''), 80), cc) returning * into p; exit;
      exception when unique_violation then if exists (select 1 from profiles where auth_uid = uid) then select * into p from profiles where auth_uid = uid; exit; end if; end;  -- short_code clash: retry
    end loop;
  end if;
  insert into profile_private (profile_id, phone) values (p.id, ph) on conflict (profile_id) do update set phone = coalesce(excluded.phone, profile_private.phone);
  return p;
end $$;

-- onboarding_v2.sql's set_my_locale, plus: a country that is off is not stored (the profile keeps its country; the language is still
-- saved). Not an error, because today's Android build sends the phone's own country and ignores errors, which would lose the language.
-- A value that is not a two-letter code still fails the column check, as before.
create or replace function public.set_my_locale(p_country text, p_language text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare my uuid := me(); c text := upper(nullif(btrim(p_country), ''));
begin
  if my is null then raise exception 'not signed in'; end if;
  if c ~ '^[A-Z]{2}$' and not country_enabled(c) then c := null; end if;
  update profiles set country = coalesce(c, country), language = coalesce(nullif(btrim(p_language), ''), language)
   where id = my;
end $$;

-- ---------- 3. a currency on every price ----------
alter table public.listings add column if not exists currency text not null default 'INR';
alter table public.orders   add column if not exists currency text not null default 'INR';
alter table public.tasks    add column if not exists currency text not null default 'INR';
do $$
declare r record;
begin
  for r in select * from (values ('listings'), ('orders'), ('tasks'), ('vehicle_rates'), ('bookings')) v(t) loop
    if not exists (select 1 from pg_constraint where conname = r.t || '_currency_fk') then
      execute format('alter table public.%I add constraint %I foreign key (currency) references public.currencies (code)', r.t, r.t || '_currency_fk');
    end if;
  end loop;
end $$;

-- An order is in its page's currency; a task in its order's (else INR, the platform fare's currency).
create or replace function public.order_currency() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  new.currency := coalesce((select currency from listings where id = new.listing_id), 'INR');
  return new;
end $$;
drop trigger if exists order_currency on public.orders;
create trigger order_currency before insert on public.orders for each row execute function public.order_currency();
create or replace function public.task_currency() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  new.currency := coalesce((select currency from orders where id = new.order_id), 'INR');
  return new;
end $$;
drop trigger if exists task_currency on public.tasks;
create trigger task_currency before insert on public.tasks for each row execute function public.task_currency();

-- A page's currency is set through set_listing_currency only (the column is not the app's to write directly after creation).
create or replace function public.guard_listing_currency() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if tg_op = 'INSERT' then
    if new.currency <> 'INR' and not exists (select 1 from countries where currency = new.currency and enabled) then
      raise exception 'prices in % are not available yet', new.currency using detail = 'BK_COUNTRY_OFF';
    end if;
  elsif new.currency is distinct from old.currency and coalesce(current_setting('bucks.currency_change', true), '') <> 'on' then
    raise exception 'change the currency with set_listing_currency';
  end if;
  return new;
end $$;
drop trigger if exists listing_currency_guard on public.listings;
create trigger listing_currency_guard before insert or update of currency on public.listings for each row execute function public.guard_listing_currency();

create or replace function public.set_listing_currency(p_listing uuid, p_currency text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare c text := upper(btrim(coalesce(p_currency, '')));
begin
  if not can_manage_listing(p_listing) then raise exception 'only the page''s owner or an admin can change this'; end if;
  if not exists (select 1 from countries where currency = c and enabled) then raise exception 'prices in % are not available yet', c using detail = 'BK_COUNTRY_OFF'; end if;
  if exists (select 1 from orders where listing_id = p_listing) then raise exception 'the currency can''t change after the first order'; end if;
  perform set_config('bucks.currency_change', 'on', true);
  update listings set currency = c where id = p_listing;
  perform set_config('bucks.currency_change', '', true);
  return c;
end $$;

-- Bookings: both countries must be on, and the price is in the pick-up country's currency. Vehicle areas: every listed country on.
create or replace function public.booking_country_gate() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if not country_enabled(new.pickup_country) or (new.drop_country is not null and not country_enabled(new.drop_country)) then
    raise exception 'Bucks is not available in that country yet' using detail = 'BK_COUNTRY_OFF';
  end if;
  new.currency := (select currency from countries where code = new.pickup_country);
  return new;
end $$;
drop trigger if exists booking_country_gate on public.bookings;
create trigger booking_country_gate before insert on public.bookings for each row execute function public.booking_country_gate();

create or replace function public.vehicle_area_country_gate() returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if exists (select 1 from unnest(new.countries) c where not country_enabled(c)) then
    raise exception 'Bucks is not available in that country yet' using detail = 'BK_COUNTRY_OFF';
  end if;
  return new;
end $$;
drop trigger if exists vehicle_area_country_gate on public.vehicle_areas;
create trigger vehicle_area_country_gate before insert or update of countries on public.vehicle_areas for each row execute function public.vehicle_area_country_gate();

-- ---------- 4. addresses in any format ----------
alter table public.addresses add column if not exists country text not null default 'IN';
alter table public.addresses drop constraint if exists addresses_phone_check;
alter table public.addresses drop constraint if exists addresses_pincode_check;
alter table public.addresses drop constraint if exists addresses_state_check;

-- India: exactly the old rules. Elsewhere: the country's mobile pattern (stored as +<code><number>), its postal pattern (upper case),
-- the region when the format needs one. The country must be on.
create or replace function public.address_format_check() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare c countries; e text;
begin
  new.country := upper(btrim(coalesce(new.country, 'IN')));
  if new.country = 'IN' then
    if new.phone !~ '^[6-9][0-9]{9}$' then raise exception 'enter a 10-digit mobile number the courier can call'; end if;
    if new.pincode !~ '^[1-9][0-9]{5}$' then raise exception 'enter a 6-digit pincode'; end if;
    if length(btrim(coalesce(new.state, ''))) not between 1 and 60 then raise exception 'enter the state'; end if;
    return new;
  end if;
  select * into c from countries where code = new.country;
  if not found or not c.enabled then raise exception 'Bucks is not available in that country yet' using detail = 'BK_COUNTRY_OFF'; end if;
  e := phone_e164(new.phone, new.country);
  if e is null or phone_country(e, new.country) <> new.country then raise exception 'enter a mobile number the courier can call'; end if;
  new.phone := e;
  new.pincode := upper(btrim(coalesce(new.pincode, '')));
  if (c.address_format->>'postal_regex') is not null and new.pincode !~ (c.address_format->>'postal_regex') then
    raise exception 'enter a valid %', lower(coalesce(c.address_format->>'postal_label', 'postal code'));
  end if;
  new.state := btrim(coalesce(new.state, ''));
  if coalesce((c.address_format->>'region_required')::boolean, false) and length(new.state) not between 1 and 60 then
    raise exception 'enter the %', lower(coalesce(c.address_format->>'region_label', 'region'));
  end if;
  if length(new.state) > 60 then raise exception 'the region is too long'; end if;
  return new;
end $$;
drop trigger if exists address_format_check on public.addresses;
create trigger address_format_check before insert or update on public.addresses for each row execute function public.address_format_check();

-- ---------- grants ----------
revoke all on function public.country_enabled(text), public.order_currency(), public.task_currency(), public.guard_listing_currency(),
  public.booking_country_gate(), public.vehicle_area_country_gate(), public.address_format_check() from public, anon, authenticated;
-- Signed-in callers only: the project never lets anon run a SECURITY DEFINER function (catalog_assertions.sql). Firebase signs the
-- person in before any of these can be called, so the picker before sign-in uses the list bundled in the app.
revoke all on function public.countries_list(boolean), public.sign_in_check(text, text), public.phone_e164(text, text), public.phone_country(text, text),
  public.set_country_enabled(text, boolean), public.set_listing_currency(uuid, text), public.ensure_profile(text, text), public.set_my_locale(text, text)
  from public, anon;
grant execute on function public.countries_list(boolean), public.sign_in_check(text, text), public.phone_e164(text, text), public.phone_country(text, text),
  public.set_country_enabled(text, boolean), public.set_listing_currency(uuid, text), public.ensure_profile(text, text),
  public.set_my_locale(text, text) to authenticated;
