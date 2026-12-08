# Backend global: countries, phone numbers, currency, addresses (only India on)

Branch `claude/backend-phases-81f119`. Written 2026-12-02. **Applied to the live project** (`lboxctryrktwdsvywfqp`) on 2026-12-02 with the owner's go-ahead; what was checked before and after is in [APPLIED_2026-12-02.md](APPLIED_2026-12-02.md).
Spec: `docs/design/GLASS_REDESIGN_HANDOFF.md` §1.3 and §6d ("build the code, switch on India only"); `docs/design/CROSSRUN_USE_CASES.md` C1–C3.
One migration: `supabase/migrations/global_countries.sql` (after `fleet_phase2.sql`).

## What is verified and what is not

| Item | Status |
|---|---|
| Whole stack applies on fresh PostgreSQL 16 + PostGIS; every suite passes | Database CI (run at the end of this file): 42 suites, 0 fail |
| New suite | `global_countries_scenarios.sql`, 44 ok: only IN on; phone normalisation (+91, leading 0, 00, UK, Portugal, +1 US/CA); sign-up refused for a country that is off and allowed once on; nobody locked out when switched off again; locale; Indian addresses keep today's rules; a Portuguese address once PT is on; page currency, order currency, booking currency; booking and vehicle-area countries gated; staff-only switch |
| Changed suite | `onboarding_v2_scenarios.sql`: `set_my_locale('es', …)` no longer stores Spain (it is off); India is stored |
| Mobile and postal patterns for the 15 non-Indian countries | **Starting values, not checked against each numbering plan or postal authority.** Check each before switching that country on |
| Firebase phone sign-in outside India, app country picker, price formatting in the apps | **Not verified** (app and Firebase console work) |

## Schema

| Object | What |
|---|---|
| `currencies` | `code` (ISO 4217), `minor_units`, `symbol`. 13 seeded (INR, AED, GBP, USD, CAD, EUR, SGD, SAR, AUD, BDT, NPR, LKR, JPY) |
| `countries` | `code` (ISO 3166), `name`, **`enabled`** (the switch; only `IN` true), `dial_code`, `mobile_regex`, `currency`, `tz`, `address_format` jsonb (`fields`, `region_required`, `region_label`, `postal_label`, `postal_regex`). 16 seeded. A re-run never changes `enabled` |
| `listings.currency`, `orders.currency`, `tasks.currency` | default `INR`; every existing row is INR, so India behaves exactly as today. Orders copy the page's currency; tasks copy their order's (instant rides: INR, the platform fare) |
| `vehicle_rates.currency`, `bookings.currency` | (Phase 2) now checked against `currencies`; a booking takes its pick-up country's currency |
| `addresses.country` | default `IN`. The old column checks on phone, PIN and state are replaced by a trigger: India keeps exactly the old rules; other countries use their format |

`items.price` stays an integer in the page's currency (for INR, rupees, as today). Amounts in `vehicle_rates` and `bookings` are `numeric(12,2)`.

## Where the switch is enforced

| Place | Rule |
|---|---|
| `ensure_profile` (sign-up) | A **new** profile needs a `+<code>` number from a country that is on (by dialling code), else `Bucks is not available in your country yet` (detail `BK_COUNTRY_OFF`). The new profile's `country` is set from the number. Existing profiles are never refused, even after their country is switched off. |
| `set_my_locale` | A two-letter country that is off is **not stored** (no error; the language is still saved). See risk 2. |
| `addresses` | A non-Indian address must be in a country that is on. |
| `bookings` | Pick-up and drop countries must be on. |
| `vehicle_areas` | Every listed country must be on. |
| `set_listing_currency` / new pages | Only the currency of a country that is on. |

## Functions the apps call

All need a signed-in user (the project never lets `anon` run a SECURITY DEFINER function, `catalog_assertions.sql`).

| Function | Parameters | Returns |
|---|---|---|
| `countries_list` | `p_all boolean = false` | `code, name, enabled, dial_code, currency, minor_units, currency_symbol, tz, address_format` (only countries that are on unless `p_all`) |
| `phone_e164` | `p_raw text, p_country text = 'IN'` | `+<code><number>` or null if not a valid mobile of that country (spaces, dashes, one leading 0, `00` handled) |
| `phone_country` | `p_e164 text, p_hint text = null` | ISO code by dialling code (+1 → US unless the hint says CA) |
| `sign_in_check` | `p_phone text, p_country text = 'IN'` | jsonb `{ok, e164, country, reason: null \| INVALID \| COUNTRY_OFF}` |
| `set_listing_currency` (owner/admin) | `p_listing uuid, p_currency text` | the code; only before the page's first order, only a currency of a country that is on |
| `set_country_enabled` (staff) | `p_code text, p_on boolean` | the new state |
| `ensure_profile`, `set_my_locale` | unchanged signatures | see above |

Address forms: read `address_format` from `countries_list` (field order, which are required, labels, postal pattern). Save with the same
columns as today plus `country`: `state` holds the region, `pincode` the postal code. Non-Indian phones are stored as `+<code><number>`.

## Risks and open questions

1. **The sign-in screen can't ask the server before sign-in.** Firebase signs the person in first; only then can the app call anything.
   The country picker before sign-in must use a list bundled in the app (only India for now), and `ensure_profile` refuses an off-country
   number after the SMS has been sent. An unauthenticated check would need an Edge Function; not built.
2. **`set_my_locale` ignores a country that is off instead of failing.** Today's Android build sends the phone's own country and swallows
   errors, so a failure would also lose the language. Someone in India whose phone is set to another region keeps `country` from their number.
3. **Shipping stays India-only.** `place_order_ship` still checks an Indian phone and PIN; `ships_india` is unchanged. Shipping abroad
   (a "ships to" list per page, international couriers) is not built.
4. **No currency conversion anywhere.** A cart is one page, so one currency. Search, Explore and fleet totals report per currency.
5. **`items.price` is an integer**: right for INR and JPY, but a page in EUR or USD can't price cents. Moving it to numeric touches
   `place_order`, `place_order_ship` and every app; left for when a cents country is switched on.
6. **Seeded patterns are starting values** (see above). Switching a country on should come with checking its row in `countries`.
7. **Turning a country on is a staff action with immediate effect** (sign-ups, addresses, bookings). Turning it off never locks out people
   who already have a profile; their new addresses, bookings and vehicle areas in that country are refused.
8. **Firebase**: phone sign-in for other countries must also be allowed in the Firebase console (SMS region policy). Not checked.
9. The review demo number (+91 60000 00001) is Indian, so App Review sign-in is unaffected.

## CI

Database CI, workflow_dispatch on this branch: https://github.com/infin8sync69-source/bucks-Mobile/actions/runs/46839049113, conclusion **success**: 42 suites, 0 fail (`global_countries_scenarios` 44 ok, `fleet_phase2_scenarios` 48, `social_phase1b_scenarios` 67, `discovery_phase1b_scenarios` 19, `search_golden_scenarios` 229, `onboarding_v2_scenarios` 13, `catalog_assertions` 23).
