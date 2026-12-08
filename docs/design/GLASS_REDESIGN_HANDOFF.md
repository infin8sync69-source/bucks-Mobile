# Bucks glass redesign: production handoff (iOS and Android)

Design canvas: https://claude.ai/artifact/RyXVj8SGvs1fAxzZVsBE3K (private; the owner must share it).
Written 2026-12-01. Every claim about the code below was checked against this repo on that date; anything not checked says so.

## 0. What is and is not verified

| Item | Status |
|---|---|
| Canvas boards exist (28 boards) | Verified: published. |
| Boards render correctly | **Not verified.** The canvas needs a claude.ai sign-in the build tool did not have. Open each board before building it. |
| Boards are production-accurate | No. They are HTML mockups. Sample data (names, prices, plates, ratings) is invented. |
| Vehicle photos | 200 px previews only (bike, auto, cab, mini truck). Full size lives in the owner's Canva account. Not production assets. |
| Code mapping in section 3 | Verified by file listing and grep, not by reading every screen. |
| Backend support in section 6 | Verified by reading `supabase/migrations`. |

## 1. Locked product decisions

1. **No brand colour.** Default look is neutral "Glass": ink `#15111C` on clear glass. The app already has a neutral accent, `GRAPHITE` (iOS `Prefs.Accent.graphite`, Android `Theme.kt` `GRAPHITE`). Make it the default for new installs (today iOS defaults to `.purple`, `ios/Sources/BucksCore/Prefs.swift:53`). Existing users keep their saved choice.
2. **The theme colour appears in three places only:** selected tab, the one commit button per screen, the user's own map pin. Status colours (online green, SOS red, unread dot) never change with theme.
3. **Global app.** Nearby = quick commerce (minutes); anywhere = e-commerce (shipped). No India-only copy; currency, units and address format come from locale or the listing's country.
4. **Glossary (use only these words):** customer, driver (never "rider" for the person driving), owner, fleet, business, professional, offer, Bucks Protect.
5. **Information architecture:** Services = do (book, order, hire, send). Explore = discover. Search = everything. Tabs: Home, Feed, Services, Explore, You. The code already has this order (`BottomTab` in `ios/Sources/BucksUI/App/Shell.swift`); only the last label changes from "Profile" to "You".
6. **Pricing is owner-set** (base + per km, per area, optional extra charges). **This is not how the backend works today** (section 6). It ships in Phase 2, not Phase 1.
7. **Spaces** = property listings with deal type Rent, Lease or Sell, listed by owners or agents, worldwide. The backend already supports this (section 6).
9. **Recommend / not recommend is the only rating model. No stars, no hearts, no "likes".** It already exists in the backend:
   - **Listing (business or skill page):** `rate_listing(p_listing, p_vote ±1, p_comment)`. One vote per person per listing, editable and removable, optional comment up to 500 characters. It shows on the Reviews tab and drives `TrustBadge` ("N% recommend" = up ÷ (up + down)).
   - **In-person recommend:** `recommend(p_token, lat, lng)` via QR code, only from people who live nearby, used to take a listing live. Keep as is.
   - **Person:** `profile_votes` (±1 after a job, with a reason code). **Post:** `post_votes` (±1), already shown as up/down buttons on posts.
   - **Each product and service: already in the backend** (correction, 2026-12-01): `rate_product(p_listing, p_key, p_vote ±1, p_comment)` → `product_ratings`, read with `product_ratings_summary` / `product_ratings_list`. It covers any item on a page. **Per-item ↑/↓ is Phase 1.**
   - **UI: arrows only (↑ / ↓).** No big Recommend / Not recommend buttons on a page. The page vote is a compact ↑ n / ↓ n pair in the recommendations line and on the Reviews tab. No person "% recommend" (person trust is never computed).
   - Social, feed, Explore, sync and search decisions are in `docs/design/SOCIAL_AND_ALGORITHMS_AUDIT.md` §6. Phase 1 builds only the parts marked Phase 1 there.
10. **The You tab is the user's public social profile, not a menu.** It reuses the existing profile (`Screens/Account/AccountProfileView.swift`: Edit profile, Share, Create a post, tabs Feed · Media · Files · Recommended, ±1 votes on posts). Added on top: the person's trust line (if `profile_votes` totals are readable; otherwise leave it out), a "My pages" row linking to their business and skill pages, a settings button and a menu button that opens the existing Bucks Pro menu (`App/SideMenu.swift`). Board: "You tab = public social profile". The older board "You (side menu folded in)" is superseded; it is now only the Bucks Pro menu.
8. **Ask Bucks (AI chat) is out of scope.** The AI plan in `docs/ai/` is on hold. Do not build the chat board or wire the existing `ios/Sources/BucksUI/Assistant` code to it without the owner's go-ahead.

## 2. Design system (spec board "Glass system spec" + "Components")

- **Glass tiers:** Clear 50% (map buttons, no text), Regular 66% (tab bar, top capsules), Thick 80% (sheets, dialogs, any body text).
- **iOS:** one `BucksGlass(.clear | .regular | .thick)` modifier. iOS 26+: `.glassEffect()`, with `GlassEffectContainer` only around the tab bar and map buttons. iOS 17–25: `.ultraThinMaterial` / `.regularMaterial` / `.thickMaterial`. Reduce Transparency: solid `surfaceContainer`. Deployment target is iOS 17 (`ios/Package.swift`).
- **Android:** first a spike: can Haze blur the osmdroid map (`AndroidView`) on a low-end device? If yes: Haze on API 31+. Otherwise, and on API 26–30, `isLowRamDevice()` or Battery Saver: 92% opaque surface + 1 px top highlight. minSdk is 26.
- **Max 2 blurred surfaces per screen.**
- **Tokens:** corners 12 / 20 / 28 / pill. Type (Manrope, already bundled): 32, 22, 17, 15, 13, 11. Spacing 4 / 8 / 12 / 16 / 24 / 32, screen edge 16, tap target ≥ 44.
- **Ten components:** header (large title / back + title / back + progress), segmented control (2–4 exclusive views), filter chips (multi, wrap), dropdown field (iOS bottom-sheet list, Android anchored Material menu), money input (currency from area), list row (min 56, grows), buttons (one primary per screen), pinned action bar (long forms), sheet (S/M/L), trust badge (green reserved for verified/protected).
- **Icons:** outline 1.8 for navigation, actions, rows; filled only for Services tiles; photos only for vehicles, and only when every item in a list has one.
- **Accessibility:** no fixed heights on text rows (Dynamic Type / font scale); labels wrap to two lines; selection never by colour alone; every icon-only button has a label; text only on Regular or Thick glass (4.5:1).

## 3. Screen inventory and where it lives today

Phase 1 = UI only, existing data. Phase 2 = needs backend work first. Out = not in this release.

| Board | Phase | iOS today | Android today |
|---|---|---|---|
| Home (map + small sheet + Where to?) | 1 | `Screens/Home/HomeScreen.swift` | `ui/screens/HomeScreens.kt` |
| Search (places, On Bucks, saved; no Ask row in Phase 1) | 1 | `Screens/Discover/HomeSearch.swift`, `CloudSearchScreen.swift` | `ui/screens/SearchScreen.kt`, `screens/discover/CloudSearchScreen.kt` |
| Tab bar (floating glass, 5 tabs) | 1 | `App/Shell.swift` `BucksBottomBar` | `ui/components/Components.kt`, `ui/BucksAppUi.kt` |
| Services (tiles: Ride, Send, Shop, Skills, Jobs, Spaces) | 1 (tiles + panels with existing data) | `Screens/Discover/ServicesScreen.swift`, `ServiceTiles.swift` | `ui/Services.kt` |
| Explore (Near you, From anywhere, Businesses) | 1 | `Screens/Discover/ExploreScreen.swift` | `ui/screens/ExploreScreen.kt` |
| Feed (Nearby / Following) | 1 | `Screens/Feed/*` | `ui/Social.kt`, `ui/screens/SocialScreens.kt` (not opened) |
| Inbox (Messages + Alerts) | 1 | `Screens/Chat/MessagesScreen.swift` + notifications (location not checked) | not checked; find the messages and notifications screens |
| You = public social profile (board "You tab = public social profile") | 1 | `Screens/Account/AccountProfileView.swift`, `AccountProfileTabs.swift`; menu stays `App/SideMenu.swift` | `ui/screens/ProfileScreens.kt`, `ProfileTabs.kt` (not opened); drawer in `ui/BucksAppUi.kt` |
| Business page and Skill page (boards "Business page…", "Skill page…") | 1: compact ↑/↓ in the recommendations line + comment sheet, % recommend badge, tabs About · Products · Services · Posts · Jobs · Reviews, ↑/↓ on every product and service row (`rate_product`) | `Screens/Discover/ListingProfileScreen.swift` (has `RecommendSheet`, `TrustBadge`), `ListingProfileTabs.swift` | `ui/screens/discover/ListingProfileScreen.kt` |
| Settings › Theme (Glass default + 4 colours + System/Light/Dark) | 1 | `Screens/Account/AppearanceScreen.swift` | `ui/screens/SettingsScreens.kt` |
| Book a ride (bike/auto/cab, editable route, safety button) | 1 (prices stay platform fares) | `Screens/Ride/ChooseRideScreen.swift` + siblings | `ui/screens/RideScreens.kt` |
| Driver on the way (+ Share trip, Cancel, SOS) | 1 | `Screens/Ride/DriverFoundScreen.swift`, `InRideScreen.swift`, `Screens/Safety/TripSafetyViews.swift` | `ui/screens/RideScreens.kt`, `ui/Safety.kt`, `ui/safety/` |
| Driver online + ride request | 1 | `Screens/Driver/OnlineSheet.swift`, `RideRequestCard.swift` | `ui/screens/DriverScreens.kt`, `ui/Dispatch.kt` |
| Screen states (skeleton, location off, empty, offline) | 1 | `Design/Skeleton.swift` + per screen | `ui/components/Skeleton.kt` + per screen |
| Business profile (8 types) | 1 if the types map onto existing BUSINESS categories; else 2 | `Screens/Studio/ListingEditScreen.swift` | `ui/screens/manage/ListingEditScreen.kt` |
| Your skills (any profession, in person/remote) | 1 for the skill list; "remote" needs a field check | same as above (SKILL listings) | same as above |
| Spaces browse / listing / List a space | 1 (backed by ASSET listings) | Studio + `Screens/Discover/ListingProfileScreen.swift` | `screens/manage/ListingEditScreen.kt`, `screens/discover/ListingProfileScreen.kt` |
| Public profile with trust | 1 for rating/reviews/report where data exists; badges and Bucks Protect are 2 | `Screens/Discover/ListingProfileScreen.swift` | `screens/discover/ListingProfileScreen.kt` |
| Add a vehicle (dropdowns + owner pricing) | 2 | `Screens/Vehicles/VehicleEditScreen.swift` | `screens/manage/VehicleScreens.kt` |
| Send (any size) + Offers from owners | 2 | none | none |
| Fleet dashboard | 2 (drivers and invites already exist: `VehicleDriversScreen.swift`, `InvitesScreen.swift`) | partial | partial |
| Ask Bucks chat | Out (on hold) | — | — |

Boards listed under "Not designed yet" on the System map have no design. Do not invent them; ask.

## 4. End-to-end flows for Phase 1

1. **Ride:** Home › Search a place › Book a ride (pick bike/auto/cab at the platform fare) › driver matched › Driver on the way (Share trip, SOS, Cancel) › in ride › Pay › Rate. Existing ride states (`Ride.status` searching → noDriver → matched → arrived → inRide → completed → paid) must all still be reachable; the redesign changes surfaces, not states.
2. **Driver:** Home "Go online" (only when the server has an active vehicle, as today) › Driver online › ride request with timer › accept › existing `DriverTripScreen`.
3. **Shop:** Services › Shop › Nearby or Anywhere › store › cart › order › track (existing Commerce screens restyled).
4. **Spaces:** Services › Spaces › Rent / Lease / Buy › listing › Message (existing chat). "Book a visit" has no backend: show it only if a visit-request path exists, otherwise hide it.
5. **List a space / business / skill:** You › add › existing Studio listing editor, restyled with dropdowns and the pinned action bar.
6. **Theme:** You › gear › Theme › colour + appearance; preview updates live.

## 5. Phase 1 acceptance criteria (both platforms)

- No new backend calls, tables or RPCs. Existing behaviour and server rules unchanged.
- `GRAPHITE` is the default accent for new installs; theme picker shows Glass first.
- Glass tiers, tokens and the ten components exist as shared code and every Phase 1 screen uses them.
- Copy uses the glossary ("driver", not "rider").
- Every Phase 1 screen has loading, empty, error and location-off states where it loads data.
- Dynamic Type / font scale up to the largest accessibility size does not clip text.
- Reduce Transparency (iOS) and low-RAM / Battery Saver (Android) switch glass to solid.
- CI is green: `.github/workflows/ios-ci.yml` and `android-ci.yml`. There is no local Android toolchain on the owner's machine; Android must be verified in CI.
- Screenshots of each changed screen in light and dark (the repo has `.github/workflows/screenshots.yml`).

## 6. Backend facts that shape Phase 2 (verified in `supabase/migrations`)

- Ride fares are platform-set: `dispatch_cfg('fare_base')` + `dispatch_cfg('fare_<kind>_per_km')` (`hardening_dispatch.sql`, `security_hardening.sql`). Owner-set pricing needs a new pricing model and a change to fare calculation.
- Vehicle kinds are limited: `vehicle_kind in ('BIKE','AUTO','CAB')`. Trucks, trailers and the rest need a schema change.
- Listings: `kind in ('BUSINESS','SKILL','DRIVER','ASSET')` (`studio.sql`). ASSET details already require `mode in ('SELL','RENT','LEASE','PG')`, a numeric `price`, and `price_unit in ('TOTAL','MONTH','YEAR','DAY')`. Property categories (house, flat, villa, plot / land, shop, office, warehouse, pg / room, commercial space) map to the `PROPERTIES` service. **Spaces needs no schema change for Phase 1.**
- Ratings: `rate_listing` (listing ±1 + comment, `ecommerce.sql`), `recommend` (in-person QR, `services.sql` / `security_hardening.sql`), `profile_votes` (person ±1 + reason), `post_votes` (post ±1). Item-level votes exist as `product_ratings` / `rate_product` (`product_feedback.sql`). Person trust (`profiles.trust_up/down`) is never written.
- Not present: offers/bids between customers and owners, escrow (Bucks Protect), verification badges, cross-border currency per listing area, goods/freight bookings, visit booking.

Phase 2 must start with a written schema and RPC design approved by the owner before any migration.

## 6a. Phase split (spec v1.1, 2026-12-01)

The canvas labels every board: **Phase 1a**, **Phase 1b**, **Phase 2**, **System**, **On hold**. Phase 2 and On hold boards sit on the canvas page "Phase 2 and on hold".

**Phase 1a: restyle on today's data. Build and ship first.**
Glass system and components; tab bar; Home; Search (cards from `search_listings` / `search_people` / `search_places`); Services (six tiles, two rows of three); ride and driver surfaces; Inbox; Theme; screen states; Spaces on ASSET listings; business and skill creation; **universal profile** (shared header, tabs Feed · About · Media · [type tabs] · Recommendations, built from existing data); ↑/↓ on pages (`rate_listing`) and items (`rate_product`); cold-start screens (section 6b).

**Phase 1b: social changes that need small backend work first.** Do not fake these on the phone.

| Ticket | Change | Why it can't be client-side |
|---|---|---|
| B1 | Feed shows only synced people and pages (`feed_synced`, or drop the Public/Local branches of `feed()`) | Changes who sees what |
| B2 | Feed `sort` (newest, most recommended) and `kind` (video, image, file) parameters | Sorting one loaded page is not "most recommended" |
| B3 | Explore "Nearby" kind (local and public posts not from syncs) | No existing call returns exactly this |
| B4 | Sync auto-accept preference for people; approval flow for page syncs (`listing_syncs` has no status) | Schema change |
| B5 | Person trust (`profiles.trust_up/down` is never written) | Needed before any person % |

Phase 1b ships only after B1–B3 are designed, reviewed by the owner and migrated. B4–B5 can follow.

## 6b. Cold start (empty-app problem)

With 16 real people and 11 real pages, synced-only Feed and mutual-recommended Explore are empty for most users. Phase 1a must include:
- **Feed empty state:** "Sync with people and pages to fill your Feed" plus suggestions from `suggest_people` (exists) and pages from `suggest_listings` (exists but never called; wire it up).
- **Explore fallback:** when there is no recommendation from your syncs, show Nearby and the most recommended overall, labelled as such ("Popular near you"), never pretending a sync recommended it.
- **After sign-up:** one screen of sync suggestions, skippable.
Board: "Phase 1a · Feed empty and sync suggestions".

## 6c. Release plan

- **Feature switch:** the glass UI ships behind one remote switch per platform, off by default. The old UI stays available for one release as a fallback.
- **Staged rollout:** staff and pilot accounts → 10% → 50% → 100%, watching crash rate and the funnels in `docs/CORE_FLOWS.md`.
- **Translations:** every changed string (driver, You, Recommendations, Sync states, new tabs) in every language the app ships, before 50%.
- **Dark mode:** each Phase 1a screen gets a dark check before 10%. Most iOS boards have no dark version yet; the sessions build from tokens and attach dark screenshots.
- **Parity:** a per-screen checklist with iOS and Android screenshots side by side is required before merge.

## 6d. Spec v1.2: owner decisions for finishing every phase (2026-12-02)

| Area | Decision |
|---|---|
| Payments | **No Bucks Protect** (no held payments) in this release. Customers pay owners directly as today. Remove protection copy from Offers and profiles. |
| Global | **Build the code, switch on India only:** country picker and international phone sign-in, a currency on every price, international address formats, and a per-country on/off setting (only `IN` on). No screen promises other countries until they are switched on. |
| Discovery D1–D7 | **All recommended options** from `docs/DISCOVERY_ALGORITHMS.md` §11: personalised order for adults with a visible switch; search logging under the analytics switch (no text or identity for under-18s and opted-out); ships-to-you as its own section after local results; "online" becomes one signal plus an "Open now" filter; English + Hinglish until native reviewers are named; demand stats staff-only; feed order stays by time (plus the owner's filters). |
| Under-18s | **Strict:** their votes never count in "X recommended" social proof; sync auto-accept is off and can't be turned on; no personalised ranking; never shown to strangers in Explore Nearby. |
| Go-live | Open (applied 2026-12-01, `launch_open_listings`); driver pages and vehicles keep their checks. |
| Ratings | Anyone signed in can ↑/↓ products and services (unchanged). |
| Spaces | Add "Listed by owner or agent" (in ASSET `details`, no migration). |

**Order of work:** Phase 1a (apps, including the feature switch) → backend 1b (B1–B5, under-18 rules, D1–D7 server parts) → apps 1b → backend Phase 2 (vehicle kinds, owner pricing per area + extra charges, offers, Send/freight, fleet dashboard; no escrow) → apps Phase 2 → backend global → apps global → final release. Every migration: own scenario suite, Database CI green, owner approval before it touches the live database.

## 7. How the build sessions should work

- Each platform works in its own worktree and branch. Do not push or open a PR without the owner's OK.
- Do not touch `supabase/` in Phase 1.
- Build in small slices in this order: (1) tokens + glass + components, (2) tab bar + Home + Search, (3) Services + Explore + Spaces, (4) ride and driver surfaces, (5) You + Theme + Inbox, (6) states and accessibility pass.
- After each slice: run CI, compare against the board, list anything that could not match the board and why.
