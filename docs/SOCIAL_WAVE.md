# Bucks Social Wave: Unified Agent-Ready Build Spec

**Baseline:** `infin8sync69-source/bucks-Mobile` (Android, iOS, Supabase) at commit `c8b33c3`  
**Strategy:** Combine utility-first social primitives (Chat Cards, Ask my Syncs, Plans, Scam Shield) with frictionless internal circulation (Post → Inline Chat, Post → Moment) and soft-launch visual polish—without changing core architecture or breaking E2EE readiness.

---

## 1. Executive Summary & Wave Overview

| Wave | Brief / Feature | What a Person Does | Size |
| :--- | :--- | :--- | :--- |
| **Wave 1** | **Brief 1: Chat Cards & 2-Zone Share** | Sends a post, shop, product, or job to a Sync in 1 tap (inline chat) or shares a Public post to their **Moment**; recipients act directly from the card. | M–L |
| **Wave 1** | **Brief 2: Ask my Syncs** | Asks *"who fixes ACs?"* or pan-India questions and gets real Bucks pages/items/posts back, ranked by Sync `↑` trust. | M |
| **Wave 1** | **Brief 3: Plans** | Picks a place and time in a chat; members RSVP and each person can pre-fill their own ride. | M |
| **Wave 1** | **Brief 4: Scam Shield** | Gets a quiet, on-device warning about OTP, UPI PIN, and phishing tricks in incoming chats. | S |
| **Wave 1** | **Brief 5: Soft-Launch UI Polish** | Fixes avatar fallbacks, label truncation, Explore chip clutter, heavy comment bars, floating nav bleed-through, and empty-supply states. | S–M |
| **Wave 2** | **Translate** | Reads posts, comments, and private chats in their own language (on-device for private chats). | M |
| **Wave 2** | **Encrypted Calls, then Chats** | LiveKit frame encryption for calls, then OpenMLS (RFC 9420) for chats. | L |
| **Wave 3** | **Group Order, Trust Paths, Work Passport** | Deferred behind feature flags (`default 0`) until network density and payment handling justify them. | L |

---

## 2. Pre-Flight Checks & Open Owner Decisions

### Check Before Building
* **SIM Binding:** Government deadline for major app-based messaging services was 31 December 2026 (with a phased path for existing users). Confirm with legal counsel whether Bucks chat is covered.
* **3-Hour Takedowns:** Since February 2026, certain lawful orders must be acted on within 3 hours. Every new content type must have a report path and quick staff removal.
* **Under-18s (DPDP):** Verifiable parental consent duties apply from 13 May 2027. Current guardian consent is self-declared; keep minors out of behavioral ranking and gated by `a1_guardian`.
* **iPhone Background Push:** `docs/PARITY.md` notes background push still requires a `notify` redeploy and an APNs key. Asks, Plans, and Share-to-Moment pings are weak without it—prioritize fixing APNs first.

### Owner Sign-Off Decisions (Resolve Before Plan Approval)
1. **`↑` Attribution vs. Locked Privacy Rule:** `SOCIAL_AND_ALGORITHMS_AUDIT.md` (Section 6) currently forbids revealing a single person's vote in a new place (requiring ≥2 people for counts and ≥3 for Hop-2 trust paths), whereas Explore currently displays `↑ Basheer recommended`. Decide whether **Public `↑` endorsements** are explicitly allowed to show single-person attribution (while keeping `↓` strictly private), or whether Hop-2 propagation stays behind a `default 0` switch until Wave 3.
2. **SIM Binding:** Does SIM binding apply to Bucks chat?
3. **Chat Reactions:** Keep `↑` only inside chat cards/messages, or allow lightweight emoji reactions?
4. **Ask Bucks Tool:** Should Ask Bucks get a read-only *"who do my Syncs use?"* tool (previously out of scope in the 1 Dec design handoff)?
5. **iOS Translation:** Add CocoaPods for ML Kit on iOS, or stay Hindi-only via Apple's native Translator (SwiftPM)?

---

## 3. Agentic Workflow & Guardrails

### How to Run
1. Save this spec as `docs/SOCIAL_WAVE.md`.
2. Add the three agent files below (`CLAUDE.md`, `.claude/settings.json`, `.claude/agents/reviewer.md`).
3. Keep live credentials (Supabase access token, DB password, service-role key, signing keys) out of agent sessions, and protect `main`.
4. Start with `claude --permission-mode plan`, paste the Kickoff Prompt, and approve the plan before any code is written.

### Kickoff Prompt
```text
You are the integrator for the Bucks social wave (Android, iOS and Supabase in this repo).

Goal: build Wave 1 of docs/SOCIAL_WAVE.md (Brief 1: Chat cards & 2-Zone Share/Moment reshare, Brief 2: Ask my Syncs, Brief 3: Plans, Brief 4: Scam shield, Brief 5: Soft-launch UI polish) so people do more together on Bucks today—even with sparse business/gig supply—while every interaction can cleanly end in an order, ride, hire, or Sync.

What the code won't tell you:
- Early soft-launch scale (~16 real people, ~11 real pages as of 1 Dec 2026) and open pan-India. Every feature must feel useful with 1–10 people. Anything requiring density stays behind a switch set to 0.
- Locked product rules: docs/design/GLASS_REDESIGN_HANDOFF.md section 1 and docs/design/SOCIAL_AND_ALGORITHMS_AUDIT.md section 6. If this spec conflicts with them or with the code, stop and flag it.
- Direct and group chats will be end-to-end encrypted. Nothing new may depend on the server reading private chat bodies.

How to work:
1. Read CONTRIBUTING.md, docs/PARITY.md, docs/SOCIAL_WAVE.md, and open branches. (Use docs/FEATURE_CONTRACT.md only for its shared-file list and state-class pattern, not its paths or commit footer.)
2. In plan mode, present: the plan per brief, the schema and RPC contract, file ownership per workstream, and risks. Wait for approval.
3. Open `db/social-contract` (migrations and `_scenarios.sql`) first. Wait until merged and applied.
4. Build Brief 1 alone. Then build Briefs 2, 3, 4, and 5 in parallel (one subagent and worktree each). Subagents add new files and report wiring lines; only the integrator edits shared files.
5. Before each PR, run all checks in CLAUDE.md and have the `reviewer` agent audit the diff against the brief. Fix real gaps.
6. Use the PR template. Under "Verified", paste exact commands and results, and note anything you could not run.

Stop and ask before: touching the live project, deploying a function, merging to main, adding an SDK or paid service, changing a locked rule, or writing any cryptography.
```

### Required Agent Setup Files

#### `CLAUDE.md`
```markdown
# Bucks: what the code won't tell you

## Checks (run what you touched and show the output)
- Backend: `bash supabase/tests/run_all.sh` (throw-away Postgres with PostGIS, never the live project)
- Android: `./gradlew assembleDebug testDebugUnitTest`
- iOS: `cd ios && swift build && swift test --no-parallel`
- Both apps: `scripts/hygiene.sh`

## Rules
- Released apps stay installed for weeks: backend changes are additive only.
- `delete_my_account` keeps the profile row, so SQL cascades don't fire. Delete new user data explicitly in `dispatch.sql`.
- A model may propose; a person confirms. No agent books, pays, sends, or posts.
- Ratings are up/down (`↑` / `↓`) only. The connect verb is "Sync". Same copy on both apps.
- No live location outside trip screens and trip safety links.
- Contacts remain 100% on-device; never hash or upload device phonebooks.

## Gotchas
- A merge to `main` can publish an Android tester build.
- Only the owner applies migrations to the live project and deploys functions.
```

#### `.claude/settings.json`
```json
{
  "permissions": {
    "deny": [
      "Bash(*supabase db push*)",
      "Bash(*supabase functions deploy*)",
      "Bash(*supabase secrets*)",
      "Bash(*gh workflow run*)",
      "Bash(*gh pr merge*)",
      "Bash(git push origin main*)"
    ],
    "ask": ["Bash(git push *)"]
  }
}
```

#### `.claude/agents/reviewer.md`
```markdown
---
name: reviewer
description: Reviews a finished brief before its pull request is opened.
tools: Read, Grep, Glob
---
You did not write this code. Compare the changed files with the brief in `docs/SOCIAL_WAVE.md`.
Check every "Done when" line, row-level security, what a blocked user, a non-member, and a minor can see, and what an old app build shows.
Report only gaps that affect correctness, privacy, or safety, with file and line. Skip style.
```

---

## 4. Universal Rules for Every Brief

* **Server as Source of Truth (E2EE-Ready):** Shared items are stored *only* as `{kind, id}` references and resolved when viewed so price, stock, and visibility can never be stale or forged—and so the same payload works inside OpenMLS encrypted bodies later.
* **Backend Hygiene:** Follow `CONTRIBUTING.md`: one definition per function, idempotent migration, RLS policies, `apply_all.sh`, and a `_scenarios.sql` test file.
* **Safety & Compliance Hooks:** Every new user-written surface must attach the `a1_guardian` trigger, enforce `blocked_between`, pass through the content screen, register a report kind (`report_more_kinds.sql`), enforce rate limits (`rate_hit` or `rate_guard`), and clean up user data explicitly in `delete_my_account` (`dispatch.sql`).
* **Privacy & Minors:** Never reveal a single person's vote in a new place unless explicitly approved in Section 2. Keep `↓` (Not Recommend) counts strictly private. Keep minors out of behavioral ranking.
* **Feature Switches & Parity:** Every new feature ships behind a settings switch (`default 0`). Old app builds must render readable fallback text. Android and iOS ship together or log a `docs/PARITY.md` row.
* **No New Tabs:** Preserve the existing 5-tab navigation (`Home`, `Feed`, `Services`, `Explore`, `You`) and existing confirmation/biometric rules.

---

## 5. Wave 1 Detailed Briefs

### Brief 1: Chat Cards, 2-Zone Share Drawer & Share-to-Moment *(Build First, Alone)*
*Briefs 2 and 3 reuse the card contract, and this brief touches `ChatScreen.swift`, `CloudSocialScreens.kt`, and `schema.sql`.*

* **Backend Contract:**
  * Add nullable `messages.card jsonb` holding strictly `{ "kind": ..., "id": ... }` enforced by a `CHECK` constraint. Allowed kinds: `listing`, `item`, `job`, `post`, `plan`.
  * Add batched RPC `resolve_cards`: returns title, current price/state, thumbnail, and action. Enforces `can_see_post`, `blocked_between`, and content screening; returns `"unavailable"` instead of an error.
  * Update `guard_message`: sender cannot mutate `card` after sending; deleting a message clears `card`.
  * Always write a readable fallback `body` with a deep link for old builds and push previews.
  * Deep links: extend beyond `/join` to content paths and replace placeholder `assetlinks.json` and `apple-app-site-association` on `bucks.app`.
* **2-Zone Bucks Share Drawer (Replaces Raw OS Share on Feed/Pages/Jobs):**
  * **Zone 1 (Top — 1-Tap Inline Chat Send):** Horizontal row of 6–8 frequent Syncs and active Group Chats (real avatars) + quick search. Tapping recipients reveals an inline `"Add a note..."` input and `Send` button—no screen transition.
  * **Zone 2 (Bottom — Action Strip):**
    * **Add to Moment** (only on `Public` posts).
    * **Save** (bookmark).
    * **Share Externally** (OS share sheet with Bucks link).
* **Interactive Chat Card Bubble:**
  * Render inside `CloudSocialScreens.kt` and `ChatScreen.swift` with author/page, thumbnail, live resolved state, and an action button opening the existing screen (rides pre-fill only). For `post` cards, include an inline `↑` button right on the card.
* **Share Post to Moment Flow (Additive on Existing Moments):**
  * Tapping *Add to Moment* drops the `Public` post as a centered rounded sticker card over an auto-sampled soft gradient canvas.
  * Tapping the card toggles **Full Photo Card** vs. **Compact Quote Card**; users can add short overlay text.
  * Viewers tapping the embedded card see `"View original post"` → lands on the post with a 1-tap `Sync` button if not yet Synced.
  * Trigger a reciprocity notification to the original author (`"[Name] shared your post to their Moment"`).
* **Done When:** Non-members, blocked users, and screened pages resolve to `"unavailable"`; sender cannot edit a sent card; an older card reflects updated price/state; old builds show readable text; private/Syncs-only posts cannot be shared to Moments; `a1_guardian` and `delete_my_account` scenarios pass.

---

### Brief 2: Ask my Syncs *(Parallel after Brief 1)*
*Reuses `posts` and `post_comments` so feed, reports, consent gate, and account deletion apply automatically.*

* **Backend Contract:**
  * Add `posts.is_ask`, `posts.solved_comment_id`, and `post_comments.card` (same `{kind, id}` shape and edit guard as Brief 1).
  * Add content screening to `post_comments` (currently missing).
  * Because `feed_v2` returns fixed columns, add a small lookup RPC for ask state.
* **UX & Ranking:**
  * Compose by typing or existing mic; audience inherits post visibility.
  * Answers consist of an optional card (page, item, job, or post) + note.
  * Above answers, surface matching pages (`search_listings`) already `↑` by at least 2 of the asker's Syncs.
  * Sort answers by how many of the asker's Syncs `↑` that page/item, then existing trust score.
  * Asker can mark one answer **Solved**. If unanswered, offer existing `"Tell me when one joins"` (`want_notify`). Empty search results also offer `"Ask my Syncs"`.
  * Push alerts are opt-in, capped at 1 ask alert per person per day.
* **Done When:** Audience, block, minor, rate-limit, comment-screening, report, and deletion scenarios pass; no response leaks an individual vote against locked rules.

---

### Brief 3: Plans *(Parallel after Brief 1)*
* **Backend Contract:**
  * Add `plans` (conversation, title, up to 3 place-and-time options) and `plan_replies`, readable strictly by current conversation members with realtime updates.
  * Attach `delete_my_account` cleanup and readable fallback message text for old builds.
* **UX:**
  * Rendered in chat via Brief 1's `plan` card. Members pick an option or `"Can't"`.
  * `"Book auto there"` pre-fills the ride screen for that person only (never auto-books).
  * Reminders use local on-device notifications for members who replied yes (no server cron, accurate per time zone).
* **Done When:** A user who leaves the group immediately loses access; nothing books itself; old builds show readable text.

---

### Brief 4: Scam Shield *(Parallel after Brief 1)*
* **On-Device Detection Only (Zero Network Calls):**
  * Scans incoming chat messages locally for: OTP/PIN requests, `upi://pay` links and UPI IDs, *"enter your PIN to receive money"* phrasing (UPI P2P collect requests ended Oct 2025; receiving money never requires a PIN), and shortened/look-alike links.
  * Covers English, Indian scripts, and romanised spellings.
  * Port patterns from `supabase/functions/assistant/redact.ts` and maintain **one shared test-vector file** executed by both Kotlin and Swift unit tests.
* **UX:**
  * Renders a quiet warning banner with `Block` and `Report` actions. Never auto-blocks or uploads message text.
* **Done When:** All shared test vectors pass on both Android and iOS; ordinary payment chat is not falsely flagged; zero network calls are made by the detector.

---

### Brief 5: Soft-Launch UI & Layout Polish *(Parallel after Brief 1 — Client-Only)*
*Purely additive native UI refinements addressing friction spotted in live soft-launch screens—zero schema changes.*

1. **Global Avatar Hydration:** Fix fallback to grey initials (`SD`) on top-left headers, Feed cards, Profile composer, and Moments tiles so real user profile photos render consistently everywhere.
2. **Feed Card Cleanup:**
   * Fix `Your mome...` label truncation under the first Moments tile (`Your Moment` or `You`).
   * Replace the full-height grey `"Add a comment"` input pill on every Feed card with a slim 1-line top comment preview / tap-to-comment row (~50px saved per card).
   * Balance the action bar: show live `↑` and comment counts (keeping `↓` count hidden; tapping `↓` softly collapses the post with a 3s `"Not recommended · Undo"` bar) and place **Save** beside the new **Send** icon.
3. **Explore Decluttering:**
   * Collapse the 2 stacked rows of 7 filter pills (`All`, `Nearby`, `Videos`, `Images`, `Files`, `Places`, `Products`) into a **single horizontally scrollable row**.
   * Shorten clipped recommendation pills (`↑ Zeenath recom...` → `↑ Zeenath` or `↑ Zeenath +2`).
   * When local business/product inventory is sparse, prioritize active human posts and people to Sync higher on Explore.
4. **Services & Profile Polish:**
   * Remove the redundant top-right magnifying glass icon on `Services` (sits above a full-width search bar) and add clean vector icons to `Auto`, `Cab`, and `Send parcel` cards.
   * Update Profile composer placeholder from `"What's happening nearby?"` to pan-India-friendly copy (`"Share a post, question, or recommendation..."`).
   * Add a subtle vertical bottom-edge fade gradient behind the floating glassmorphic bottom nav bar so scrolling text does not collide sharply behind it.
* **Done When:** Both iOS and Android pass `scripts/hygiene.sh` and unit/build checks, avatars render consistently across all 5 tabs, and no labels truncate on standard iPhone/Android widths.

---

## 6. Waves 2 & 3 (Deferred Roadmap)

### Wave 2: Translate & End-to-End Encryption
* **Translate:** `"Translate"` on posts, comments, and messages with original 1 tap away (private chats translated strictly on-device). Android uses ML Kit (Hindi, Kannada, Tamil, Telugu, Marathi, Gujarati, Bengali, Urdu—no Malayalam yet); iOS ships Hindi first via Apple Translator (iOS 17+ availability check) with a `PARITY.md` row. Native speaker verifies 30 real messages before enabling any language.
* **Encrypted Calls, then Chats:** LiveKit frame encryption (`docs/E2EE_ARCHITECTURE.md` §4), followed by OpenMLS (RFC 9420) for chats after human security review and legal advice on traceability.

### Wave 3: Scale-Gated Features (`default 0`)
* **Group Order:** Shared cart for one shop with server-computed shares and UPI push links to host (wait for solid payment handling).
* **Trust Paths:** `"3 people your Syncs know recommend this"` (counts ≥3, computed nightly; suggested switch-on when median active user has ≥5 Syncs).
* **Work Passport:** Completed jobs and `↑` count as a W3C Verifiable Credential (wait for verifier demand).