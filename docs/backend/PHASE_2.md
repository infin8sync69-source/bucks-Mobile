# Backend Phase 2: vehicles, owner pricing, offers, Send/freight, fleet

Branch `claude/backend-phases-81f119`. Written 2026-12-02. **Applied to the live project** (`lboxctryrktwdsvywfqp`) on 2026-12-02 with the owner's go-ahead; what was checked before and after is in [APPLIED_2026-12-02.md](APPLIED_2026-12-02.md).
Spec: `docs/design/GLASS_REDESIGN_HANDOFF.md` §1.6, §6, §6d. One migration: `supabase/migrations/fleet_phase2.sql` (after `discovery_phase1b.sql`).

**Note on process:** the handoff (§6) asks for a written schema and RPC design approved by the owner *before* any Phase 2 migration. This
file is that design, written together with a tested migration; it has not been approved yet. Nothing changes on the live project until it is.

## What is verified and what is not

| Item | Status |
|---|---|
| Whole stack applies on fresh PostgreSQL 16 + PostGIS; every suite passes | Database CI (run at the end of this file) |
| New suite | `supabase/tests/fleet_phase2_scenarios.sql`, 48 ok: kinds, uses, areas, prices (day, night, minimum, empty return, per hour/day), offers and best match, capacity and area filters, pick, decline, timeout, accept with a driver, adult-only drivers, start, complete with waiting and tolls, ratings, fleet reads, `request_ride` unchanged |
| Storage bucket `booking-photos` and its policies | Created in the migration, **not exercised** (CI has no real storage API) |
| pg_cron job `bucks-expire-bookings` | Scheduled only where pg_cron exists; **not run in CI**. Every booking function also expires lazily, so it works without it |
| Apps, push for the new notice kinds, speed on real data | **Not verified** |

## Design in one paragraph

Today's instant rides and deliveries (`request_ride`, `tasks`, the driver ring, platform fares) are **unchanged**. Phase 2 adds a second
flow beside them, **bookings with offers**: a customer describes a job; every eligible owner's own rate card prices it; the customer picks an
offer or the best match; the owner accepts with one of the vehicle's drivers; the driver completes it. **No escrow, no Bucks Protect**: the
customer pays the owner directly and Bucks holds nothing. **Vehicle checks are exactly today's**: only an `ACTIVE` vehicle (staff-checked
documents) gets offers or jobs; changing kind, plate or documents sends it back to `PENDING`; only adults add vehicles or drive.

## Schema

| Object | What |
|---|---|
| `vehicles.kind` | now `BIKE, AUTO, CAB, CARGO_BIKE, MINI_TRUCK, PICKUP, TRUCK, TRAILER, TRACTOR, TOW_TRUCK, CRANE` (crane / JCB)`, AMBULANCE, BUS, SUV_VAN, OTHER` (`vehicle_kinds()`); `service_rules.vehicle_kind` takes the same list |
| `vehicles.uses text[]` | `PEOPLE, GOODS, RENT, EQUIPMENT`; filled from the kind when empty (bike → goods, auto/cab → people, tractor/crane → equipment …); existing rows filled once |
| `vehicles.seats`, `capacity_kg`, `body` | optional; used to filter offers |
| `vehicle_areas` | centre + radius (0.5–2,000 km), scope `CITY` (pick-up and drop inside) \| `INTERCITY` (pick-up inside, drop in the same country) \| `CROSS_BORDER` (pick-up inside, drop in a listed country), `countries`, time zone, active; ≤ 20 per vehicle |
| `vehicle_rates` | per vehicle × use × (area or default): `currency` (default INR), `base`, `per_km`, `per_hour`, `per_day`, `min_fare`, `wait_per_min`, `night_pct`, `empty_return_pct`, `tolls_to_customer`, active. Amounts are `numeric(12,2)` in the currency's main unit |
| `bookings` | the job, its offer and its state: `OPEN → OFFERED → BOOKED → IN_PROGRESS → COMPLETED`, or `CANCELLED` / `EXPIRED` |
| `profile_votes.booking_id` | each side rates the other once after a completed booking (person trust, Phase 1b) |
| bucket `booking-photos` | private, images ≤ 10 MB; owner folder `<profile id>/…`; readable by the customer and the picked vehicle's team |

### How a price is computed (`rate_price`)
- People and goods: `base + per_km × km`, plus empty return `per_km × km × empty_return_pct %`, then `× (1 + night_pct %)` between 22:00 and 06:00 in the area's time zone (settings `booking_night_from/to`), then at least `min_fare`.
- Rent out and equipment hire: `base + per_day × whole days` (24 h or more, when there is a day rate) or `per_hour × hours`, at least `min_fare`.
- At completion: `final_price = price + wait_per_min × minutes waited + tolls` (tolls only when the rate says they are the customer's).
- `parts` (jsonb) carries the pieces for the app: `base, distance, empty_return, night, time, min_fare_applied, wait_per_min, tolls` (`CUSTOMER` \| `INCLUDED`).

### Best match
The offer list is ordered: offers in the booking's currency first, then lowest price, then the owner's trust (Wilson lower bound of their
person ↑/↓), then the nearest area centre. `best` marks the first. Offers in another currency are listed but never "best".

## Functions the apps call

All need a signed-in user.

### Owner: vehicle, areas, prices
| Function | Parameters | Returns |
|---|---|---|
| `vehicle_kinds` | — | `text[]` |
| `set_vehicle_profile` (owner) | `p_vehicle uuid, p_uses text[] = null, p_seats int = null, p_capacity_kg int = null, p_body text = null` | `vehicles` row |
| `set_vehicle_area` (owner/admin) | `p_vehicle uuid, p_lat, p_lng, p_radius_m int, p_scope text = 'CITY', p_label text = '', p_countries text[] = '{IN}', p_tz text = 'Asia/Kolkata', p_active boolean = true, p_id uuid = null` (null inserts) | area id |
| `delete_vehicle_area` | `p_area uuid` | void |
| `set_vehicle_rate` (owner/admin) | `p_vehicle uuid, p_rate jsonb` = `{use, area_id?, currency?, base, per_km, per_hour, per_day, min_fare, wait_per_min, night_pct, empty_return_pct, tolls_to_customer, active}`; same vehicle+area+use replaces | rate id |
| `delete_vehicle_rate` | `p_rate uuid` | void |
| `preview_rate` | `p_rate uuid, p_km numeric = 10, p_hours numeric = 1, p_at timestamptz = now()` | `currency, price, parts` |

Areas and rates are also readable directly (`select` on `vehicle_areas`, `vehicle_rates`) by the vehicle's members only.

### Customer: bookings and offers
| Function | Parameters | Returns |
|---|---|---|
| `create_booking` | `p jsonb` = `{use, kinds[], pickup: {lat, lng, label, country}, drop: {lat, lng, label, country}, km, hours, scheduled_at, passengers, goods: {size S\|M\|L\|XL, weight_kg, description}, photos[] (own uploads in booking-photos, ≤ 6), loading_help, helpers (0–10), notes, currency}` | `bookings` row (`OPEN`) |
| `booking_offers` | `p_booking uuid, lim int = 30` | `vehicle_id, kind, model, seats, capacity_kg, owner_id, owner_name, owner_trust_up, owner_trust_down, area_label, scope, currency, price, parts, distance_m, best, rate_id` |
| `choose_offer` | `p_booking uuid, p_vehicle uuid = null` (null = best match) | `bookings` row (`OFFERED`; the owner has `booking_respond_minutes` = 15) |
| `cancel_booking` | `p_booking uuid` | `bookings` row |
| `my_bookings` | `lim int = 30` | `bookings` rows |
| `contact_for_booking` | `p_booking uuid` | the other side's phone while `BOOKED` / `IN_PROGRESS`, else null |
| `rate_booking` | `p_booking uuid, p_vote int (±1), p_comment text = '', p_reason text = null` (needed for ↓) | void; once per side |

Limits: ≤ 3 open bookings per customer (`booking_open_max`), scheduled ≤ 30 days ahead (`booking_ahead_days`), road km trusted between 1× and 4× the straight line, ≤ 5,000 km; hours ≤ 90 days. Under-18s need guardian consent to book (same gate as orders and rides).

### Owner, admin, driver: the job
| Function | Parameters | Returns |
|---|---|---|
| `vehicle_bookings` | `lim int = 50` | bookings for my vehicles (waiting ones first): `id, vehicle_id, plate, status, use, customer_name, pickup_label, drop_label, km, hours, scheduled_at, passengers, goods, photos, loading_help, helpers, notes, currency, price, final_price, respond_by, driver_id, created_at` |
| `respond_booking` (owner/admin) | `p_booking uuid, p_accept boolean, p_driver uuid = null` (the caller when null; must be a member of the vehicle and an adult) | `bookings` row (`BOOKED`, or `OPEN` again on decline) |
| `start_booking` (driver) | `p_booking uuid` | `bookings` row (`IN_PROGRESS`) |
| `complete_booking` (driver) | `p_booking uuid, p_wait_min int = 0 (≤ 600), p_tolls numeric = 0` | `bookings` row (`COMPLETED`, `final_price`) |
| `cancel_booking` (owner/admin, when `BOOKED`) | `p_booking uuid` | the booking reopens for other offers; this vehicle is not offered again |

### Fleet dashboard (vehicles I own)
| Function | Parameters | Returns |
|---|---|---|
| `fleet_vehicles` | — | `id, kind, model, plate, status, uses, seats, capacity_kg, areas, rates, online, drivers, jobs_30d, earned_30d jsonb` (`{"INR": 1090.00}`) |
| `fleet_drivers` | — | `profile_id, name, vehicle_id, plate, role, online, jobs_30d, earned_30d jsonb` |
| `fleet_jobs` | `p_from = now() − 30 days, p_to = now(), lim = 100` | `source (TASK \| BOOKING), id, vehicle_id, plate, driver_id, driver_name, status, km, amount, currency, at` |
| `fleet_payouts` | `p_from = start of month, p_to = now()` | per vehicle × driver × currency: `jobs, gross` |

"Payouts" are the owner's statement of what each vehicle and driver collected (rides and deliveries: `tasks.fare` in rupees; bookings:
`final_price`). Bucks pays nothing out because it holds nothing.

New in-app notice kinds: `BOOKING_OFFER`, `BOOKING_DECLINED`, `BOOKING_CONFIRMED`, `BOOKING_COMPLETED`, `BOOKING_CANCELLED` (route `booking/<id>`).

## Risks and open questions

1. **Instant rides still use platform fares.** Owner pricing applies to bookings only. Moving the instant ride (ring the nearest driver)
   to owner prices would change the live dispatch; not done. The apps can offer AUTO/CAB rides through bookings (use `PEOPLE`) when the
   owner wants offers for rides too.
2. **Offers are computed, not negotiated.** An owner's offer is their rate card; there is no counter-offer or bidding. Add later if wanted.
3. **The owner must answer in 15 minutes**, or the booking reopens and that vehicle is skipped for it. Without pg_cron, the reopen happens
   at the next booking call, not exactly on time.
4. **Area coverage for INTERCITY and CROSS_BORDER trusts the country codes the app sends** for pick-up and drop (no reverse geocoding in SQL).
5. **Night hours use the area's time zone**; the owner must set it for areas outside India (default `Asia/Kolkata`).
6. **Currency**: every rate and booking has one (default INR). There is no conversion; offers in another currency are never "best".
   The global phase adds the country switch and formats.
7. **Booking photos**: the read policy is new and untested against real Supabase Storage.
8. **Vehicle checks are unchanged**, which means a truck, crane or ambulance goes through the same staff document check as a cab (RC,
   insurance, permit). Kind-specific documents (e.g. a heavy-vehicle licence) are not required by the database; staff must check them.
9. **The vehicle kind constraint now calls `vehicle_kinds()`**; adding a kind later means changing that function.
10. `notify` (push) was not changed: the new notices reach the bell, not the phone.

## CI

Database CI, workflow_dispatch on this branch: https://github.com/infin8sync69-source/bucks-Mobile/actions/runs/46837657367, conclusion **success**: `fleet_phase2_scenarios` 48 ok, `catalog_assertions` 23 ok, every other suite 0 fail.
