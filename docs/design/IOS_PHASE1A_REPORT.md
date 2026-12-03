# iOS Phase 1a: parity report

Branch `claude/ios-glass-phase1-a6726c`. It is built on `feat/play-social-v1` and includes spec v1.2 (merged in at 527aa20). Board names refer to the design canvas. This file says what each screen matches, what it deliberately does differently, and what has been checked.

## How it was checked, and what was not

| Check | Status |
|---|---|
| Compiles (ios-ci, package + app jobs) | **Passed at 3d7e067 (slice 10, run 46682345686). Not run on slices 11–14** (the merge of spec v1.2, the switch, sign-up suggestions, spec v1.2 items, the dark-mode fix): they are committed but not pushed. |
| Unit tests | Added for the glass switch rollout, the profile tab rule (`ProfileTabs`), search group order (`SearchMatch`) and the accent default. Run only by CI; the glass switch and accent tests (slice 11) have not run yet. |
| Board comparison | Done by reading each board's HTML and the Swift code. Nothing was rendered or screenshotted. |
| Dark mode | **Code review only.** It found and fixed one real bug: fixed ink fills were invisible on the dark surface (slice 14). No dark screenshots exist yet; `screenshots.yml` should produce them. |
| Largest text size | **Code review only.** There is no simulator on this machine (Linux, no Xcode). Text rows have no fixed heights, labels wrap to two lines, tab strips and chip rows scroll sideways. Needs a run at AX5 on a simulator. |
| Server calls | Every call is one that already exists. No `supabase/` change. `suggest_listings` (it already existed) is now called by the app. |

## Release switch (spec §6c)

- **`GlassSwitch`** (BucksCore):
  - The `settings` row `glass_ui_ios` is a rollout percentage from 0 to 100. With no row it is 0, so the switch is **off**.
  - Each account has a stable bucket from 0 to 99. The account sees glass when its bucket is below the percentage. Raising the percentage never removes anyone.
  - The answer is cached and takes effect at the **next launch**.
- **`BucksUILegacy`**: the complete pre-redesign UI (BucksUI at 7d9d659). The app chooses which root to show at launch. Delete it after one release.
- **Turning it on for a staged rollout** is a data change only: `insert into settings values ('glass_ui_ios', 10) on conflict (key) do update set value = excluded.value;`. That is a live-database write, so the owner approves it.
- **Known gap:** the theme picker's Graphite entry is labelled "Glass" in the old UI too.

## Per screen

| Screen (board) | Matches | Deliberately different |
|---|---|---|
| Tab bar | Floating Regular glass bar with 5 outline tabs. The last tab is "You". The accent shows on the selected tab only. | — |
| Home (Main) | Full-bleed map; clear-glass map buttons; You and Inbox buttons; thick "Where to?" sheet; Go online / drivers-nearby line; Online + earnings capsule while on duty. | No "Now" chip and no cart on Home. More than two blurred surfaces, because the board itself needs them. |
| Search (Search) | Back capsule with an ink-ringed field. Once something is typed, card rows: Products and services, Businesses, Professionals, Drivers, Spaces, People, Places. Groups are ordered by best text match. | Places come from the app's map place search (`MapServices`), not a `search_places` RPC (iOS has none). Product cards show no price, because the search returns only the page's cheapest price (`min_price`). They also show no item %, which would need one call per page. Business cards have no Sync button. People keep their existing cards with Sync/Message. |
| Services (Services) | Large title; six filled tiles in two rows of three (two across at accessibility sizes); one panel per tile with today's data. | Ride: auto and cab only, because bikes carry goods. Send: small parcels by bike only. Shop: "Anywhere · shipped" is a note plus "See all shops", not a filter. |
| Spaces browse (Spaces) | Rent / Lease / Buy segmented control; type chips; photo cards with price, title, "Listed by owner/agent", area and distance; empty, error and location-off states. | No Budget or Size filters. |
| Space page (SpaceListing) | Universal profile; price line; "Listed by …"; safety note; Enquire. | No "Book a visit", because there is no visit request on the server. |
| List a space (ListSpace) | "List a space" title; Rent/Lease/Sell; **Listed by Owner/Agent** (`details.listed_by`); Save on a pinned glass bar. | — |
| Universal profile (ProfileSystem, YouProfile, BusinessProfile, SkillProfile) | One component for You, other people, businesses and skill pages. Cover; photo (round for people and skills, square for businesses); name and one line; "% recommend" with ↑ n / ↓ n on pages; stats; Sync · Message · Share + one type action; tabs Feed · About · Media · [Products · Services · Jobs / Services] · Recommendations, with empty type tabs hidden. ↑/↓ on every product and service (`rate_product`). Media includes files. | No person "% recommend" (B5). Other people's synced count is not shown, because it isn't readable. Someone else's Recommendations tab shows their public page reviews only; in-person recommendations are private to the giver. A one-tap item vote sends no comment, so changing a vote clears that vote's earlier comment (server upsert). |
| You | Settings and Bucks Pro menu buttons on glass; My pages + New; Create a post; Feed · About · Media (with chat files) · Recommendations. | The side menu remains the Bucks Pro menu. |
| Feed (Feed, FeedEmpty) | Large title with New post; Moments row; posts with ↑/↓. The empty Feed shows "Your Feed fills up as you sync", people (`suggest_people`) and pages near you (`suggest_listings`) with Sync, and "See what's popular near you". | **No filter chips and no synced-only feed**: those are Phase 1b (B1, B2), not faked on the phone. The subtitle "From people and pages you sync with" is not shown, because it isn't true until B1. |
| After sign-up | One skippable screen of sync suggestions (Skip / Done), shown once after the profile is created and the legal steps. | Rows can't be opened from this screen (no navigation yet); only Sync works. |
| Explore (Explore) | Kind chips All · Videos · Images · Files · Places · Products; "X and N others recommended"; most-recommended order (the server's own). Cold start: posts no sync recommended appear under "Popular near you". | **No Nearby tab** (B3) and no sort menu (B2). Chips wrap instead of scrolling. |
| Book a ride (Ride) | Map; glass top row with route and trip safety; thick sheet; **one exact platform fare** per vehicle; "Book auto" / "Book cab". | No bike row (goods only). Outline icons instead of photos. No Add a stop, swap, cash row or best offer. |
| Driver on the way / In ride (Trip) | Glass layouts; Share trip, SOS, Cancel. | The PIN pill is neutral, not green. |
| Ride request (Driver) | Countdown ring, fare, route, Decline, and Accept in the accent colour. | — |
| Inbox (Inbox) | "Inbox" with a Messages / Alerts segmented control. | — |
| Theme (Theme) | Live preview; Glass first; System / Light / Dark. | — |
| Screen states (States) | One `StateView` for empty, offline and location-off states; skeletons while loading. | — |
| Not restyled to a board | Destination, Confirm pickup, Searching, Pay, Rate and post detail use only the shared components and tokens. | — |

## Spec v1.2 items

- **No Bucks Protect:** the protection badge is removed; no screen promises held payments.
- **Ride copy (H5):** one exact fare and "Book auto/cab"; no "from ₹" and no "best offer".
- **Under-18 rules: on the server, not faked on the phone.** Every social-proof number the app shows is computed by the server. These are the places, and the server function each one must change:
  - Explore "X and N others recommended": `explore()` (`recommenders`, `recommender_name`).
  - Page "% recommend" and ↑/↓ counts: `listings.trust_up/down` and the reviews behind `rate_listing`.
  - Item ↑/↓ counts: `product_ratings_summary`.
  - Post ↑/↓: `post_votes` totals in `feed()` and `posts_by`.
  - "N you sync with recommend" in page suggestions: `suggest_listings.synced_recommenders`.
  - "N mutual syncs": `suggest_people`.

  The app has no personalised ranking, no sync auto-accept setting and no Explore Nearby, so nothing on the phone breaks the rule. When the backend excludes under-18 votes, the app needs no change.

## Follow-ups

- Run ios-ci on slices 11–14, then `screenshots.yml` for light/dark screenshots and a simulator pass at the largest text size.
- Copy still describes the old go-live gate ("goes live once 7 people nearby recommend it" in the listing placeholder, and the Studio notes about documents). Go-live has been open since 2026-12-01.
- Translations of the changed strings (§6c) are not done.

# Phase 1b, Phase 2 and global (iOS), behind switches

The backend for these is on `claude/backend-phases-81f119` and is **not live**. Every new call sits behind its own server switch in `Features` (BucksCore). The switches are separate from the glass switch and **off by default**. A `settings` row `ios_<name>` with value 1 turns one on. When a switch is off, or the new call fails, today's call answers (`Features.fallback`). A "function not found" answer also turns the switch off for the session.

| Switch (`settings` key) | Screens | Fallback when off or failing |
|---|---|---|
| `ios_feed_v2` | Feed: synced only (B1); chips Newest / Most recommended and Videos / Images / Files, sorted and filtered by the server (B2); empty state for a filter. | Today's `feed()`, no chips. |
| `ios_explore_v2` | Explore: Nearby tab (B3, posts near you not from your syncs). Cold start adds POPULAR posts and "Popular near you · not from your syncs" pages (`popular_pages_near`). | Today's `explore()`; no Nearby tab. |
| `ios_search_v2` | Search: "Open now" chip (D4); "Ships to you" group always after local results (D3); card reasons such as "2 people you sync with recommend" or "Open now" (D1). | `search_listings`. |
| `ios_sync_v2` | Privacy: "Accept sync requests automatically" and "Personalised order", both locked off when `can_change` is false (under-18). Pages that approve by hand show "Requested" (tap to withdraw). Owners get a Sync requests card (Automatic / By hand, Accept / Decline). | Today's direct `listing_syncs` insert; no settings. |
| `ios_person_trust` | "N% recommend" on a person's profile and on You, **only when `shown`** is true. | Nothing shown. |
| `ios_bookings` | Send any size, Book a vehicle by offer, Rent a vehicle, Hire equipment (form) → Offers (Best / Cheapest / Recommended, price parts, best-match badge) → booking (status, owner's number once booked, cancel, ↑/↓ when done) → My bookings. Entry points in the Services Ride and Send panels. | Entry points hidden; today's rides and parcels unchanged. |
| `ios_fleet` | Every vehicle kind in Add a vehicle; Prices and areas per vehicle (uses, areas around my location, a rate card per use with a worked example); Vehicle jobs (accept and drive, decline, start, complete with waiting and tolls); Fleet dashboard (vehicles, drivers, month statement per currency); menu entries. | Today's three kinds; entries hidden. |
| `ios_global` | A page's currency, from the countries that are on (only INR today). | Nothing shown. |

**Verified:**
- CI on each pushed slice. The final run is recorded in the hand-over note.
- Unit tests for every new row decoder, money per currency, switches off by default, and the fallback, including the missing-function case.

**Not verified:**
- Any call against a real database. The functions aren't live.
- Rendering, screenshots and dark mode of the new screens.
- Booking photos (not built). Push for the new notice kinds (none on the server).

**Deliberate differences and gaps:**
- **Offers board:** its line "Payment is held by Bucks until delivery is confirmed" contradicts spec v1.2 (no escrow). The app says the customer pays the owner directly.
- **No "Fastest" sort:** offers carry no pick-up time.
- **Booking form:**
  - Countries are always IN. Global is off, and only India is on.
  - Road km is estimated as 1.3× the straight line; the server accepts 1× to 4×.
  - No photo upload yet (`booking-photos`).
- **A one-tap ↓ on a booking** sends the reason OTHER; the server requires a reason for ↓.
- **Rate cards:**
  - Only one default rate per use is edited. Per-area rates, and areas other than "around my location" (a map pick, cross-border country lists), are not built.
  - Amounts assume INR.
- **Global:**
  - Prices across the app still format as ₹ through the old helpers. Before another country is switched on, the catalogue, cart and order screens must move to `Money`.
  - International address forms (`address_format`) and the multi-country sign-in picker are not built. Only India exists, as GLOBAL.md says.
- **Under-18:** the server enforces the rules (votes not counted, no auto-accept, no personalisation, hidden from strangers). The app only reflects `can_change` and `shown`.

# 1.1.1: owner feedback on 1.1.0 (build 13) and a board-by-board parity pass

Tested by the owner with `glass_ui_ios=100` and every `ios_*` switch on. The boards were read from the design canvas (`project/*.dc.html`). The vehicle renders came from its asset store and were added to `App/Assets.xcassets` (`ride_bike`, `ride_auto`, `ride_cab`), with the white background cut away so they also work in dark mode.

| Board | Matches now | Differences left | Fixed in 1.1.1 |
|---|---|---|---|
| **You** (Bucks Pro hub, the board the owner liked) | Opened from my avatar at the top left of the You tab: dark Bucks Pro ID card with Show QR; My listings / Orders / Payment QR tiles; my pages with online switches; Add a vehicle, Add your skills, Create a business profile, List a space, Jobs and applications, Invites (count), Recommend a local; Contacts, Synced people, Activity, Trip safety, Help. | The card's second line shows the ID's validity ("Valid till …"), not "Bucks Pro · Verified": there is no "verified" flag on a person. | Yes: hub added (`AccountHubScreen`); "Contacts" moved off the profile into the hub. |
| **YouProfile / Business / Skill** (universal profile) | Cover, photo, name and line, stats, actions, tabs Feed · About · Media · [type] · Recommendations, ↑/↓ on pages and items. | No person % until `person_trust.shown`. | Post media now full width on the profile Feed. |
| **Services · Ride** | Drivers-nearby line with a status dot; Where to?; **Bike, Auto, Cab always**, each with its studio photo, the nearest driver's minutes or "No drivers nearby right now", and the fare. | Fare shows the **rate** ("₹20 + ₹12/km", from `settings` `fare_base` / `fare_<kind>_per_km`, as `request_ride` prices), not "from ₹48": the board's numbers can't be derived without inventing a trip length. Bike opens Send (parcels): `request_ride` refuses bike rides ("bikes carry goods only"). | Yes. |
| **Services · Send** | "Send anything, any size": Envelope (bike, now) / Boxes / Furniture / Full load (owners' offers, `create_booking` with the size). | No "Another country" (only India is on); no separate pick-up/drop row on the panel (the form asks). | Yes (sizes). |
| **Services · Shop / Skills / Jobs / Spaces** | Nearby/Anywhere; skill chips + Offer your own skills; Spaces Rent/Lease/Buy + types. | Jobs: no Nearby/Remote/Part/Full chips (no "remote" field on jobs); Shop Anywhere lists no shipped sellers inline (Search's Ships section does). | — |
| **Book a ride** | Studio photos per row, minutes away, drop time, exact fare. | No Bike row (server refuses bike rides), no Add a stop / swap / cash row, no "Book best offer" (instant rides are platform-priced). | Photos. |
| **Driver on the way** (Trip) | Ink status banner, plate + studio photo of the vehicle kind, PIN, driver with call and message, route, Share trip, Cancel ride, SOS. | PIN chip neutral, not green; driver shows "% recommend", not stars (no stars rule). | Photo. |
| **Home** | Avatar and Inbox on glass, clear-glass map controls, thick sheet with Where to?, Go online / drivers nearby, Search a place; expanded: **saved places and recent destinations**. | No "Now" chip (no scheduled rides). Recents are kept on the phone only. | Yes (saved + recent rows). |
| **Search** | Grouped cards by best match; product cards with the **item's own price** (`matched_price`); business cards with **Sync**; People; Places; Ships to you; Open now. | Product cards show no item "% recommend" (one `product_ratings_summary` call per page). | Yes (price, Sync). |
| **Feed** | Large title, New post, chips (feed_v2), Moments row with an **ink ring** (grey when seen), posts as **white cards** with full-width media, ↑/↓, comments, share. | No Save (bookmark) action on posts (no saved-posts table); no place chip over the photo. | Yes (cards, ring, media). |
| **Explore** | Kinds on **one scrolling row**, "X and N others recommended", **Most recommended / Newest** sort answered by `explore_v2`, Nearby, Popular near you. | No Sync button on each Explore card. | Yes (sort, chips row). |
| **Inbox** | Messages · n / Alerts · n segmented control, threads and alerts. | — | — |

**Verified:** iOS CI (package and app). The run for the last commit is listed in the hand-over note.

**Not verified:** nothing was rendered on a phone or simulator from this machine, so there are no screenshots. Visual spacing against the boards was checked by reading the code only.
