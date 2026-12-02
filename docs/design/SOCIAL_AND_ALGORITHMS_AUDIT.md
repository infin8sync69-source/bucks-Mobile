# Social, media, search and algorithms: audit for the glass redesign

Written 2026-12-01 from the code in this repo (`supabase/schema.sql`, `supabase/migrations/*`, `ios/Sources/BucksCore/*`).
It builds on two existing docs and does not repeat them:
- `docs/RECOMMENDATION_ALGORITHM.md`: the ↑/↓ trust maths (committed, phase 0 marked done).
- `docs/DISCOVERY_ALGORITHMS.md`: every ranking function and the live data (untracked, 2026-11-18).

Nothing here was run against the live database. Row counts quoted come from those docs, not from a new query.

## 1. Recommend (↑ / ↓): what exists

| Surface | Function and table | Who can vote | Feeds into | Status |
|---|---|---|---|---|
| Business or skill page | `rate_listing` → `reviews` → `listings.trust_up/down` | Signed in, not the team, page LIVE, ≤ 30/hour, optional comment ≤ 500 | Search rank, "% recommend" badge | Works |
| Each product **and** service (any item on a page) | `rate_product` → `product_ratings` (key = item id, or Shopify product id) | Signed in, not the store, ≤ 30/hour, comment notifies the team | Product sort, card % (`product_ratings_summary`) | Works. **I said earlier this did not exist; that was wrong.** |
| Page going live | `recommend` (QR code, in person) → `recommendations` | Account ≥ 14 days, lives nearby, token single-use | Go-live only | Works |
| Trip | `review(p_task)` | Rider of a completed trip | Driver page trust | Works |
| Order | `review(p_order)` | Buyer of a delivered order | Nothing | **No screen calls it** |
| Post | `post_votes` → `posts.up/down` | Anyone signed in | Notifications only | **No rate limit; the feed ignores votes** |
| Person | `profile_votes` (±1 + reason after a job) | Job participants | Nothing | **`profiles.trust_up/down` is never written: always 0** |

**Design rule (agreed today):** ↑ and ↓ arrows only. No stars, hearts, likes or big "Recommend" buttons. On a page, the vote sits in the recommendations line and the Reviews tab. Every product and service row has its own ↑/↓.

## 2. Sync (connect and follow)

| | Table | Behaviour |
|---|---|---|
| Person → person | `syncs (requester, addressee, status PENDING/ACCEPTED)` | A request the other person accepts. Mutual once accepted. Who can send one is a privacy setting (`who_can_sync`). `guard_sync` and `note_sync` triggers notify. |
| Person → page | `listing_syncs (profile, listing)` | One-way and instant, no approval. The page's posts go to the follower's feed, and new posts are pushed (`push_posts`). |

One word covers two behaviours. The button states need to say which one is happening: for a person, Sync → Requested → Synced; for a page, Sync → Synced.

## 3. Moments, posts and media

- **Moments** (`moments`): photo or video in the `moments` bucket, caption, location, expires after 24 hours. Audience is Synced, Local or Close (`moment_access`). A page can post moments. Viewers (`moment_viewers`), reactions and replies (`view_moment`, `reply_to_moment`), mute (`moment_mutes`) and a minors guard all exist. The app's Feed already opens with a Moments row (`FeedScreen.swift` `MomentsTray`); the Feed board now shows it.
- **Posts** (`posts`): text plus media (`posts` bucket, JSON list with size), visibility Public, Local or Synced, as a person or as a page, ↑/↓ counts and comments.
- **Profile media:** photo and cover for people and pages in the `avatars` bucket. Links must point at the owner's own folder (`own_media_url_ok`).
- **Files:** showcase documents (`showcase_docs.sql`) that a page shows to earn trust, Public or "On request" (the owner approves for N days). These are separate from compliance documents (`listing_documents`), which only Bucks staff open.
- **The You profile** already has Feed, Media, Files and Recommended tabs (`AccountProfileView.swift`).
- **Gaps:** no single place to manage everything you have uploaded; no per-item visibility change after posting (check before designing); moment archive or highlights do not exist.

## 4. Feed and discovery order

- **Feed tab** (`feed()`, `hardening_platform.sql`): my posts + people I sync with + pages I sync with + Public + Local within 5 km (max 50). **Newest first. Votes do not affect order.** Open decision D7 in DISCOVERY_ALGORITHMS: keep time order or rank.
- **Explore / For you** (`explore`, `for_you_named`): works only through syncs, so a new person sees almost nothing.
- **Search** (`search_listings`, `search_quality.sql`): live pages within ≤ 50 km or that ship nationwide. Matches title, category, type, owner and products (returns `matched_item` and `matched_price`). Order: **online first**, then text score, then ↑−↓, then distance. Known problems (from the 18 November audit): junk matches ("taxi" → a USB cable), misses everyday spellings and Indian scripts, "Top rated near you" is really "online first", and nothing logs searches, so quality can't be measured.
- **People** (`search_people`): name or exact Bucks ID, synced and mutual syncs first. **Places** (`search_places`): pages, areas, saved places, India Post localities, then Mapbox/OSM.
- **Dead code:** `suggest_listings` (wrappers exist on both platforms, never called).

## 5. Home search as cards: what the backend can feed today

| Card group | Source today | Gap |
|---|---|---|
| People | `search_people` | — |
| Businesses / Skills | `search_listings` (kind BUSINESS / SKILL), with "% recommend" from `trust_up/down` | Ranking issues in §4 |
| Products and services | `search_listings` rows that have `matched_item` + `matched_price` (shown as an item card under its page) | No item photo or id in the result; the item's own ↑/↓ % needs one `product_ratings_summary` call per page, or a search change |
| Places | `search_places` | — |
| Spaces | `search_listings` with ASSET kind / PROPERTIES service | Check that ASSET is included in the kinds searched |

## 6. Owner decisions (2026-12-01)

| # | Decision | What it needs |
|---|---|---|
| 1 | **↑ / ↓ arrows only.** No big Recommend buttons on a page. The page vote sits in its recommendations line and the Reviews tab; every product and service row has ↑ / ↓. | Phase 1: `rate_listing` and `rate_product` already exist. |
| 2 | **One word, "Sync", for people and pages.** Each person and each page chooses to **approve sync requests by hand or accept automatically**. | Backend: people already have PENDING/ACCEPTED, so add an auto-accept preference. Page syncs (`listing_syncs`) are instant today, so manual approval for pages needs a status column and an approve flow. |
| 3 | **Feed = only posts from people and pages you sync with.** Filters: Newest (default), Most recommended, Videos, Images, Files. | Today `feed()` also shows Public and Local posts nearby; switch to `feed_synced`, or drop those branches. "Most recommended" and the media filters need sort/kind parameters (backend), or a client filter on the loaded page as a stop-gap. |
| 4 | **Explore = posts recommended by your mutual connections** ("Shafeeq and 20 others recommended"). Kind tabs All · Videos · Images · Files · Places · Products. **Default sort: most recommended.** | Largely exists: `explore(p_kind)` orders by synced ↑ count; the app has "X and N others recommended". Check that the default is most-recommended. |
| 5 | **Home search results as cards, grouped, groups ordered by best match.** | Phase 1 with existing `search_listings` (pages + matched product), `search_people`, `search_places`. Group order = the best text score in each group (client side). Product cards: `matched_item` + `matched_price`; the item's % needs `product_ratings_summary` per page. |
| 6 | **No person "% recommend" until person trust is built.** | `profiles.trust_up/down` is never written; building it is backend work (later). |

| 7 | **Nearby posts from people you don't sync with go to Explore**, as a "Nearby" tab. | Explore query needs a Nearby kind (Local/Public posts within the radius), or a second call to today's `feed()` local branch. |
| 8 | **Universal profile.** One component for people, businesses and skills. Shared header (cover, photo, name + one line, stats, Sync · Message · Share + one type action). Tabs always start **Feed · About · Media** and always end **Recommendations**. Middle tabs by type: business **Products · Services · Jobs**, skill **Services**, person none. Hide an empty type tab; never reorder shared tabs. **Recommendations** on a person = what that person recommended (posts, pages, products); on a business or skill page = what others recommend about it (↑/↓ + comments). Board: "Universal profile system". | Phase 1 for structure. Today's person tabs are Feed · Media · Files · Recommended (Files moves into Media; About is new). Listing tabs are About · Products · Services · Posts · Jobs · Reviews (Posts becomes Feed; Reviews becomes Recommendations). Media on pages = gallery + showcase files. | Decisions D1–D7 in DISCOVERY_ALGORITHMS §11 are still open unless the owner says otherwise.
