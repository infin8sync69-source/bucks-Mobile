# Social wave 1: backend contract for the apps

What `supabase/migrations/social_wave.sql` gives the Android and iOS apps for Briefs 1–3 of [SOCIAL_WAVE.md](SOCIAL_WAVE.md). Briefs 4
(Scam Shield) and 5 (UI polish) need no backend. Tests: `supabase/tests/social_wave_scenarios.sql`.

## Switches (table `settings`, readable by signed-in users; all start at 0)

| Key | Turns on | While 0 |
|---|---|---|
| `social_cards_on` | cards in chat messages and comments (also needed by Plans) | a card is refused with detail `BK_FEATURE_OFF` |
| `post_saves_on` | Save | `save_post(…, true)` refused; unsaving always works |
| `share_to_moment_on` | Moments with `post_id` | refused |
| `social_asks_on` | posts with `is_ask = true`, `ask_suggestions` | ask refused; suggestions empty |
| `chat_plans_on` | `create_plan` | refused |
| `ask_min_sync_up` | Syncs' ↑ needed before a page is suggested for an ask (never under 2) | — |

An app hides a feature while its switch is 0. Refusals for a switch that is off always carry `BK_FEATURE_OFF`.

## Cards (Brief 1)

- Send: insert into `messages` (or `post_comments`) as today, with `card = {"kind": k, "id": uuid}`. The kind is one of `listing`, `item`, `job`, `post` or `plan`, and no other keys are allowed. `body` must be readable fallback text with a link: older builds and push previews show it. The server lower-cases the id, refuses anything the sender can't see, and rate-limits sends (`rate_card_per_hour`).
- Show: `resolve_cards(jsonb)` takes up to 100 `{kind, id}` per call (one call per screen). It returns `kind, id, state, title, subtitle, thumb, price, currency, route, up, my_vote`:
  - `state` is `OK`, `SOLD_OUT`, `CLOSED` or `UNAVAILABLE`. For `UNAVAILABLE`, every other column is null: show "No longer available".
  - `thumb` is a storage path (post media in `posts`) or a photo URL (pages and items), as elsewhere.
  - `route` is `listing/<id>[?item=<id>]`, `job/<id>`, `post/<id>` or `chat/<conversation>?plan=<id>`.
  - `up` is the public ↑ count. ↓ is never returned. `my_vote` is the viewer's own vote on a post (for the inline ↑).
- A sent card can't be changed. Deleting the message clears it.

## Save and Share to Moment (Brief 1)

- `save_post(post, on default true) → boolean` (saved now?). `my_saved_posts(lim, before) → (post_id, saved_at)` lists only posts you can still see. The app loads the posts by id.
- Share to Moment:
  - The phone draws the sticker card (full photo or compact quote, on the sampled gradient) into the Moment's image.
  - It then inserts the Moment as today, plus `post_id`. Only `PUBLIC` posts qualify.
  - Old builds just see the image. New builds show "View original post", which opens `post/<post_id>`.
  - The post's author gets a `MOMENT_SHARE` notification.
  - The Moment disappears for everyone once the post is no longer public, or no longer visible to that viewer.

## Ask my Syncs (Brief 2)

- Ask: insert a post with `is_ask = true`. The audience is the post's visibility. An ask can't be turned back into a normal post, or the reverse.
- `ask_state(uuid[]) → (post_id, solved_comment_id, answers)` returns only the asks among the ids, because `feed_v2` has fixed columns.
- Answer: a comment with an optional `card` (not `plan`).
- `ask_answers(post)` returns the solved answer first, then by `syncs_up` (how many of the viewer's Syncs, adults only, ↑ what the card points at; a count, never names), then `up`.
- `mark_solved(post, comment | null)` is for the asker only.
- `ask_suggestions(q, lat, lng)` returns up to 5 pages that at least 2 of your Syncs recommended. Show them above the answers and on an empty search.
- Ask alerts:
  - Opt-in: `user_settings.notify.asks = true`.
  - Kind `ASK`, at most one a day per person.
  - They reach only the asker's Syncs.
  - "Tell me when one joins" stays `want_notify`.
- Comments are content-screened now. A screened comment is seen only by its author and staff, and nobody is notified.

## Plans (Brief 3)

- `create_plan(conversation, title, options jsonb, fallback text) → plan id`:
  - Direct and group chats only.
  - 1–3 options of `{"place", "at", "listing_id"?, "lat"?, "lng"?}`, where `at` is still to come. These describe a place, never a person's position.
  - Pass `fallback` with local times (the server can't know the time zone). Without it the server writes one without times.
  - It posts the plan card message itself.
- `reply_plan(plan, choice)`: `0–2` picks an option, `-1` means "Can't".
- `cancel_plan(plan)`: the creator only.
- `plan_view(plan)`: the plan plus `replies [{profile_id, name, choice}]` and `my_choice`.
- Realtime: `chat_plans` and `chat_plan_replies` are in `supabase_realtime`, and row-level security limits both to current members. Leaving the chat ends access at once.
- "Book auto there" only pre-fills the ride screen. Reminders are local notifications on the phone.

## Reports and deletion

- There are no new report kinds:
  - A plan is reported as its `MESSAGE`; staff removing the message makes the plan unavailable.
  - An answer is reported as a `COMMENT`.
  - An ask is reported as a `POST`.
- `delete_my_account` removes saves, plan replies and the person's plans. Their messages' cards are cleared along with the messages.

## Applying to live

- The live project does not run `main`'s files as-is. Apply `social_wave.sql` by hand, and first compare each function this wave changes with its live version:
  - `guard_message` and `can_see_moment` (schema.sql)
  - `note_comment` (interactions.sql)
  - `push_notify` (push.sql)
  - `rescreen_one`, `rescreen_all` and the comment trigger/policy (content_screen.sql)
  - `delete_my_account` (dispatch.sql)
- The owner does this.
