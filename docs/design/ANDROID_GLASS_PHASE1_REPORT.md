# Android glass redesign, Phase 1: what was built and what is verified

Branch `claude/android-glass-phase1-07f6fb`. Spec: `docs/design/GLASS_REDESIGN_HANDOFF.md` (owner's checkout). Boards read from the
design canvas on 2026-12-01.

**Nothing here has been compiled or run.** There is no JDK or Android SDK on the build machine; the first compile is Android CI after the
branch is pushed. Every "matches the board" below means "written to match", checked by reading the code, not by a screenshot.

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

## Per screen

| Screen | Matches the board | Differs, and why |
|---|---|---|
| Tab bar | Floating Regular glass pill, selected tab = raised pill with label in theme colour, others icon + spoken label, outline icons. Floats over Home's map. | On other tabs it sits below content (not over it) so no list item is hidden. |
| Home | Map full bleed, top capsule (Where to?, Inbox, avatar), map buttons in one Clear glass column, Thick sheet with "N drivers nearby". | No "Recent" list (no recent-places data). Cart icon shows in the capsule when the cart has items. Avatar opens the existing Bucks Pro menu. |
| Search (slice 8) | Results grouped as cards: Products and services (matched item, page, distance, price), Businesses, Skills, Spaces (`search_listings`, 50 km), People (`search_people` cards), Places (`search_places`/maps); groups ordered by best match, then "Search all on Bucks". | search_listings returns no text score, so "best match" is worked out on the phone from the names (exact 4, starts 3, word starts 2, contains 1). Product cards show no item "% recommend" (needs one product_ratings_summary per page). "See all" per group not built; "Search all on Bucks" covers it. No Saved section. |
| Services | Large title, six tiles (filled icons) switching a panel; Shop has Nearby / Anywhere. | Panels use the existing services and unlock tiles, not the board's sample lists; no fares on ride kinds (platform fares are not shown here); Send is the existing parcel service (any size is Phase 2). All other services kept under "All services". |
| Explore (slice 8) | Large title, subtitle "Recommended by people you sync with", sort menu (anchored) Most recommended (default) / Newest, kind tabs All · Videos · Images · Files · Places · Products, "X and N others recommended" (existing `explore` + `for_you_named`). | Sort is applied to the loaded page (explore() already returns synced-↑ order; the client sort also covers the feed fallback). No Sync button on each post card. Search pill kept. |
| Spaces | Services › Spaces opens the existing PROPERTIES search; "List a space" opens the listing editor. | The Spaces browse board (Rent / Lease / Buy segment, filters, cards) is not built. |
| Feed (slice 8) | Large title with New post and Inbox; filter chips Newest (default) · Most recommended · Videos · Images · Files; Moments row kept. | The server `feed()` has no sort or kind parameter, so the chips sort / filter the posts already loaded (Load more fetches more) and a note says "From the N posts loaded so far". Feed is not made synced-only (needs `feed()` change or `feed_synced`, backend). Posts stay full-width rows, not cards. |
| Book a ride | Glass back buttons, Regular glass pickup capsule, Thick sheets; commit buttons in theme colour. | No editable multi-stop route, no swap, no safety button in the top row, no vehicle photos (no production assets). |
| Driver on the way / in ride / pay / rate | Sheets are Thick glass; Pay cash is the commit button. | Layout not rebuilt to the Trip board (dark ETA band, plate card). Share trip / SOS / Cancel are the existing ones. |
| Driver online + ride request | Request card is a white rounded sheet; Accept is a theme-colour pill with the countdown bar. | No "Today ₹ · trips" capsule; online header not rebuilt. |
| Inbox | One title "Inbox", Messages / Alerts segmented with counts; Home has one Inbox icon counting both. | — |
| You (slice 7, no person % per owner decision 6, board "You tab = public social profile") | The existing public profile (`AccountScreen.kt` CloudPersonalProfile) in glass: soft cover with Settings and Bucks Pro menu glass buttons, ink avatar with Edit profile and Share beside it, name / area / Bucks ID / bio, synced + contacts card, "My pages" (my BUSINESS and SKILL listings from `vm.myListings`, plus New → existing Pro create), Create a post, underline tabs Feed · Media · Files · Recommended, posts with ±1 thumbs. | No person trust line: the app does not read `profile_votes` totals, so it is left out. Stats show synced and contacts instead of the board's "% recommend / posts / locals I recommended" (no reliable posts count or person %). Posts stay full-width rows with dividers (shared with Feed), not white cards. Inbox button removed from this screen (Home has it). |
| Business and skill pages (slices 7–8) | `ListingProfileScreen.kt`: glass back / report / share over the cover; recommendations line = "N% recommend" badge + compact ↑ n / ↓ n (rate_listing; a tap opens the existing comment sheet with that vote picked); action tiles (Message, Sync, Call, Directions, Share, Cart); Reviews tab uses the same line. Per-item ↑ n / ↓ n on every product card (`StoreCatalog.kt`), service row and program / event row (`ItemVotes.kt`: rate_product, clear_product_rating, product_ratings_summary). | Tabs stay the existing five (Feed, About, Gallery, catalogue, Reviews). Badge neutral ink, not green. rate_product overwrites the comment on each call, so before changing an earlier vote the app looks up my comment (product_ratings_list, up to 5 pages) and sends it back; if it can't find it, the vote is not changed. Taking back a vote that has a comment is refused with "open the item". Item rows show no "% recommend" text line, only the counts. |
| Settings › Theme | Preview, radio rows with Glass first and notes, System / Light / Dark segmented. | Text size, motion, data and language stay on the same screen below. |
| States (skeleton, location off, empty, offline) | Search empty hint added; existing states unchanged. | No new location-off / offline designs applied. |
| Accessibility | New components: min heights, two-line labels, selection by shape + weight, labels on icon buttons. Service tiles no longer fixed height. | Not checked at the largest font scale on a device. |
