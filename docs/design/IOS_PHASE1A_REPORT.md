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
