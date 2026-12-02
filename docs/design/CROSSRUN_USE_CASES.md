# Cross-run: logic against real-life use cases

2026-12-01. Each scenario walks the redesigned flow (canvas boards, spec v1.1) against the code in this repo.
Verdicts: **Works** (design + code support it today), **Gap** (missing piece, no conflict), **Conflict** (design or positioning says one thing, code enforces another).
Code facts were checked by grep or by reading the function; nothing was run against the live database.

## Facts the scenarios rely on

| Fact | Evidence |
|---|---|
| Sign-in shows a fixed "+91" country code | `ios/Sources/BucksUI/Screens/Auth/LoginScreen.swift:21` (Android not checked) |
| Item prices are integers in rupees; no currency column | `supabase/schema.sql:154` `price int -- rupees` |
| Shipping is India-only; addresses need an Indian mobile `^[6-9][0-9]{9}$` and 6-digit PIN | `ecommerce.sql` (`ships_india`, `addresses`) |
| A person's country and language are stored | `onboarding_v2.sql` `profiles.country`, `set_my_locale` |
| Going live needs 7 in-person QR recommendations, from accounts ≥ 14 days old, living ≤ 3 km away | `try_go_live`, `recommend`, settings in `services.sql` / `schema.sql` (the pilot may use a lower setting) |
| Search: within 50 km, or shops that ship India-wide | `search_listings` |
| Ride fares are platform-set; vehicle kinds are BIKE/AUTO/CAB only | `dispatch_cfg('fare_*')`, `vehicle_kind` check |
| Product and service ratings need no purchase | `rate_product` |
| Property (ASSET) stores mode, one price and a price unit only | `listings_asset_details` check |

## Scenarios

| # | Person and goal | Walk-through | Verdict |
|---|---|---|---|
| 1 | **Priya, new in Bengaluru**, first open | Sign up (+91 fine) → Home → Feed empty → sync suggestions (`suggest_people` by distance; `suggest_listings` must be wired up) | **Works in design.** Data gap: in the pilot, real pages are in Pune and real people in Kodagu, so "near you" suggestions are empty for most |
| 2 | **Rahul books a bike ride**, Bengaluru | Search place → Book a ride → match → driver on the way → SOS → pay → rate | **Works**, but the boards say "from ₹48" and "Book best offer", which imply owner offers. Phase 1 fares are fixed: show the exact fare and "Book bike" |
| 3 | **Anna in Lisbon** signs up | Login shows +91 only | **Conflict, critical.** A global app can't sign up non-Indian numbers. Also needs a country picker, currency and address formats |
| 4 | **Arjun's tiffin, Ponnampet**, goes live | Create business → documents → 7 neighbours scan the QR → live | **Works** locally (the pilot setting may be lower than 7) |
| 5 | **Remote developer**, works worldwide, wants a Skill page | Add skills → page stays PENDING until 7 people living within 3 km scan in person | **Conflict.** Remote and online professionals can't collect local in-person recommendations. Also no "works remotely" field (not found in the schema) |
| 6 | **Buyer in Dubai** orders from a Pune shop that ships | Search (50 km or India-wide) → checkout SHIP → address | **Conflict, critical.** "Anywhere · shipped" can't work: PIN and phone formats are India-only, prices are rupees only |
| 7 | **Competitor down-votes** a shop's products | `rate_product` needs no purchase, ≤ 30 votes an hour | **Gap, high.** Unverified ↓ shows publicly. Weight or mark verified-buyer votes; hide % until about 5 votes (trust doc Phase) |
| 8 | **Truck owner** lists a mini truck with own prices | Add a vehicle → pricing | **Expected gap (Phase 2):** `vehicle_kind` only allows BIKE/AUTO/CAB; fares are platform-set |
| 9 | **Property agent** lists 12 flats for rent | List a space × 12 → each needs 7 local QR recommendations to go live | **Conflict.** Go-live is designed for shops, not individual properties. Also deposit, notice period, lease term and "listed by agent" are not stored (only one price + unit) |
| 10 | **Shafeeq syncs with a shop** and sees its posts | Sync (instant) → store posts in Feed → push on new post | **Works** (`listing_syncs`, `can_see_post`, `push_posts`) |
| 11 | **Meera, 16**, uses Explore | Sees "X and N others recommended" | **Check needed.** Make sure under-18 votes are never shown as social proof and no under-18 is personalised (DISCOVERY rule). Not verified in `explore` |
| 12 | **Stranger sends Meera a sync request** | Request → `who_can_sync` decides who can ask → accept | **Works.** Auto-accept (owner decision) is Phase 1b, B4, and must stay off for under-18s |
| 13 | **Driver in Lisbon** wants to drive | Sign up (+91) → vehicle kinds | **Conflict** (same as 3), plus Phase 2 vehicle kinds |
| 14 | **Shopper recommends a product in Feed**, then checks You › Recommendations | ↑ shows on their public profile | **Design check:** show only ↑ (what I recommend) on a person's profile, never their ↓ |
| 15 | **Business owner looks for a delivery rider** | Jobs tab on the business page → Jobs near me (15 km) | **Works locally.** Remote jobs (owner decision) have no "remote" flag: jobs are location-bound (`jobs_near`) |

## What this means

**Critical, blocks the global positioning (backend + both apps):**
- **C1.** Country-aware sign-in: country picker, international phone numbers, Firebase phone auth per country.
- **C2.** Money: a currency per listing or price, with formatting from the country (today: integer rupees).
- **C3.** Addresses and shipping: international formats and a "ships to" scope beyond India.

**High:**
- **H1.** Go-live rules per kind: remote skills, online-only shops and property listings need a path that isn't "7 neighbours in person" (for example ID + documents + first verified jobs).
- **H2.** Rating integrity: mark verified-purchase or completed-job votes; hide % below a minimum count; rate-limit post votes.
- **H3.** Property details: deposit, notice period, lease term, listed-by (owner or agent), area unit.
- **H4.** Under-18 rules on social proof, auto-accept and personalisation.
- **H5.** Phase 1 ride copy: show the exact platform fare, not "from".

**Medium:** a "works remotely" field for skills and jobs; wire up `suggest_listings`; pilot data density (real pages and people are far apart).

## Owner decisions (2026-12-01)

| Item | Decision | Follow-up |
|---|---|---|
| C1–C3 global sign-in, currency, addresses | **India first, global next.** The redesign ships in India; global is the next backend project | Copy stays global in tone, but no screen may promise international sign-up, payment or shipping yet |
| H1 go-live | **At launch, pages go live without in-person recommendations or verification** | Needs a settings change (`min_recommendations`) and a change to `listing_compliant` gating. **Not applied.** Open question: does this include drivers and vehicles (licence, registration, insurance), which are safety documents? |
| H2 ratings | **Keep as is:** anyone signed in can ↑/↓ any product or service | Accepted risk: unverified ↓ shows publicly |
| H3 property | **Add "Listed by owner or agent" only** | Can live in ASSET `details` (the check constrains only mode, price and price_unit), so no migration; app work only. Deposit, notice and term are out |
| H4 under-18 | Not decided | Keep current rules |
| H5 ride copy | Fix in Phase 1a | Exact platform fare, "Book bike" |

Phase 1a (the restyle) is not blocked by any of these. They decide whether Bucks can actually be used outside India, and by remote professionals and property agents.
