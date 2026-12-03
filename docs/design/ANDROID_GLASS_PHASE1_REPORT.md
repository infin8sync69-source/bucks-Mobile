# Android glass redesign, Phase 1: what was built and what is verified

Branch `claude/android-glass-phase1-07f6fb`. Spec: `docs/design/GLASS_REDESIGN_HANDOFF.md` (owner's checkout). Boards read from the
design canvas on 2026-12-01.

**Compile status:** verified only by Android CI (no JDK or Android SDK on the build machine). Slices 1–11 passed android-ci
(run 46683020210). Slice 12 failed on one missing import (run 46800231893), fixed in slice 13; slices 12–14 pass android-ci at
d81b8d0 (run 46835500220). Nothing has been run on a phone: every "matches the board" below means "written to match", checked by reading the code,
not by a screenshot.

## Glass UI switch (spec §6c, slice 12)

| Item | Status |
|---|---|
| Remote switch | `settings` row `glass_ui_android` = rollout percent 0–100; **no row = off**. A person is in when a stable bucket of their profile id (0–99) is below the percent; raising it only adds people. Read after sign-in, cached, applied at the **next app start** (a fresh install starts with the old UI and switches on its second start if in the rollout). |
| Preview | Test builds (sideloaded) have "New design on this phone" in Settings › App versions; Play builds follow the server only. |
| Old UI when off | Theme (chosen theme's full scheme, old type and corners, Purple for anyone who never picked one), old tab bar and rail, buttons, sheet, chip, list row, trust badge, 20 dp gutter, plain back arrow and plain surfaces, old profile cover colours; and the pre-redesign Home, Services, Account/You, Explore, Feed, Inbox, listing page, person profile, Theme screen, ride and driver screens (`*Legacy.kt`, copied from 7d9d659). |
| Stays in both | Copy and product decisions: driver wording, ↑/↓ only, per-item votes, no stars or hearts. New screens (Spaces, search cards, sync suggestions) are only reachable from the glass UI. |
| Not covered | The search field style on the older Search screens and `GlassLargeTitle` on screens without a legacy copy still render the glass look when off (small). |

## Shared

| Item | Status |
|---|---|
| Glass default theme (GRAPHITE shown as "Glass", first in the picker) | Written. New installs and anyone who never picked a theme get Glass; a saved choice is kept. |
| Theme colour only on selected tab, commit button, my map pin | Written: the app draws with the Glass scheme for every theme; `LocalAccent` feeds only `PrimaryButton`, the tab bar, `MeColor`, the driver Accept button and the theme preview. |
| Tokens (type 32/22/17/15/13/11, corners 12/20/28/pill, edge 16) | Written in `Theme.kt`. Global type sizes changed slightly (14→15, 12→13): layouts not checked on screen. |
| Glass tiers + blur | Solid 92% fallback with 1 px top highlight on every phone. Haze blur is coded but OFF (`BLUR_OVER_MAP = false`) until a phone test (`ANDROID_GLASS_SPIKE.md`). |
| Ten components | Written (`GlassComponents.kt`, restyled `Components.kt`). DropdownField and MoneyInput are not used by any Phase 1 screen yet (their boards are Phase 2). |
| Glossary | English strings say driver(s), never rider(s). Other languages unchanged. |
| Recommend = ↑ / ↓ only (slices 7–8) | Arrows everywhere: posts (my vote on a filled pill, announced as selected), page recommendations line and Reviews tab (`VoteMini`, `RecommendLine`), product and service rows. No big Recommend buttons, no thumbs. Star icons swapped (saved places → bookmark, pro level → signal bars, main CV → check); heart icons swapped (close friends → people, NGO / volunteer → handshake); English "likes" → "votes". |
| "You" tab label | English only; other languages still say Profile in their language. |

## Spec v1.2 items (slices 13–14)

| Item | Status |
|---|---|
| After-sign-up sync suggestions | Once, after About you (adults) or Guardian (under-18s), glass UI and cloud builds only: people (`suggest_people`) and pages (`suggest_listings`) with Sync, Skip and Done. Under-18s see pages only. |
| Spaces "Listed by" | ASSET editor: Owner / Agent chips saved as `details.listed_by` (no migration); "By owner" / "By agent" on space cards and the listing page. |
| Ride fare copy | Choose ride shows one exact fare per kind from settings `fare_base` + `fare_<kind>_per_km` × km (to 0.1), as `request_ride` prices it; no range, no "from", no "best offer"; button "Book bike / auto / cab"; note "pay the driver directly". |
| No Bucks Protect | No protection or held-payment copy existed in the strings; the `VerifiedBadge` "protected" style is removed. |
| Under-18 social proof | Client side: under-18 viewers see "N recommended" counts without names, and get no people suggestions (Feed empty state, sign-up). **Server side still needed** (backend 1b): leaving minors' votes out of the counts, no personalised ranking, never showing minors to strangers. The app can't tell which recommenders are minors. |
| Dark mode | Reviewed in code only: new code uses theme tokens; the remaining fixed colours are over photos and video or already dark-aware. The Trip ETA band inverts (light band, dark text) in dark mode. No device screenshots. |
| Boards still not matched | Search "Saved": no store of real saved places (the ride "saved" set is demo-only). Ride route editing (multi-stop, swap): `request_ride` takes one pickup and one drop. Driver online "Today ₹ · trips": no server earnings-today call (the local `earnings` figure is demo state). |

## Per screen

| Screen | Matches the board | Differs, and why |
|---|---|---|
| Tab bar | Floating Regular glass pill, selected tab = raised pill with label in theme colour, others icon + spoken label, outline icons. Floats over Home's map. | On other tabs it sits below content (not over it) so no list item is hidden. |
| Home | Map full bleed, top capsule (Where to?, Inbox, avatar), map buttons in one Clear glass column, Thick sheet with "N drivers nearby". | "Recent" (slice 14): up to 3 destinations of my past rides (`s.rides`, the rides this app knows; not a server history), tap opens the place. Cart icon shows in the capsule when the cart has items. Avatar opens the existing Bucks Pro menu. |
| Search (slice 8) | Results grouped as cards: Products and services (matched item, page, distance, price), Businesses, Skills, Spaces (`search_listings`, 50 km), People (`search_people` cards), Places (`search_places`/maps); groups ordered by best match, then "Search all on Bucks". | search_listings returns no text score, so "best match" is worked out on the phone from the names (exact 4, starts 3, word starts 2, contains 1). Product cards show no item "% recommend" (needs one product_ratings_summary per page). "See all" per group not built; "Search all on Bucks" covers it. No Saved section. |
| Services | Large title, six tiles (filled icons) switching a panel; Shop has Nearby / Anywhere. | Panels use the existing services and unlock tiles, not the board's sample lists; no fares on ride kinds (platform fares are not shown here); Send is the existing parcel service (any size is Phase 2). All other services kept under "All services". |
| Explore (slices 8–9) | Large title, subtitle "Recommended by people you sync with", kind tabs All · Videos · Images · Files · Places · Products, "X and N others recommended", server order (synced ↑ first). Cold start: with no recommendation from syncs, "Popular near you" lists pages from `suggest_listings` (server-ranked ↑−↓ then distance), labelled "Not from people you sync with"; other posts are headed "Public posts". | No Nearby tab (B3). No client-side re-sort (removed in slice 9). "Popular near you" is pages, not posts: no existing call ranks nearby posts by votes. |
| Spaces (slice 11) | Services › Spaces › Browse opens the new Spaces screen: back, List (ASSET editor), city / area / address field (moves the search to the first place match), Rent / Lease / Buy (details.mode RENT+PG / LEASE / SELL), Type dropdown, cards with photo, price line, title, area, distance. `search_listings` kinds ASSET, 50 km. | Budget and Size filters, map view and the "By owner / By agent" badge not built (no owner/agent field). Results capped at 40 by search_listings. |
| Feed (slices 8–9) | Large title with New post and Inbox; Moments row kept. Empty Feed (cold start): "Your Feed fills up as you sync", People you may know (`suggest_people`) and Pages near you (`suggest_listings`, first use) with Sync / Requested / Accept / Synced, and "See what's popular near you" → Explore. | Filter chips removed: Phase 1b (ticket B2), no client-side stand-in. Feed not made synced-only (B1). Posts stay full-width rows, not cards. |
| Book a ride | Glass back buttons, Regular glass pickup capsule, Thick sheets; commit buttons in theme colour. | No editable multi-stop route, no swap, no safety button in the top row, no vehicle photos (no production assets). |
| Driver on the way (slice 14) | Trip board order: ink ETA band ("Your driver is on the way" + ETA pill), plate card (plate, model · kind, "Share PIN"), driver row with ↑/↓ trust and ink Call / Message circles, route, fare, Share trip + Cancel ride, SOS over the map. In ride / pay / rate unchanged (Thick sheets). | No star rating (the board shows one; owner rule is ↑/↓ only). No vehicle photo (none stored). |
| Driver online + ride request | Request card is a white rounded sheet; Accept is a theme-colour pill with the countdown bar. | No "Today ₹ · trips" capsule; online header not rebuilt. |
| Inbox | One title "Inbox", Messages / Alerts segmented with counts; Home has one Inbox icon counting both. | — |
| You (slices 7, 10; universal profile) | Universal profile: cover with Settings and Bucks Pro menu, Edit profile + Share beside the photo, name + one line, stats synced · posts (`posts_by`) · contacts, My pages, Create a post, tabs Feed · About · Media (photos/videos, then files) · Recommendations (what I recommended). | No person % (B5). |
| Business and skill pages (slices 7–8, 10; universal profile) | Shared header: name, kind badge, owner and online lines, "% recommend" + ↑ n / ↓ n (rate_listing), stats synced · posts · products/services/team, actions Sync · Message · Share + one type action (business type CTA, else Cart, else Directions; Enquire for skill and space; Call when shown). Tabs Feed · About · Media (gallery + showcase files) · Products · Services · Jobs (business) / Services (skill) · Recommendations; empty type tabs hidden; business photo is a rounded square. ↑ n / ↓ n on every product card, service row and program/event row (`rate_product`). | Programs/events and driver/space details keep one extra tab before Recommendations (not in the board). No Edit page action on my own page (no edit callback on this screen). rate_product overwrites comments: the app re-sends my earlier comment before changing a vote. |
| Someone else's profile (slice 10) | Universal profile: back, ⋯ (close friend, unsync, report, block), name + one line, posts stat, Sync · Message · Share (+ Pro profile), tabs Feed · About · Media (their posts with media) · Recommendations (reviews they wrote). | Their in-person recommendations are not shown: RLS (`manage.sql`) lets only the author read them. |
| Settings › Theme | Preview, radio rows with Glass first and notes, System / Light / Dark segmented. | Text size, motion, data and language stay on the same screen below. |
| States (skeleton, location off, empty, offline) | Search empty hint added; existing states unchanged. | No new location-off / offline designs applied. |
| Accessibility | New components: min heights, two-line labels, selection by shape + weight, labels on icon buttons. Service tiles no longer fixed height. | Not checked at the largest font scale on a device. |


## Backend Phase 1b, Phase 2 and global screens (slices 15–17)

Backend: branch `claude/backend-phases-81f119` (`docs/backend/PHASE_1b.md`, `PHASE_2.md`, `GLOBAL.md`), **not on the live database**.
Every group of new calls sits behind its own `settings` switch, off when the row is missing (value ≥ 1 = on), independent of
`glass_ui_android`; read after sign-in (`Features`, `data/BackendPhases.kt`). Where a switched-on call fails (function missing, server
refuses), the screen falls back to today's call. Slices 15–17 pass android-ci at 7a8bbed (run 46912060552). **Nothing here has been run
against those functions**: compile is checked by Android CI only; behaviour needs the migrations applied to a test project and a phone.

| Switch | Screens | Fallback when off or failing |
|---|---|---|
| `app_feed_v2` | Feed chips Newest / Most recommended / Videos / Images / Files on `feed_v2`, paging by `before` / offset | Today's Feed (`feed_synced`), no chips |
| `app_explore_v2` | Explore on `explore_v2`; Nearby tab (not from syncs); "Popular near you" = POPULAR posts + `popular_pages_near` | `explore()` and `suggest_listings` |
| `app_search_v2` | Home search on `search_v2`: "Ships to you" group after all local groups; "Open now" chip | `search_listings`, no split |
| `app_social_prefs` | Settings › Privacy: accept syncs automatically, personalised order; both locked with "Off for people under 18" when `can_change` is false | Rows hidden |
| `app_page_sync` | Page Sync answers Requested (PENDING) and a second tap withdraws; owner's "Sync requests" screen (Everyone / I approve, Accept / Decline); route `page_sync/<id>` | Today's direct `listing_syncs` insert |
| `app_person_trust` | "N% recommend · votes" on You and person profiles only when `person_trust.shown`; shops rate customers on delivered orders (`rate_buyer`, ↓ needs a reason) | No person %, no buyer vote |
| `app_bookings` | Book with offers (people, goods, rent, equipment), offers (Best / Cheapest / Recommended / Nearest), choose, waiting, call, cancel, rate; My bookings; entries in Services › Ride and Send | Entries hidden |
| `app_fleet` | Bookings for my vehicles (accept with a driver, decline, start, complete with waiting and tolls), a vehicle's uses / seats / capacity / areas / rate card, fleet dashboard, the 15 vehicle kinds in the editor | Entries hidden, three kinds |
| `app_countries` | `countries_list` cached; listing currency (owner picks before first order; customers see "Prices in X") | Hidden |

Not built or partial, and why:
- **Address forms from `address_format`**: only India is on, so the address form is unchanged; a per-country form is left until a second country is switched on.
- **Sign-up country picker**: the bundled list is India only (`Countries.SIGN_UP`), because the server can't be asked before sign-in; `sign_in_check` is wrapped but not called (it needs a session).
- **Item prices in a non-INR page**: catalogue prices still format in the viewer's currency (items are integers in the page's currency; the backend leaves cents for later). Bookings, offers, rates and fleet amounts use `Money.formatIn(currency)`.
- **Booking photos** (`booking-photos` bucket), **scheduled bookings** (`scheduled_at`) and **cross-border areas** are not in the forms; areas are CITY or INTERCITY around where the owner is.
- **Offer "Fastest"** (board) is "Nearest" (distance to the area centre); there is no pickup ETA in `booking_offers`.
- **Push for the new notice kinds**: the backend writes them to the bell only; the routes `page_sync/<id>` and `booking/<id>` exist in the app.
- The Offers board's "Payment is held by Bucks" line is not used (no escrow, spec v1.2).


## 1.1.1: owner feedback on 1.1.0 and board-by-board parity (slices 18–19)

Owner feedback (iPhone screenshots, applied to Android): account hub from the You avatar, post media at full card width, Ride panel
with vehicle photos, prices and an empty state, separate icons for booking and renting. Then every Phase 1 board on the canvas page
"Phase 1 (build now)" was compared with the Android screen. "Fixed" = changed in 1.1.1. Checked by reading code; no device screenshots.

| Board | Matches | Differences | Fixed in 1.1.1 |
|---|---|---|---|
| Home (iOS) / Android Home | Map full bleed, top capsule, Clear map buttons, sheet with "N drivers nearby", Recent, floating tab bar | Blur is the solid fallback (Haze off until a phone test) | — |
| Book a ride | Vehicle rows with minutes away and drop time, one exact fare, commit button, pickup capsule | No "Add a stop" or swap (request_ride takes one pickup and one drop); no trip-safety button in the top row (SOS is on the trip screen) | Vehicle photos (bundled renders) instead of icons; "Cash or UPI · pay the driver at drop" row |
| Explore | Large title, kind tabs, "X and N others recommended", Nearby (Phase 1b switch), Popular near you | No Sync button on each post card | Offline state |
| Inbox | Title "Inbox", Messages / Alerts with counts | — | — |
| You (Bucks Pro menu, opens from You) | Dark Pro ID card with Show QR, tiles My listings / Orders / Payment QR, rows Add a vehicle … Recommend a local, Trip safety, Help | "Verified" means the phone is verified (every account is) | **New**: account hub from the avatar at the top left of You |
| Services | Six tiles in two rows of three, panels from existing services | Panels use today's service tiles | **Ride panel**: Bike / Auto / Cab always, photos, minutes away, "from" fare + per km from settings fare_*, "N drivers nearby", empty state when nobody is online, "Choose a ride"; Book by offer / Rent a vehicle / My bookings with their own icons. **Bike is parcels only** in this app (`VehicleKind.carriesPassengers`), so its row says so and opens Send: owner to decide whether bikes should carry passengers |
| Driver on the way | ETA band, plate card with Share PIN, driver row with call / message, route, Share trip / Cancel, SOS | No star rating (↑/↓ only); no vehicle photo on the plate card (the driver's own vehicle has none stored) | — |
| Search results as cards | Groups by best match, product / business / skill / space cards, People, Places, Ships to you (switch) | "See all N" per group not built ("Search all on Bucks" covers it) | Offline state |
| Feed | Large title, Moments row, filter chips (switch), ↑/↓, comments, share | No "Save" bookmark (no saved-posts store); no place chip on the photo | **Post media full card width** (one photo keeps its shape up to 4:5; several swipe); posts are rounded cards; offline state |
| Feed empty (cold start) | Card, People you may know, Pages near you, Sync buttons, See what's popular | Under-18s see pages only (strict rules) | Offline state replaces it when there's no connection |
| Driver online, ride request | Request card with countdown, fare, route, Decline / Accept | No "Today ₹ · trips" capsule: no server call returns today's earnings | — |
| Screen states | Skeletons where they existed; location-off notice on ride screens | "Nothing found" keeps each screen's own text (no "Ask Bucks": on hold) | **"You're offline"** card with Try again on Feed, Explore and Search |
| Settings › Theme | Preview, Glass first, System / Light / Dark | — | — |
| Create a business profile / Add your skills | The existing listing editor (any type, any skill) | Not restyled to these boards' step layout | — |
| Spaces / Space listing / List a space | Rent / Lease / Buy, cards, Listed by owner or agent, listing page, ASSET editor | No Budget / Size filters or map view; List a space is the existing ASSET editor | — |
| You tab = public profile, Business page, Skill page, Universal profile system | Shared header, tabs Feed · About · Media · [type] · Recommendations, ↑/↓ per page and per item | Post media now full width here too | Full-width media in profile and page Feed tabs |
| Glass system spec, Components, System map | Tokens, tiers, ten components | Blur off (fallback) | — |
