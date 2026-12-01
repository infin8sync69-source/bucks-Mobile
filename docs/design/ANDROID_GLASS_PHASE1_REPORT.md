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
| No stars, hearts or likes (slice 7) | Post and page votes use thumbs; star icons swapped (ride saved places → bookmark, pro skill level → signal bars, main CV → check); heart icons swapped (close friends → people, NGO/community and volunteer → handshake); English "likes" in notification text → "votes". Other screens still show recommend as up/down arrows (Home social strip, driver rating, order rating, map, studio). |
| "You" tab label | English only; other languages still say Profile in their language. |

## Per screen

| Screen | Matches the board | Differs, and why |
|---|---|---|
| Tab bar | Floating Regular glass pill, selected tab = raised pill with label in theme colour, others icon + spoken label, outline icons. Floats over Home's map. | On other tabs it sits below content (not over it) so no list item is hidden. |
| Home | Map full bleed, top capsule (Where to?, Inbox, avatar), map buttons in one Clear glass column, Thick sheet with "N drivers nearby". | No "Recent" list (no recent-places data). Cart icon shows in the capsule when the cart has items. Avatar opens the existing Bucks Pro menu. |
| Search | Full screen from Home: back, ringed field, Places / People / On Bucks. No Ask Bucks row. | No "Saved" section (no saved-places source wired). The older Search screens only got the ringed field. |
| Services | Large title, six tiles (filled icons) switching a panel; Shop has Nearby / Anywhere. | Panels use the existing services and unlock tiles, not the board's sample lists; no fares on ride kinds (platform fares are not shown here); Send is the existing parcel service (any size is Phase 2). All other services kept under "All services". |
| Explore | Large title, soft search pill. | Kind pills are the existing ones (All, Videos, Images, Files, Places, Products), not Nearby / Worldwide / Businesses: the data has no such split. No "Businesses on Bucks" section. |
| Spaces | Services › Spaces opens the existing PROPERTIES search; "List a space" opens the listing editor. | The Spaces browse board (Rent / Lease / Buy segment, filters, cards) is not built. |
| Feed | Picks up the restyled components only. | Not restyled to the board (no segmented Nearby / Following header). |
| Book a ride | Glass back buttons, Regular glass pickup capsule, Thick sheets; commit buttons in theme colour. | No editable multi-stop route, no swap, no safety button in the top row, no vehicle photos (no production assets). |
| Driver on the way / in ride / pay / rate | Sheets are Thick glass; Pay cash is the commit button. | Layout not rebuilt to the Trip board (dark ETA band, plate card). Share trip / SOS / Cancel are the existing ones. |
| Driver online + ride request | Request card is a white rounded sheet; Accept is a theme-colour pill with the countdown bar. | No "Today ₹ · trips" capsule; online header not rebuilt. |
| Inbox | One title "Inbox", Messages / Alerts segmented with counts; Home has one Inbox icon counting both. | — |
| You (slice 7, board "You tab = public social profile") | The existing public profile (`AccountScreen.kt` CloudPersonalProfile) in glass: soft cover with Settings and Bucks Pro menu glass buttons, ink avatar with Edit profile and Share beside it, name / area / Bucks ID / bio, synced + contacts card, "My pages" (my BUSINESS and SKILL listings from `vm.myListings`, plus New → existing Pro create), Create a post, underline tabs Feed · Media · Files · Recommended, posts with ±1 thumbs. | No person trust line: the app does not read `profile_votes` totals, so it is left out. Stats show synced and contacts instead of the board's "% recommend / posts / locals I recommended" (no reliable posts count or person %). Posts stay full-width rows with dividers (shared with Feed), not white cards. Inbox button removed from this screen (Home has it). |
| Business and skill pages (slice 7) | `ListingProfileScreen.kt`: glass back / report / share over the cover, "N% recommend" badge + "N recommend · M don't" (rate_listing totals), Recommend / Not recommend pills (ink fill + filled thumb when chosen) opening the existing comment sheet (`rate_listing`, 500 chars), action tiles (Message, Sync, Call, Directions, Share, Cart), Reviews tab uses the same pills and thumbs. | Tabs stay the existing five (Feed, About, Gallery, catalogue, Reviews), not About · Products · Services · Posts · Jobs · Reviews. Badge is neutral ink, not the board's green (green is reserved for verified/protected per section 2). Business avatar stays round. No per-product / per-service buttons were built (Phase 2). Note: shop products already have a "recommend this product" flow from before this redesign (`StoreCatalog.kt` → `rate_product` / `product_ratings_summary`, granted in `pilot_grants.sql`); handoff section 6 says no item-level votes exist. Left untouched; owner to decide. |
| Settings › Theme | Preview, radio rows with Glass first and notes, System / Light / Dark segmented. | Text size, motion, data and language stay on the same screen below. |
| States (skeleton, location off, empty, offline) | Search empty hint added; existing states unchanged. | No new location-off / offline designs applied. |
| Accessibility | New components: min heights, two-line labels, selection by shape + weight, labels on icon buttons. Service tiles no longer fixed height. | Not checked at the largest font scale on a device. |
