# Social wave 1: backend contract for the apps

What `supabase/migrations/social_wave.sql` gives the Android and iOS apps for Briefs 1–3 of [SOCIAL_WAVE.md](SOCIAL_WAVE.md). Briefs 4
(Scam Shield) and 5 (UI polish) need no backend. Tests: `supabase/tests/social_wave_scenarios.sql`.

## Switches (table `settings`, readable by signed-in users; all start at 0)

| Key | Turns on | While 0 |
|---|---|---|
| `social_cards_on` | cards in chat messages and comments (plan cards follow `chat_plans_on` instead) | a card is refused with detail `BK_FEATURE_OFF` |
| `post_saves_on` | Save | `save_post(…, true)` refused; unsaving always works |
| `share_to_moment_on` | Moments with `post_id` | refused |
| `social_asks_on` | posts with `is_ask = true`, `ask_suggestions` | ask refused; suggestions empty |
| `chat_plans_on` | `create_plan` | refused |
| `scam_shield_on` | the Scam Shield warning under incoming chat messages (checked on the phone only; no backend) | no banner. There is no row on live yet: insert one with value 1 to turn it on |
| `translate_on` | Social wave 2, Translate: the master switch for "Translate" on posts, comments and chat messages (on the phone only; no backend) | no Translate anywhere. There is no row on live yet |
| `translate_en`, `translate_hi`, `translate_kn`, `translate_ta`, `translate_te`, `translate_mr`, `translate_gu`, `translate_bn`, `translate_ur` | one language each, as the source or the target of a translation; both sides of a pair must be on. iOS reads only `translate_en` and `translate_hi` (Hindi first). There is no Malayalam switch: ML Kit has no Malayalam model | that language is never offered. Turn one on only after a native speaker has checked 30 real messages translated from and into it |
| `call_e2ee_on` | frame encryption of 1:1 voice and video calls (`call_media_keys.sql`, docs/E2EE_ARCHITECTURE.md §4.1) | `offer_call_key` returns `stored: false` and calls connect unencrypted as before. There is no row on live yet: insert one with value 1 to turn it on |
| `nudity_flags_on` | nudity reports and chat media bans (`nudity_flags.sql`, below): the blur, Report nudity, the ban notice, and the server counting reports and enforcing bans. A missing row is off | no blur, no Report nudity; `report_nudity` refused with `BK_FEATURE_OFF`; nothing counted or enforced |
| `chat_e2ee_on` | end-to-end encrypted direct chats (chat_e2ee.sql, docs/E2EE_ARCHITECTURE.md): phones register keys and new direct chats between two new-build users are encrypted | no registration and no new encrypted chats; phones send readable text even in a chat encrypted earlier (kill switch). There is no row on live until chat_e2ee.sql is applied; it adds one with 0. Stays 0 until the security review |
| `ask_min_sync_up` | Syncs' ↑ needed before a page is suggested for an ask (never under 2) | — |

An app hides a feature while its switch is 0. Refusals for a switch that is off always carry `BK_FEATURE_OFF`.

## Translate (social wave 2)

No backend: no migration, function or table. The apps read the switches above with the others (a missing row is off) and translate on
the phone only, with Google ML Kit on Android and Apple's Translation framework on iOS 18+. Nothing is sent to a server, written to disk
or logged: translations are cached in memory for the session. The action shows only when the master switch and both languages'
switches are on, the detected source differs from the target (the app's chosen language, else the phone's), and the text is not a
card, a deleted or a call message. Models (about 30 MB per language) download only after the person agrees, on Wi-Fi unless they
allow mobile data. It keeps working once chats are end-to-end encrypted: it only reads text the phone has already decrypted.

## Cards (Brief 1)

- Send: insert into `messages` (or `post_comments`) as today, with `card = {"kind": k, "id": uuid}`. The kind is one of `listing`, `item`, `job`, `post` or `plan`, and no other keys are allowed. `body` must be readable fallback text containing a link (`bucks.app/…` or `https://…`): older builds and push previews show it, and it can't be edited after sending. The server lower-cases the id, refuses anything the sender can't see, and rate-limits sends (`rate_card_per_hour`).
- Show: `resolve_cards(jsonb)` takes up to 100 `{kind, id}` per call (one call per screen). It returns `kind, id, state, title, subtitle, thumb, price, currency, route, up, my_vote`:
  - `state` is `OK`, `SOLD_OUT`, `CLOSED` or `UNAVAILABLE`. For `UNAVAILABLE`, every other column is null: show "No longer available". A closed job shows `CLOSED` with nothing else to anyone outside the page's team.
  - `thumb` is a storage path (post media in `posts`) or a photo URL (pages and items), as elsewhere.
  - `route` is `listing/<id>[?item=<id>]`, `job/<id>`, `post/<id>` or `chat/<conversation>?plan=<id>`.
  - `up` is the public ↑ count. ↓ is never returned. `my_vote` is the viewer's own vote on a post (for the inline ↑).
- A sent card can't be changed. Deleting the message clears it.

### How the apps write a card message (Brief 1)

- Body: the note (if any), then one last line `<title> · https://bucks.app/<kind>/<id>`. New builds show only the note above the card; older builds and push previews show the whole text. Both apps build it the same way (`CardText.body` / `CardText.note`).
- Links the apps open: `https://bucks.app/post/<id>`, `/listing/<id>` and `/job/<id>` (and `www.`), from outside the app or inside a chat. The Android manifest and the iOS `applinks:bucks.app` entitlement already claim them. Verified opening needs `assetlinks.json` and `apple-app-site-association` on bucks.app that cover these paths: the owner hosts them, along with web pages for people without the app.
- A sent card message can't be edited. The apps hide Edit on it.
- While every switch is 0, sharing opens the phone's share sheet with the same text as before. The only visible change is a Share button on an open job.

## Save and Share to Moment (Brief 1)

- `save_post(post, on default true) → boolean` (saved now?). `my_saved_posts(lim, before) → (post_id, saved_at)` lists only posts you can still see. The app loads the posts by id.
- Share to Moment:
  - The phone draws the sticker card (full photo or compact quote, on the sampled gradient) into the Moment's image.
  - It then inserts the Moment as today, plus `post_id`. Only `PUBLIC` posts qualify.
  - Old builds just see the image. New builds show "View original post", which opens `post/<post_id>`.
  - The post's author gets a `MOMENT_SHARE` notification, unless the sharer is a minor they don't sync with.
  - The Moment disappears for everyone once the post is no longer public, or no longer visible to that viewer.

## Ask my Syncs (Brief 2)

- Ask: insert a post with `is_ask = true`. The audience is the post's visibility. An ask can't be turned back into a normal post, or the reverse.
- `ask_state(uuid[]) → (post_id, solved_comment_id, answers)` returns only the asks among the ids, because `feed_v2` has fixed columns.
- Answer: a comment with an optional `card` (not `plan`).
- `ask_answers(post)` returns the solved answer first, then by `syncs_up` (how many of the viewer's Syncs, adults only, ↑ what the card points at; a count, never names), then `up`. Answers from people on either side of a block are left out.
- `syncs_up` is 0, and `ask_suggestions` is empty, for a minor, for anyone who turned personal ranking off, and for a card the viewer can't see.
- `mark_solved(post, comment | null)` is for the asker only.
- `ask_suggestions(q, lat, lng)` returns up to 5 pages that at least 2 of your Syncs recommended. Show them above the answers and on an empty search.
- Ask alerts:
  - Opt-in: `user_settings.notify.asks = true`.
  - Kind `ASK`, at most one a day per person, and never for a screened ask. `ASK` and `MOMENT_SHARE` are pushed once `configure_production.sql` is re-run on live.
  - They reach only the asker's Syncs.
  - "Tell me when one joins" stays `want_notify`.
- Comments are content-screened now. A screened comment is seen only by its author and staff, and nobody is notified.

## Plans (Brief 3)

- `create_plan(conversation, title, options jsonb, fallback text) → plan id`:
  - Direct and group chats only.
  - 1–3 options of `{"place", "at", "listing_id"?, "lat"?, "lng"?}`, where `at` is still to come. These describe a place, never a person's position: coordinates are kept to about 100 m, and a minor's plan keeps only `listing_id`.
  - A plan whose title or places match the content screen is refused.
  - It posts the plan card message itself. The first line is always the server's (`📅 Plan: title · places · bucks.app/plan/<id>`), so a report shows the real plan. Pass `fallback` with local times (the server can't know the time zone) and it follows on the next line.
  - The deep link `bucks.app/plan/<id>` is new: both apps' link handling needs it.
- `reply_plan(plan, choice)`: `0–2` picks an option, `-1` means "Can't".
- `cancel_plan(plan)`: the creator only.
- `plan_view(plan)`: the plan plus `replies [{profile_id, name, choice}]` and `my_choice`.
- Who can see a plan: current members of its chat, while its card message stands, and in a direct chat only while neither side has blocked the other. Leaving the chat, deleting the plan's message, or staff removing it after a report ends access at once, for reads, replies and realtime.
- Realtime: `chat_plans` and `chat_plan_replies` are in `supabase_realtime`. Realtime doesn't apply row-level security to DELETE events, so a removed reply's ids (plan and person) can reach other subscribers. The apps should ignore deletes for plans they can't load.
- "Book auto there" only pre-fills the ride screen. Reminders are local notifications on the phone.

## Nudity reports and chat media bans (`nudity_flags.sql`)

Tests: `supabase/tests/nudity_flags_scenarios.sql`. Behind `nudity_flags_on`. Rate limit: `rate_nudity_reports_per_hour` (10).

- **Only people flag.** `report_nudity(p_message, p_media_path default '', p_detail default '')` is a recipient tapping "Report nudity" on a photo or video they received in a DIRECT or GROUP chat. No detector files reports or counts toward a ban. The phone's blur (Android: people I don't Sync with; iOS: Apple's SensitiveContentAnalysis, docs/PARITY.md) only helps the person choose, and nothing about it leaves the phone.
- It returns nothing, and never says whether the report counted or whether a ban started. It refuses: the sender, non-members, text, voice notes and other files ("Report nudity is for photos and videos"), shop chats ("Use Report for shop chats"), and a `p_media_path` from another chat's folder.
- **What counts.** A report counts when:
  - the reporter is a member of the chat, and not the sender;
  - the message has a photo or video (`attachment.mime` image/ or video/; a deleted message is checked against `chat_media_log`, the metadata kept when it was sent, so deleting right after sending doesn't escape a report);
  - it's the reporter's first report of that message (later ones are ignored) and their first counting report of that sender in 90 days;
  - the message is at most 90 days old, and the sender isn't banned right now (reports during a ban are kept but don't count);
  - **blocks:** a report doesn't count when the sender has blocked the reporter (retaliation by someone the sender shut out). When the reporter has blocked the sender, it counts only if the block came no more than 24 hours after the message: a harassed person blocks and reports, while someone who falls out with the sender later can't dig up old photos to get them banned. The apps' "Report and block" reports first, then blocks.
- **Bans** (`chat_media_bans`): 3 counting reports from 3 different reporters in 90 days start a 7-day ban. After a ban ends, 3 more from 3 different reporters, filed after it ended, start a 365-day ban, and every later ban is 365 days. A ban staff lifted doesn't count toward the escalation, and reports filed before a lift never count again.
- **What a ban blocks:** sending photos, videos and files into DIRECT and GROUP chats: new messages, forwards, swapping an attachment into an old message, and uploads into the chat's storage folder. Voice notes (audio with a voice file ending), call cards, text and cards still send. LISTING (shop, order, delivery) chats are never blocked. The refusal: `You can't send photos or videos in chats until 9 Jan 2027.` with detail `MEDIA_BANNED` and hint = the end time (ISO, UTC). A storage upload is refused by row-level security (the apps check first and show the same sentence).
- **The banned person:** `my_chat_media_ban() → timestamptz | null` (null when the switch is off). They can read their own `chat_media_bans` rows, nobody else can. A `CHAT_MEDIA_BAN` notification (route `messages`) says a ban started, and points to You > Help and support for a review; another says when staff lift it. The apps show "You can't send photos or videos in chats until <date>." above the composer in direct and group chats, with **Why?** (explanation and Help and support), and turn off the photo, camera, video and document items.
- **Privacy:** `nudity_reports` and `chat_media_log` have no grants for signed-in users. Staff see each report in the ordinary queue (`reports`, kind `MESSAGE`, reason `NUDITY`). Its snapshot is the media path the reporter's phone sent, never the message body. Nothing anywhere names a reporter to the sender.
- **Staff:** `lift_chat_media_ban(profile, note) → int` (rows lifted; `is_staff()` only).
- **End-to-end encryption:** nothing here reads a chat body or a file. The guard needs only "this message has a file, and its mime type", which stays cleartext metadata on an encrypted message (`attachment.path` and `attachment.mime`). The report carries what the reporter's phone sees. Today that is the message id and the attachment path. Once chats are encrypted, the reporter's phone decrypts the file, re-uploads a copy into the chat's folder, and passes that path as `p_media_path` for staff review (with the legal check in docs/E2EE_ARCHITECTURE.md §3.5). Scam Shield stays on the phone and is untouched.
- `delete_my_account` removes the person's nudity reports, their media log and their bans. Reports others filed about them stay with those reporters, as `reports.target_owner` does.
- Applying to live (the owner):
  - apply `nudity_flags.sql` by hand;
  - update `delete_my_account` from `dispatch.sql` (compare it with the live version first);
  - re-run the push step of `configure_production.sql` so `CHAT_MEDIA_BAN` is pushed, and deploy `supabase/functions/notify` (it now knows `CHAT_MEDIA_BAN`);
  - for iOS, turn on the Sensitive Content Analysis capability for the App ID and add `com.apple.developer.sensitivecontentanalysis.client` (true) to `ios/App/Bucks.entitlements`. Without it, iOS blurs nothing; Report nudity still works;
  - turn it on with `insert into settings (key, value) values ('nudity_flags_on', 1) on conflict (key) do update set value = 1`.

## Reports and deletion

- There are no new report kinds:
  - A plan is reported as its `MESSAGE`; staff removing the message makes the plan unavailable.
  - An answer is reported as a `COMMENT`.
  - An ask is reported as a `POST`.
- `delete_my_account` removes saves, plan replies and the person's plans. Their messages' cards are cleared along with the messages.

## Known limit: cards and end-to-end encryption

`card_guard` reads the message body (it wants the fallback link) and the `card` column, so it can't check an encrypted message. In an
encrypted chat (chat_e2ee.sql) the phone puts `{kind, id}` inside the ciphertext and leaves `card` null; `bk_e2ee_guard` runs before
`card_guard` and refuses a `card` column on an envelope, so `card_guard` returns at its first line. The phone resolves the card with
`resolve_cards` as for any other message, so price, stock and visibility stay current. What the server no longer does for these cards:
check that the sender can see what they share, and rate-limit card sends (`rate_card_per_hour`). `resolve_cards` still answers
`UNAVAILABLE` to a recipient who can't see it.

## Known limit: Plans and end-to-end encryption

A plan's title, places and times live in `chat_plans` in plain text, and `create_plan` writes its chat message on the server. Once chats are encrypted, that is a readable copy of private chat. Before the encryption work (Wave 2), decide between two options:
- the phone writes the encrypted card message and the server keeps only the plan row, which stays visible to the server;
- plans move into the encrypted message, and replies become messages too.

## Applying to live

- The live project does not run `main`'s files as-is. Apply `social_wave.sql` by hand, and first compare each function this wave changes with its live version:
  - `guard_message` and `can_see_moment` (schema.sql)
  - `note_comment` (interactions.sql)
  - `push_notify` (push.sql)
  - `rescreen_one`, `rescreen_all` and the comment trigger/policy (content_screen.sql)
  - `delete_my_account` (dispatch.sql)
- `social_wave.sql` checks for those edits and stops, naming whatever is missing, if they aren't in place.
- Re-run the push step of `configure_production.sql` so `ASK` and `MOMENT_SHARE` are pushed.
- The owner does this.
