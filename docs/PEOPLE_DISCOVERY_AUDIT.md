# People discovery: audit and options for Search and Explore

Written 2027-01-02 from `main` at `af46b39`. This is a read of the code only. Nothing was run against the live database, and no app code changed.
It builds on `docs/design/SOCIAL_AND_ALGORITHMS_AUDIT.md` (§6 is locked), `docs/design/GLASS_REDESIGN_HANDOFF.md` §1 (locked),
`docs/DISCOVERY_ALGORITHMS.md` (§5.4 and D1–D7) and `docs/SOCIAL_WAVE.md`.

## Summary

- **People can find each other in six ways:** name search (`search_people`), People you may know (`suggest_people`), a typed or scanned Bucks ID,
  a shared text containing a Bucks ID, the on-device phonebook (it only recognises people you already sync with), and authors of posts in Explore and Feed.
  There is no person deep link, and no chat card for a person.
- **The RPCs follow the minors rules. The raw tables do not.** `profiles` and `listing_syncs` can be read by any signed-in client. That gives
  them every person's name, photo, area and Bucks ID, including teens and people who switched discovery off. It also gives them every page's
  follower list. Both apps resolve a Bucks ID by reading `profiles` directly, so the teen and block rules in `search_people` are skipped.
  `request_sync` also lets an adult stranger send a sync request to a teen.
- **Person ↓ counts are public.** `profiles.trust_up` and `trust_down` are in the column grant. `person_trust()` hides the numbers below 5 votes,
  but a direct read gets around that.
- **The two apps differ.** Android has a People search screen (Discover). iOS has none: its "Find people" opens the Bucks ID screen.
  On Android's full Search screen, People is always the first group, where iOS orders the groups by best match. Android's Home search
  also gives a Bucks ID match a score of 0, so People falls to the last group. iOS Explore search shows People and Android's does not.
  iOS shows people suggestions to teens where Android hides them.
- **Neither query scales.** `search_people` runs `ILIKE '%…%'` on `profiles.name` with no trigram index, and works out mutual syncs for
  every match. `suggest_people` scans every active profile and has no distance limit. So a new user with no stored home sees
  random strangers anywhere in the world, labelled "Lives near you".
- **Recommended first step (S):** make the People group in Search the same on both apps, fix the wrong labels, and add two additive
  safety fixes: a `profile_by_code` RPC, and a teen guard in `request_sync`. After that, add an author Sync chip on Explore cards (option B2).

---

## 1. Every way a person finds a person today

### 1.1 Name or Bucks ID search: `search_people(q, lim 30)`

`supabase/migrations/social_safety.sql:138` (the last definition to run in `apply_all.sh`).

| | |
|---|---|
| Matches | `profiles.name ILIKE '%q%'`, or `upper(q) = short_code` exactly. It needs 2 or more characters. `%` and `_` are removed from the query. |
| Ranks on | exact Bucks ID match, then already synced, then mutual syncs (count), then name A–Z |
| Gates | caller is signed in; the other person is `ACTIVE` and neither has blocked the other; never a CHILD; `discoverable` must be on unless you already sync or typed their full Bucks ID; a TEEN only if you sync, you are a teen, or you share at least 1 mutual sync |
| Returns | id, name, short_code, area, mutual, synced. There is no photo: the apps fetch it through `namesFor` and `profiles`. |

| Where | Android | iOS |
|---|---|---|
| Home search box | `ui/screens/HomeScreens.kt:115` (`SearchResults`, group "People", cards at `:186`) | via Search: `Screens/Discover/CloudSearchScreen.swift:282` (`PeopleResults`) |
| Full Search screen | `ui/screens/discover/CloudSearchScreen.kt:72`. People is always the first block (`:179`). | `CloudSearchScreen.swift:268` ranks People with the other groups by best match (name **and** Bucks ID) |
| People search screen | `ui/social/Discover.kt:42` (`DiscoverScreen`, route `DISCOVER`) | **none** |
| Explore search | no | `Screens/Discover/ExploreScreen.swift:254` (People above posts when the tab is All and text is typed) |
| Team invites | `ui/screens/manage/MembersScreens.kt:59` | `Screens/Manage/MembersScreen.swift:90` |
| Card | `ui/social/Discover.kt:203` `PersonResultCard`: photo, name, Bucks ID, area · N mutual, then Sync / Requested / Accept / Message + Profile | `HomeSearch.swift:29`, the same card |

### 1.2 People you may know: `suggest_people(lat, lng, lim 20)`

`social_safety.sql:113`.

| | |
|---|---|
| Candidates | every ACTIVE profile with `discoverable` on, who is not me, not synced, not blocked, not already sent a request by me, and not a CHILD |
| Ranks on | mutual syncs (count) ↓, then home distance in **2 km steps** (both homes snapped to a ~2 km grid), then a stable hash |
| Teens | shown only to teens, or to an adult who shares a mutual sync. A teen **is** shown adult strangers (test `social_safety_scenarios.sql:75`). |
| Inputs it ignores | the `lat` and `lng` arguments (it uses the stored `profiles.home`). There is no distance limit and no "Not now" (DISCOVERY_ALGORITHMS §5.4 proposes both). |

| Where | Android | iOS |
|---|---|---|
| After sign-up, once | `ui/screens/SyncSuggestScreen.kt:29` → `FeedColdStart` | `Screens/Feed/FeedColdStart.swift:38` `SyncSuggestionsScreen` |
| Empty Feed | `ui/screens/CloudSocialScreens.kt:1448`. It hides people for minors (`:1474`). | `FeedColdStart.swift:65` `SyncSuggestionLists`. There is **no minor check**. |
| Sync / Discover screen | `ui/screens/IdentityScreens.kt:85`, `ui/social/Discover.kt:128` | `Screens/Chat/SyncScreen.swift:66` |
| Wrapper | `data/Backend.kt:390` | `BucksCore/BackendChat.swift:114`. `BackendDiscover.swift:53` is a second, unused copy. |

### 1.3 Bucks ID and QR

- **Show:** a QR code with `bucks:id:<CODE>` (`BucksCore/BucksQr.swift:17`, Android `ui/components/Qr.kt`), on the You hub and the Bucks ID screen.
- **Read:** typed or scanned on the Sync screen (Android `IdentityScreens.kt:76`, iOS `SyncScreen.swift:114`) and the You hub QR sheet
  (Android `YouHubScreen.kt:468`, iOS `YouHubView.swift:463`). Both call `syncWithCode` (Android `ui/Social.kt:146`, iOS `SocialStore.swift:99`).
- **How the ID is resolved:** a **direct table read**, `profiles?short_code=eq.X` (Android `data/Backend.kt:133`, iOS `BackendChat.swift:101`),
  then `request_sync`. No RPC sits in between, so the CHILD, TEEN and block rules of `search_people` are not applied. The only rule is
  `who_can_sync` in `request_sync` (`social_phase1b.sql:75`).
- **Gate:** `who_can_sync` (EVERYONE / NOBODY). Teens keep EVERYONE. CHILD is forced to NOBODY (`social_safety.sql:87`).

### 1.4 The phonebook

- It is read on the phone only (Android `data/PhoneContacts.kt`, iOS `Screens/Chat/PhoneContacts.swift`). Nothing is uploaded or hashed. ✅
- It **does not find new people.** An entry shows "On Bucks" only when its last 10 digits match a number that *you* attached to someone you already
  sync with (`contact_links`, Android `ContactsScreen.kt:65`, iOS `ContactsScreen.swift:24`).
- `contact_links` stores, in the cloud, the number or email you chose for one synced person, visible only to you (`contact_links.sql:14`).
  This is user-chosen, one person at a time, and not a phonebook upload. It is still a third party's number on our server (see §2.5).

### 1.5 Profile links

- There is **no person deep link.** The app handles `bucks://join` and `bucks.app/join?ref=` (referrals, `AndroidManifest.xml:80`) and chat-card
  links for post, job and listing (`BackendSocialWave.kt:78`). It has no `person` kind.
- "Share profile" sends plain text. iOS sends "Name on Bucks · Bucks ID X · area" (`AccountProfileView.swift:148`). Android's You screen does the same
  (`strings_g5.xml:181`), but the older profile screen shares "Name (@made_up_handle) on Bucks · area" (`ProfileScreens.kt:91`, `handleOf` `:50`).
  That handle does not exist, and nothing can search it.

### 1.6 Explore, Feed and other posts

- Explore (`explore_v2`, `social_phase1b.sql:347`) gives people only as **post authors**. Tapping a name opens the profile, where you can Sync.
  Strangers never see minors' posts in NEARBY, POPULAR or the public part of RECOMMENDED.
- "↑ Zeenath" or "↑ Zeenath +2" names one synced recommender (Android `ExploreScreen.kt:406`, iOS `RecommendersSheet.swift`). Minor viewers
  see the count only. Showing a single name is the open decision in SOCIAL_WAVE §2 #1.
- Moments, comments, group chats and job applicants also link to people. None of them ranks people.

### 1.7 Privacy settings that gate discovery

| Setting | Default | What it gates today | Label in the apps |
|---|---|---|---|
| `discoverable` | on (teens on, CHILD forced off) | `suggest_people`; `search_people` by name (not by full Bucks ID) | "Suggest me to people nearby. Off: you won't appear in People you may know." It also hides you from name search, and the label does not say so. |
| `who_can_sync` | EVERYONE | `request_sync` | "Who can send me sync requests" |
| `sync_auto_accept` | off, forced off for minors | `request_sync` accepts at once | Settings › Privacy |
| `personalise` | on for adults, off for minors | Explore and suggest_listings order. **`suggest_people` does not use it.** It uses mutuals and distance, not behaviour. | Settings › Privacy |
| Blocks | — | every RPC above | — |

---

## 2. Gaps and bugs

Severity: **H** fix before adding new people surfaces · **M** fix soon · **L** when convenient.

### 2.1 Privacy leaks

| # | Sev | Finding | Where | Fix (additive) |
|---|---|---|---|---|
| P1 | H | Any signed-in client can read `profiles` in full: name, photo, area, Bucks ID and bio of **every** person, including teens and people with `discoverable` off. So `profiles?name=ilike.*x*` skips every rule in `search_people`. | `schema.sql:363` (`using (true)`), `manage.sql:31` | Keep the table readable for now: released apps read names by id. Add RPCs (`profile_by_code`, `profiles_by_ids` with block checks) and move the apps to them. Narrow the policy once old builds age out. |
| P2 | H | A Bucks ID is resolved by a direct table read, so an adult who types a teen's ID gets their profile and can send a sync request. `request_sync` has no minor check. This contradicts the guardian screen's promise: "Adults they aren't connected to can't find them" (`GuardianScreen.swift:37`). | `Backend.kt:133`, `BackendChat.swift:101`, `social_phase1b.sql:75` | New `profile_by_code(code)` that follows the `search_people` rules. In `request_sync`, refuse adult → teen without a mutual sync (or make it a switch in `settings`). |
| P3 | H | `listing_syncs` is readable by everyone, so any client can list who follows any page, including teens. A local school or club page becomes a list of nearby teens. | `schema.sql:412` | Additive `listing_sync_count(id)` (Android `BackendDiscover.kt:39` counts rows today). Then limit the policy to your own rows and the page team. |
| P4 | M | Person ↓ counts can be read directly (`profiles.trust_down` is in the grant), which gets around `person_trust`'s 5-vote floor. With one trip, the person rated can work out who voted ↓. | `manage.sql:31`, `social_phase1b.sql:270` | Stop the apps reading the columns, then revoke them (`person_trust` stays). Confirm no screen reads them first. Android `Backend.kt:131` selects them. |
| P5 | L | Suggestion rows show home distance in 2 km steps ("4.0 km", Android `IdentityScreens.kt:89`, iOS `SyncScreen.swift:124`). It is not a live location, but it is a rough home distance, shown for strangers, always in km. | as shown | Show "Near you" or nothing, never a number, and no km text (global app). |
| P6 | L | `invite_by_ref` accepts any profile UUID and says whether it exists, with no minor check. It is an existence oracle, and a teen can be invited as a store rider. | `invite_by_ref.sql:60` | Same rules as `profile_by_code`, and refuse minors as team members. |

### 2.2 Differences between Android and iOS

| # | Sev | Android | iOS |
|---|---|---|---|
| X1 | M | People search screen `Discover.kt:42` (name search, Contacts, Bucks ID, suggestions, synced) | None. "Find people" opens the Bucks ID screen (`ExploreScreen.swift:189`). |
| X2 | M | Full Search: People is always first (`CloudSearchScreen.kt:179`), which breaks §6 #5 | Groups ordered by best match (`CloudSearchScreen.swift:268`) |
| X3 | M | Home search scores People by name only (`HomeScreens.kt:162`), so a Bucks ID query puts People last | name + Bucks ID |
| X4 | M | Cold start hides people from minors (`CloudSocialScreens.kt:1474`). Discover and the Sync screen don't. | No minor check anywhere (`FeedColdStart.swift:78`, `SyncScreen.swift:66`) |
| X5 | L | Explore search: posts only | Explore search shows People too (`ExploreScreen.swift:254`) |
| X6 | L | Profile share: "@handle" text on one screen (`ProfileScreens.kt:91`) | Bucks ID everywhere |

### 2.3 Wrong copy, dead code, empty states

- **"Lives near you" is often false.** When there are no mutuals, the fallback label says "Lives near you" (Android `CloudSocialScreens.kt:1483`, `strings_glass.xml:137`;
  iOS `FeedColdStart.swift:83`) or "Near you" (`Discover.kt:128`). But `suggest_people` has no radius, and without a stored home every distance is null.
- **A button that does nothing.** The sign-up suggestions screen passes `onFindPeople = {}` (`SyncSuggestScreen.kt:41`). If there are no
  suggestions, "Find people to sync with" shows and does nothing.
- **Dead code:** iOS `BackendDiscover.suggestPeople(at:)` (`BackendDiscover.swift:53`). The `lat`/`lng` arguments of `suggest_people`.
  (`suggest_listings` is no longer dead: the cold start calls it. DISCOVERY_ALGORITHMS §1.1 is out of date.)
- **The setting's label undersells it:** "Suggest me to people nearby" also hides you from name search (see §1.7).
- **Empty states:** Android Discover explains empty suggestions (`strings_g8.xml:682`). iOS hides the section silently. A search with no
  people shows "No one found" plus an invite card only on Android Discover. Home and Search simply leave the group out (fine, because groups are optional).
- **Phonebook match assumes 10-digit numbers** (`tail10`). This suits India and North America. Elsewhere it misses or false-matches (global app).

### 2.4 Slow queries

| Query | Problem | At today's size (34 people) | Fix |
|---|---|---|---|
| `search_people` | `ILIKE '%q%'` on `profiles.name` with no index: a full scan on each pause while typing. `mutual` is counted for every match before the limit, plus `settings_of()` and `age_band_of()` per row. | fine | `pg_trgm` GIN index on `lower(name)` (same pattern as `places.sql:22`); limit before counting mutuals; a 2-char query should match a word prefix only |
| `suggest_people` | Scans **every** active profile, with a correlated mutual count and a distance for each: O(people × syncs) per Discover open | fine | Candidates = friends of friends (2 hops over `syncs`) ∪ people in nearby home cells, then score. Add `syncs (status, requester_id)` and `(status, addressee_id)` partial indexes. |
| `mine` CTE | repeated in 6 functions | fine | a `my_syncs()` helper, optional |

### 2.5 Checks against the locked rules

| Rule | Status |
|---|---|
| Contacts stay on the phone | ✅ The phonebook is never uploaded. ⚠ `contact_links` stores a number you chose for one person. It is allowed as written (per person, your own, not a phonebook), but it must never be used for matching. |
| No live location outside trips | ✅ No people on maps, and distances come from stored home cells. ⚠ P5 shows a home distance. |
| "Sync" verb | ✅ Both apps say Sync / Requested / Synced / Accept |
| No person "% recommend" | ✅ Not shown in any people surface. ⚠ P4: the raw counts can be read. |
| ↓ private; a single person's vote never shown in a new place | ⚠ P4. "↑ Zeenath" (one name) is the open SOCIAL_WAVE decision. |
| Minors out of behavioural ranking and out of suggestions to strangers | ✅ in the RPCs. ❌ P1–P3 (tables and the Bucks ID path). ⚠ Teens are *shown* adult strangers (X4): owner decision O3. |
| Global copy | ⚠ km text (P5) and the 10-digit phone match |

---

## 3. Options

Every option keeps these rules: Sync is the only connect verb, no person %, ↓ never shown, no live location, no phonebook upload, minors
never suggested to strangers and never ranked by behaviour, global copy. An option that bends one is marked **⚑**.

### 3a. A People group in Home search results (§6 #5: cards grouped by type, groups ordered by best match)

| # | Option | What the person sees (card) | Ranks on | Privacy gate | Backend | Size | Risks |
|---|---|---|---|---|---|---|---|
| A1 | **Parity of today's group** | Up to 3 cards: photo, name, Bucks ID, area · "N mutual", then Sync / Requested / Accept / Message + Profile. "Show N more". The group sits where its best match puts it. | `search_people` order. The group score is name **or** Bucks ID (exact 4, starts with 3, word starts with 2, contains 1). | as `search_people` | existing | S | none new. It only fixes X2 and X3. |
| A2 | **Better matching** (`search_people_v2`, additive) | same card, plus one reason line: "4 mutual · you both sync with Hill View Bakery" (counts only, no names beyond syncs) | Bucks ID exact › synced › server match score (word prefix › trigram) › mutual › shared page syncs | as `search_people`, plus P2's teen rule. Adults only for the shared-page reason. | new RPC + trigram index | M | Shared-page reasons can reveal follows. Show them only when both people follow the page publicly, as a count, never for minors. |
| A3 | **Person + their pages** | Under the person card, a small "Owner of Asha Tailoring" link when they own a LIVE business or skill page | as A1 | the page is public already; adults only | existing (`listings.owner_id`), or one column in A2 | S–M | Links a private person to a SKILL page whose location is a home (already blurred to 500 m). The owner should opt in. |
| A4 | **People by what they do** (Pro profile skills) | "People · Plumbing": Pro profile cards (name, headline, area), with Sync | text match on public Pro sections, then mutual | adults only, Pro profile public and `discoverable` on | new RPC over `pro_profiles` | M | Overlaps the Professionals group and can crowd out pages. Keep it after Professionals, or merge into it. |
| A5 | **Before typing: recent people** | "Recent" row of people you opened, kept on the phone | most recent | on-device only | none | S | none |
| ✗ | ⚑ "People near you" sorted by distance | — | home distance | — | — | — | Bends the no-location rule in spirit, and teens would be found by place. Don't. |
| ✗ | ⚑ "From your contacts" in search | — | — | — | would need a phonebook upload or hashes | — | Breaks the contacts rule. Don't. |

### 3b. People on the Explore page (§6 #4: Explore = posts recommended by your mutual connections, kind tabs; no new bottom tabs)

| # | Option | What the person sees (card) | Ranks on | Privacy gate | Backend | Size | Risks |
|---|---|---|---|---|---|---|---|
| B1 | **Author Sync chip on post cards** | On each Explore post from someone you don't sync with: the author line gets a small "Sync" chip (Requested after a tap). A page author gets the page's Sync. | the post's own order (unchanged) | hidden for minor authors and authors with `who_can_sync = NOBODY`. The server returns `can_sync`, never the age band. | `explore_v2` returns `author_id` and `synced` already. `can_sync` is one new column in an additive `explore_v3`, or a `can_sync(ids[])` RPC. | S–M | Sync spam. The existing `rate_syncs_per_hour` covers it. |
| B2 | **"People you may know" row inside All** (cold start only) | When you have fewer than 5 syncs: one horizontal row of up to 6 suggestion cards (photo, name, "N mutual" or nothing), with Sync and ✕ Not now, above the posts. It disappears once you have 5 syncs. | `suggest_people` (mutual, then home step) | as `suggest_people`; hidden for minor viewers (O3) | existing; "Not now" needs a small additive table + `dismiss_suggestion` (DISCOVERY §5.4) | S (M with Not now) | Explore stops being posts-only. It is a row inside All, not a tab, so §6 #4 holds. It needs the "Lives near you" fix first. |
| B3 | **"People your syncs recommend"** | A row: "Posts from Meera are recommended by 3 people you sync with", with Sync | count of *distinct synced adults* who ↑ the author's recent posts, ≥ 2 (never one) | adult authors with `discoverable` on; counts ≥ 2 only, no names | new additive RPC `people_recommended_by_syncs(lim)` over `post_votes` | M | Close to revealing votes. The ≥ 2 floor and no names keep it to the SOCIAL_WAVE rule. Fits §6 #4 well. |
| B4 | **People in Explore search** (Android parity with iOS) | the A1 cards above posts when text is typed in All | as A1 | as `search_people` | existing | S | none |
| B5 | ⚑ **A "People" kind tab** in Explore | a tab of people cards | A2 or B3 | — | new RPC | M | Adds an Explore tab beyond the locked list (All · Videos · Images · Files · Places · Products, plus Nearby). It is not a bottom tab, but it changes §6 #4, so it needs the owner. |
| B6 | ⚑ **"Active near you"**: authors of Nearby posts as a people row | — | post ↑ near you | — | new RPC | M | It turns Nearby posts into a list of people by place, and that is the P3 leak in a new form. Don't, or adults-only and never for minor viewers. |

---

## 4. Recommended first step (one PR, size S)

1. **Client parity for the People group (A1 + B4):** Android full Search orders People by best match (X2). Android Home scores the Bucks ID too (X3).
   Android Explore search shows People (X5). iOS hides people suggestions from minor viewers, to match Android cold start (X4, pending O3).
2. **Copy and dead ends:** replace "Lives near you" with nothing (or "N mutual") when there are no mutuals; wire `onFindPeople` in
   `SyncSuggestScreen` to Discover; change the `discoverable` label to "Let people find me in search and suggestions"; remove iOS
   `BackendDiscover.suggestPeople(at:)`; drop the km number from suggestion rows.
3. **Two additive backend fixes (new migration, the owner applies it):** `profile_by_code(code)` with the `search_people` rules, used by
   `syncWithCode` on both apps; `request_sync` refuses an adult → teen request without a mutual sync (a `settings` switch, default on).
   Scenario tests go in `supabase/tests/social_safety_scenarios.sql`.

Next, in size order: B1 (author Sync chip) → trigram index and `search_people_v2` (A2) → B2 with Not now → B3.
P1, P3 and P4 need a two-release plan: RPCs first, then narrower policies once old builds are gone.

---

## 5. Decisions for the owner

| # | Decision | Recommended | Alternative |
|---|---|---|---|
| O1 | Teens and Bucks IDs: may an adult stranger who knows a teen's Bucks ID send them a sync request? | No: mutual sync required (P2) | Allowed; the teen can ignore it (today) |
| O2 | Page follower lists (`listing_syncs`) | Counts public, names to the page team only (P3) | Public list |
| O3 | Should teens be *shown* adult strangers in People you may know? The server does this today; Android hides it in one place. | Teens see teens + people with a mutual sync only | Keep today's server rule and show them on both apps |
| O4 | Person ↓ counts readable by anyone (P4) | Revoke direct reads; only `person_trust` (≥ 5 votes) | Leave as is until person trust ships |
| O5 | A people row inside Explore › All (B2, B3) | Yes, as a row inside All; no new tab | A People kind tab (B5, changes §6 #4) |
| O6 | Reason lines that use page follows ("you both sync with X", A2) | Counts only, adults only | Leave them out |
| O7 | Link a person's card to their business or skill page (A3) | Owner opt-in per page | Always, since the page is public |
| O8 | Still open from SOCIAL_WAVE §2 #1: naming one synced recommender ("↑ Zeenath") | Show a name only at ≥ 2 recommenders | Keep single-name attribution for public ↑ |
| — | DISCOVERY_ALGORITHMS D1–D7 | Unchanged by this audit. Only D1 (personalised order) touches people, and `suggest_people` uses no behaviour. | — |
