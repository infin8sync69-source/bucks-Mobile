# Backend Phase 1b: social changes, under-18 rules, discovery D1–D7

Branch `claude/backend-phases-81f119`. Written 2026-12-02. **Applied to the live project** (`lboxctryrktwdsvywfqp`) on 2026-12-02 with the owner's go-ahead; what was checked before and after is in [APPLIED_2026-12-02.md](APPLIED_2026-12-02.md).
Spec: `docs/design/GLASS_REDESIGN_HANDOFF.md` §6a (B1–B5) and §6d (under-18s, D1–D7); `docs/DISCOVERY_ALGORITHMS.md` §11.

## What is verified and what is not

| Item | Status |
|---|---|
| Whole stack applies on a fresh PostgreSQL 16 + PostGIS and every suite passes | Database CI on this branch (see the last line of this file for the run) |
| New suites | `social_phase1b_scenarios.sql`, `discovery_phase1b_scenarios.sql` |
| Discovery Phase 0 golden set still passes with the D5 language hold | Yes, `search_golden_scenarios` (it releases the held languages in its own copy, because it measures the whole lexicon) |
| Facts about the live database used below | Read-only queries on 2026-12-02: the person-trust recount trigger is live, there are 0 person votes, discovery Phase 0 is **not** live, swarm Phase 1 **is** live, `listing_syncs` has 1,026 rows and no status column |
| Speed on real data, behaviour in the apps, push notifications for the new notice kinds | **Not verified** |

## Files, in `apply_all.sh` order

| File | Live? | What it is |
|---|---|---|
| `migrations/swarm_phase1.sql` (+ `functions/swarm-worker`, `docs/SWARM_PHASE1.md`) | **Already live since 2026-11-24.** Brought in from `origin/claude/swarm-phase1-d08178` so the repo matches the database; ordered after `content_screen.sql` as on prod. App code from that branch left out. | — |
| `migrations/search_quality2.sql`, `search_lexicon_learned.sql`, `discovery_log.sql`, `demand_loop.sql` | Not live. Brought in unchanged from `origin/feat/discovery-phase0` (search v1, logging, demand loop), with their suites and docs. App code from that branch left out. | Phase 1b depends on them (`search_trust`, `search_listings` v1, `search_lexicon`). |
| `migrations/social_phase1b.sql` | New | B1–B5, D1 switch, strict under-18 rules |
| `migrations/discovery_phase1b.sql` | New | `search_v2` (D1, D3, D4), D5 language hold |

Applying Phase 1b therefore also applies discovery Phase 0: **every app build in people's hands gets the new `search_listings` at once** (that was Phase 0's intent: same signature, better results).

## Functions the apps call

All need a signed-in user (`authenticated`). Unknown values for sort/kind/scope fall back to the defaults.

### Feed (B1, B2, D7)
| Function | Parameters | Returns |
|---|---|---|
| `feed_v2` | `p_sort text = 'NEWEST'` (`NEWEST` \| `RECOMMENDED`), `p_kind text = 'ALL'` (`ALL` \| `VIDEO` \| `IMAGE` \| `FILE`), `before timestamptz = null` (NEWEST paging: last row's `created_at`), `p_offset int = 0` (RECOMMENDED paging), `lim int = 30` (≤ 100), `p_days int = 30` (RECOMMENDED window, ≤ 365) | Same columns as `feed_synced`: `id, author_id, author_name, author_code, listing_id, listing_title, body, media, visibility, area, up, down, comments, my_vote, created_at, synced` |

Only me, people I sync with, and pages I sync with. RECOMMENDED orders by the Wilson lower bound of ↑/↓ (`search_trust`), then net votes, then newest.

### Explore (B3, cold start)
| Function | Parameters | Returns |
|---|---|---|
| `explore_v2` | `p_scope text = 'RECOMMENDED'` (`RECOMMENDED` \| `NEARBY` \| `POPULAR`), `p_kind text = 'ALL'`, `q text = null`, `lat, lng double precision = null`, `radius_m int = 10000` (500–50,000), `p_sort text = 'RECOMMENDED'` (\| `NEWEST`), `p_offset int = 0`, `lim int = 60` (≤ 100) | `explore()`'s columns + `reason text` (`SYNCED_RECOMMENDED` \| `SYNCED` \| `PUBLIC` \| `NEARBY` \| `POPULAR`) + `distance_m double precision` |
| `popular_pages_near` | `lat, lng`, `radius_m int = 15000`, `kinds text[] = null`, `lim int = 20` (≤ 60) | `id, kind, title, category, area, photo_url, trust_up, trust_down, distance_m` |

- NEARBY: Public and Local posts within the radius, last 30 days, from people and pages I don't sync with. Needs `lat, lng`.
- POPULAR: the NEARBY pool with at least one ↑, best first. "Popular near you": the app calls it when RECOMMENDED has no row with `recommenders > 0`. A post a sync of mine voted up keeps the label `SYNCED_RECOMMENDED` even here; only posts no sync voted on say `POPULAR`.
- RECOMMENDED: today's Explore. Adults with personalised order on get today's order (synced ↑ count, then newest); everyone else, and the other scopes, get Wilson × one-week half-life.
- `popular_pages_near` never returns my own pages, pages I sync with, blocked owners or screened pages. The labels "Popular near you" / "not from your syncs" are the app's.

### Sync (B4)
| Function | Parameters | Returns |
|---|---|---|
| `my_social_prefs` | — | `sync_auto_accept boolean, personalise boolean, can_change boolean` (false for under-18s) |
| `set_social_prefs` | `p_sync_auto_accept boolean = null`, `p_personalise boolean = null` (null keeps) | same row; raises `this setting is off for people under 18` if a minor turns either on |
| `request_sync` (changed) | `p_other uuid` | `'ACCEPTED'` or `'PENDING'` (accepted at once when the other person auto-accepts and neither is under 18) |
| `sync_page` | `p_listing uuid` | `'ACCEPTED'` or `'PENDING'` |
| `unsync_page` | `p_listing uuid` | void (leaves, or withdraws a waiting request) |
| `page_sync_state` | `p_listing uuid` | `'ACCEPTED'` \| `'PENDING'` \| `'NONE'` |
| `my_page_sync_requests` | — | `listing_id, title, kind, photo_url, requested_at` |
| `page_sync_requests` (owner/admin) | `p_listing uuid`, `lim int = 50` | `profile_id, name, short_code, photo_url, area, requested_at` (empty for anyone else) |
| `respond_page_sync` (owner/admin) | `p_listing uuid, p_profile uuid, p_accept boolean` | `'ACCEPTED'` \| `'DECLINED'` |
| `set_page_sync_approval` (owner/admin) | `p_listing uuid, p_mode text` (`AUTO` \| `MANUAL`) | the mode; AUTO accepts everyone waiting |

New columns: `user_settings.sync_auto_accept` (default false), `user_settings.personalise` (default true), `listings.sync_approval` (default `AUTO`, today's behaviour). New table `listing_sync_requests` (readable by the requester and the page's team). New in-app notice kinds: `SYNC_AUTO`, `PAGE_SYNC_REQUEST` (route `page_sync/<listing>`), `PAGE_SYNC_ACCEPTED` (route `listing/<listing>`).

### Person trust (B5)
| Function | Parameters | Returns |
|---|---|---|
| `person_trust` | `p_profile uuid` | `up int, down int, votes int, pct int` (null below `person_trust_min_votes`, default 5), `shown boolean` |
| `rate_buyer` (shop owner/admin) | `p_order uuid, p_vote int (±1), p_comment text = '', p_reason text = null` (needed for ↓: `LATE`, `QUALITY`, `PRICE`, `BEHAVIOUR`, `SAFETY`, `OTHER`) | void; order must be DELIVERED and under 30 days old; once per order |

`rate_rider` (driver rates the customer) is unchanged. Show a person's "N% recommend" only when `shown`.

### Search (D1, D3, D4)
| Function | Parameters | Returns |
|---|---|---|
| `search_v2` | `search_listings`' parameters (`q, lat, lng, radius_m = 10000, kinds = null, lim = 40, services = null`) + `p_open_now boolean = false` | `search_listings`' columns + `section text` (`LOCAL` \| `SHIPS`), `synced_recommenders int`, `personalised boolean`, `rank int`, `why text[]` (`PRODUCT:<item>`, `NEAR:<km>`, `RECOMMENDED:<n>`, `SYNCED:<n>`, `OPEN_NOW`, `SHIPS`) |

LOCAL rows always come before SHIPS rows (D3). Inside a section the order is `search_listings`' order; with personalised order on, each adult I sync with who recommended a page lifts it 2 places, at most 6 (D1). `p_open_now` keeps pages whose owner has them switched on (`listings.online`); free-text hours are not parsed (D4).

### Staff only
| Function | Parameters | Returns |
|---|---|---|
| `lexicon_release_lang` | `p_lang text` (`kn`, `hi`, `ta`, `te`, `ml`, `mr`, `kn-Latn`, `ta-Latn`, `te-Latn`, `ml-Latn`, `mr-Latn`), `p_reviewer text` | rows released (D5) |

### Unchanged signatures whose behaviour changed
`explore()` (now answered by `explore_v2`), `for_you()`, `for_you_named()`, `suggest_listings()`, `product_ratings_summary()`, `feed()` (only through the switch below), `request_sync()`.

## Decisions D1–D7: where each one lives

| # | Server part | Where |
|---|---|---|
| D1 | Switch `user_settings.personalise`; `personalised_for()`; used by `search_v2`, `explore_v2`, `suggest_listings` | social_phase1b, discovery_phase1b |
| D2 | Logging under the analytics switch | Already in `discovery_log.sql`, **stricter than the decision**: under-18s, unknown ages and opted-out people are not logged at all (the decision allowed counting them without text or identity). Left as built. |
| D3 | `search_v2.section` | discovery_phase1b |
| D4 | Online is already a later key in `search_listings` v1; `p_open_now` filter | discovery_phase1b |
| D5 | Seed words outside English (`en`) and Hinglish (`hi-Latn`) held as `proposed` until `lexicon_release_lang` | discovery_phase1b |
| D6 | `demand_report`, `discovery_report` refuse non-staff | Already in Phase 0; unchanged |
| D7 | `feed_v2` defaults to NEWEST | social_phase1b |

## Under-18 rules (strict) and how they are enforced

| Rule | Enforcement |
|---|---|
| Their votes never count | `posts.up/down`, `listings.trust_up/down`, `profiles.trust_up/down` and `product_ratings_summary` counts leave out voters whose band is CHILD or TEEN. Every "N people you sync with recommended" (`explore`, `explore_v2`, `for_you`, `for_you_named`, `suggest_listings`, `search_v2`) leaves them out and never names them. Votes are kept; a minor still sees their own arrow. When a band is first recorded or changed, everything that person voted on is recounted. Applying the migration recounts every counter that has a minor's vote. |
| Sync auto-accept off, can't be turned on | `set_social_prefs` refuses; the settings guard forces it off on every write; `request_sync` ignores it when either side is a minor (an adult who auto-accepts still has to approve a minor's request by hand). |
| No personalised ranking | `personalise` forced off; `personalised_for()` returns false for minors whatever is stored. |
| Never shown to strangers in Explore Nearby | `explore_v2` (all scopes, and so `explore()`) leaves out a minor's posts unless the viewer syncs with them or with their page. |

## Risks and things to know before applying

1. **Discovery Phase 0 comes with it** (see above). Its own risks are in `docs/DISCOVERY_ALGORITHMS.md` §10 and `docs/RANKING_CHANGELOG.md`.
2. **D5 removes words that Phase 0 would have added**: Kannada, Tamil, Telugu, Malayalam and Marathi (script and Latin letters) and Hindi script stop matching until released. "doodh", "sasta" (Hinglish) keep working. Words carried over from a live `search_synonyms` table are tagged `en` and stay live; words written into the seed lists under a held language tag stop.
3. **Page sync approval and older builds**: older builds insert into `listing_syncs` directly. For a MANUAL page that insert now becomes a request and writes nothing, so the old app shows "Sync" again after a refresh. Pages default to AUTO, so nothing changes until an owner picks MANUAL.
4. **`feed()` is unchanged** while `feed_legacy_public = 1`. Set it to 0 (`update settings set value = 0 where key = 'feed_legacy_public'`) to make older builds' Feed synced-only too; they then have no other place for nearby posts.
5. **`explore()` changes for everyone**: minors' posts disappear for strangers, minors' votes leave the counts, and under-18 viewers (and adults who switch personalisation off, once an app offers it) get Wilson × freshness instead of "synced ↑ first".
6. **One-time recount** on apply: posts, pages and people that have a vote from a minor get smaller counts.
7. **`settings_of` was rewritten** (it built its default row by column position, which breaks when `user_settings` gains a column). Every function that reads settings goes through it.
8. **Age bands never move on their own** (existing behaviour, not changed here): a TEEN stays TEEN after turning 18 until staff update `profile_safety`. Under the new rules their votes keep not counting until then. Worth a follow-up (a nightly band update).
9. **Unknown ages count as adults** for votes and personalisation, as `suggest_people` already does. Discovery logging treats them as not-adults.
10. **Push**: the new notice kinds are written to `notifications` (the bell). The `notify` Edge Function was not changed, so no phone push for them.
11. **`rate_buyer` gives shops a new way to vote on people.** It needs a delivered order under 30 days old; one vote per order per page team.

## How to apply (owner's go-ahead needed)

`supabase/apply_all.sh` with the production `DATABASE_URL` (it runs the whole stack in one transaction). Then `supabase/tests/catalog_assertions.sql` and `supabase/launch_checklist.sql`.

## CI

Database CI, workflow_dispatch on this branch: https://github.com/infin8sync69-source/bucks-Mobile/actions/runs/46835894718, conclusion **success**:
`social_phase1b_scenarios` 67 ok, `discovery_phase1b_scenarios` 19 ok, `search_golden_scenarios` 229 ok, `catalog_assertions` 23 ok, every other suite 0 fail.
