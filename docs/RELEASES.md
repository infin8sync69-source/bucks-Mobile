# Releases: Android and iOS

Both apps ship **one version number, built from one commit**. Android is `com.bucks.app` on Google Play; iOS is `com.bucksios.app` on
the App Store (Apple bundle ids are global and every `com.bucks.*` id was taken).

## How to release both

```bash
git tag release-v1.0.4 <commit> && git push origin release-v1.0.4
```

That one tag starts **Android release (Play)** (`android-release.yml`: signed `.aab` and `mapping.txt` as an artifact) and **iOS release
(App Store)** (`ios-release.yml`: uploads to TestFlight). Both use the version from the tag. Then:

1. Download the Android artifact and upload the `.aab` and `mapping.txt` to the same Play track the last build is on.
2. In App Store Connect, add the new build to the same TestFlight group, or to the App Store version under review.
3. Add a row to the log below.

`v<version>` (Android only) and `ios-v<version>` (iOS only) still work for a fix to one app. Still, give the other app the same version
from the same commit before the next store submission. A tag-triggered run uses the workflow file of the tagged commit, so
`release-v*` works only on commits that contain this change.

**Build numbers** are per store and only go up. Android: `(major × 10000 + minor × 100 + patch) × 100 + run number mod 100`, from the
Android release run. iOS: the iOS release run number. They don't need to match each other.

**Before tagging:** Android CI and iOS CI are green on that commit, and every migration the apps call is on live (see "Backend" below).

## Release log

| Version | Commit | Android (version code) | iOS (build) | Notes |
|---|---|---|---|---|
| 1.0.0 | `277f874`, `0468804` (Android); `f04d442` (iOS) | 1000001 (10 Nov), 1000003 and 1000004 (11 Nov, `feat/guardian-consent`) | 3 (13 Nov) | Built from different commits. iOS builds 1 and 2 failed in CI and were never uploaded |
| 1.0.1 | `7926f89` (Android); `b7f256f` (iOS) | 1000105 (12 Nov) | 4 (13 Nov) | Different commits: iOS has Revision 1, Android doesn't |
| 1.0.2 | `fe0248b` | — | 5 (13 Nov) | iOS only |
| **1.0.3** | **`db90e9f`** | 1000306 (14 Nov, tag `v1.0.3`, before the support email was set); **1000307** (14 Nov, same tag, Help shows the support email and grievance officer): upload 1000307 | **6** (13 Nov, tag `ios-v1.0.3`) | **First release where both apps are the same code** |
| **1.0.4** | **`6550bfe`** (tag `release-v1.0.4`) | **1000408** (14 Nov): go-online button always on Home for a driver with a checked vehicle | **7** (14 Nov): Help with the support email and grievance officer, Report on reviews and jobs, corrected contacts prompt and privacy manifest | **For the stores.** Both apps from one tag |
| **1.0.5** | **`fb43a59`** (tag `release-v1.0.5`) | **1000509** (15 Nov): same app code as 1.0.4 (the release has iOS and server changes only) | **8** (15 Nov): App Review store reviewers stand at the Whitefield demo world (`review_accounts`), phone sign-in registers for push at launch so it no longer falls back to the reCAPTCHA page | **For the stores.** iOS answers the 2.1 rejection of 1.0.4 (`store/APP_STORE_CONNECT.md`) |
| **1.0.6** | **`662f001`** (tag `release-v1.0.6`) | **1000610** (15 Nov): same app code as 1.0.4 | **9** (15 Nov): phone sign-in passes the APNs token as production, so Firebase's silent-push check can work instead of the reCAPTCHA page; the release now checks the Firebase file is Bucks iOS and the team matches the APNs key | **For the stores.** Submit iOS build 9 for review |
| **1.0.7** | **`cbe506f`** (tag `release-v1.0.7`) | **1000711** (15 Nov): same app code as 1.0.4 | **10** (15 Nov): Help shows what iOS answered to push registration; the release checks the signed App Store build has aps-environment production (it does) | Diagnostic build for the reCAPTCHA fallback in phone sign-in |
| **1.0.8** | **`e297e63`** (tag `release-v1.0.8`) | **1000812** (16 Nov): feedback board without force-unwraps; otherwise as 1.0.7 | **11** (16 Nov): Feedback board; Settings in Android's groups, order and wording, log out asks first; the unused For you screen removed | Parity and hygiene audit (PR 11). Both apps from one tag |
| **1.0.9** | **`55740f4`** (tag `release-v1.0.9`) | **1000913** (16 Nov): same app code as 1.0.8 | **12** (16 Nov): phone sign-in sends one code request at a time (a second tap on Send code, or Resend while the first request was still in Firebase's check, sent a second SMS and a second reCAPTCHA page and voided the first code) | The APNs key in Firebase was replaced on 16 Nov: the old one (`M872P4JNWM`) was Sandbox-only, so Apple refused every TestFlight push (`BadEnvironmentKeyInToken`); the new one allows Sandbox & Production |
| **1.1.0** | **`21d2e08`** (tag `release-v1.1.0`) | **1010014** (3 Dec): Android glass redesign (Phase 1a, 1b and 2), new screens behind server switches | **13** (3 Dec): built from the same tag | Both apps from one tag |
| 1.1.1 | `7d61a1f` (tag `ios-v1.1.1`) | — | Failed (6 Dec, run 14): `Phase2Owner.swift` used `ListingsStore.names`, which doesn't exist. Never uploaded | iOS only |
| 1.1.2 | `36c1a06` (tag `ios-v1.1.2`) | — | **15** (6 Dec): Liquid Glass tokens, parity fixes, iOS 27 SDK, push routing; fixes the 1.1.1 build | iOS only |
| 1.1.3 | `f596774` (tag `ios-v1.1.3`) | — | **16** (6 Dec): You hub screen; Ask AI on Home and Search | iOS only |
| 1.1.4 | `3e40e0a` (tag `ios-v1.1.4`) | — | Failed (7 Dec, run 17): `PageTypes.swift` called `JSONValue.sBool`, which doesn't exist. Never uploaded | iOS only |
| 1.1.5 | `e79a81b` (tag `ios-v1.1.5`) | — | **18** (7 Dec): vehicle artwork, dropdowns, page creation (IT, non-IT, school, organisation) and the You hub; fixes the 1.1.4 build | iOS only |
| 1.1.6 | `1b01133` (tag `ios-v1.1.6`) | — | **19** (7 Dec): the You tab opens your own profile; the top avatar opens the You hub | iOS only. Android stayed on 1.1.0 |
| **1.1.7** | **`bfe3d88`** (tag `release-v1.1.7`) | **1010715** (9 Dec): QA fixes from the bug tracker, maps fall back to public servers only when Mapbox can't be reached, App Check and Crashlytics on iOS, `ride_completed` event | Not uploaded (9 Dec, run 20): the release stopped because the signed build had no `appattest-environment`; App Attest isn't turned on for `com.bucksios.app`. Turn it on, then re-run the failed job (it keeps build 20) | Android and iOS from one tag; first Android build since 1.1.0. **Android 1010715 published to Production on 12 Dec** (first public release, India). iOS: the check read the entitlement wrongly (`plutil` treats the dots in the key as a key path); fixed with PlistBuddy in `d63e0a5`, tag `ios-v1.1.7` → **build 21** (9 Dec), submitted for review, withdrawn on 14 Dec for 1.1.9 |
| 1.1.8 | `4ac28c6` (tag `release-v1.1.8`) | 1010816 (10 Dec): messaging v2 (delivered and read ticks, message info, replies, PDF preview and reader, chat redesign) | 22 (10 Dec): the same, plus iOS swipe back | Submitted to both stores on 14 Dec and withdrawn the same day for 1.1.9, which has everything merged since. Never published |
| **1.1.9** | **`592bae9`** (tag `release-v1.1.9`) | **1010917** (14 Dec): everything on `main` through PR 57: choose your ride (free autos and cabs with prices, ring all or the ones picked), Ask Bucks assistant UI, listings dashboard, map search, store ops, profile tabs, Pro about and account, vehicle art, caching, re-login skips onboarding, QA fixes. **Published to Production on 14 Dec** | **23** (14 Dec): built from the same tag. Submitted for review on 14 Dec; replaced in review by 1.2.x builds later in December, never approved | Both apps from one tag. Before submitting, `ride_picker` (with `p_picks` on live's own `request_ride`) was applied to live and the `trip` function redeployed (see "Backend") |
| 1.1.10 | `f1fd4b5` (tag `release-v1.1.10`) | 1011018 (16 Dec) | — | Android build only |
| 1.2.0 – 1.2.8 | built from `main` and `feat/v1-fresh-design` by Actions runs, not tags (26–28 Dec) | 1.2.0: 1020019 (`16054ff`), **1020020** (`5249d47`, **on Production from 26 Dec**); 1.2.2: 1020221 (`baf096e`); 1.2.3: 1020322 (`ee482f2`); 1.2.4: 1020423 (`5ba4c77`); 1.2.5: 1020524 (`93de8cd`); 1.2.6: 1020625 (`7b54bba`); 1.2.7: 1020726 (`5fa2925`); 1.2.8: 1020827, 1020828 (`5329f15`) | TestFlight builds 28–37 from the same commits (1.2.8 is build 37) | The fresh-design line. Only 1.2.0 (1020020) reached Android Production |
| 1.2.9 | `1368247` (Actions run on `main`) | 1020929 (29 Dec): left as an unsent Production draft and removed from it on 30 Dec for 1.2.10. Never published | 41 (29 Dec): in review from 29 Dec, withdrawn on 30 Dec for 1.2.10 | |
| **1.2.10** | **`b42a0db`** (Actions run on `main`, PR 92) | **1021030** (30 Dec): maps no longer open as a blank grey grid, lighter UI on older phones, Home mic back, sturdier assistant and anti-scam pipeline, keyboard closes after search and back, invite links open the Play listing. **Published to Production on 31 Dec** | 42 (30 Dec, 4th attempt: the `xcode-27` runner didn't pick up the first runs, and `macos-latest` (PR 93, reverted in PR 94) has no iOS 27 SDK). In review from 30 Dec, withdrawn on 2 Jan for 1.2.11 | Play needed a full-screen intent declaration (incoming calls use `USE_FULL_SCREEN_INTENT`): answered "Other", so Android 14+ asks users for the permission and calls fall back to a heads-up notification until they allow it |
| **1.2.11** | **`a1f3e64`** (tag `release-v1.2.11`) | **1021131** (2 Jan): PRs 95–121: social wave (cards, Save, Share to Moment, Ask my Syncs, Plans in chat), Scam Shield in chats, on-device Translate, People you may know, who recommended a post, map pins with page photos, Services and Book ride follow what is open in the area, chat photo edits and forwarding, first-run intro and tour, Pro licence card, audit fixes. Sent for review on 2 Jan | **44** (2 Jan): built from the same tag. Submitted for review on 2 Jan | Both apps from one tag. New installs 33.8 MB (up from 25.9 MB). Call encryption (PR 111) and nudity reports (PR 112) ship in the apps but stay off: live doesn't have their migrations (see "Backend") |

## Where things stand (2 January 2027)

| | Android | iOS |
|---|---|---|
| Public store page | Live on Google Play (`com.bucks.app`) as **bucks: SuperApp**, India. Play reports 2 deep links failing because the web domains aren't associated with the app (`assetlinks.json`) | Not yet: the first version has not been approved |
| Latest build | 1.2.10 (1021030) on Production at 100% since 31 Dec; **1.2.11 (1021131) in Google's review since 2 Jan**. Managed publishing is off, so approved changes go live straight away | **1.2.11 (44), Waiting for Review since 2 Jan** |
| Test track | Open and closed testing are on 1.1.0 | TestFlight groups Team and Team2 have every build since 1.0 |

## Backend: what the apps need on live

The apps run against the live Supabase project (`bucks-app`). Checked and updated on 14 November 2026, with the 14 December and 2 January changes added:

| Piece | In the repo | On live | Effect |
|---|---|---|---|
| `notify` Edge Function with the APNs block (iPhone push) | since 11 Nov (`85ff5d8`) | deployed 14 Nov (version 6, from `db90e9f`) | iPhones get alerts in the background once the APNs key is uploaded in Firebase; until then FCM refuses iPhone sends. Android is unchanged |
| `checkout_safety.sql` | since 11 Nov | applied 14 Nov | A retried checkout returns the first order instead of placing a second one |
| `anon` table grants | revoked at the end of `apply_all.sh` | revoked 14 Nov on the three trip-safety tables, which had been applied on their own | Signed-out users hold no table privileges |
| `billing.sql` | since 13 Nov | not applied | The licence card on Bucks ID and the page dashboards stays empty (both apps ignore the error). Apply it with `docs/BILLING_SETUP.md` when licences start |
| `trip_safety.sql`, `trip` function | uncommitted | applied 13 Nov, `bucks-ride-watch` runs every minute | No released app has the SOS or "Are you OK?" screens yet, and live `notify` doesn't push them |
| `ride_picker.sql` and `p_picks` on `request_ride` (PR 57) | since 14 Dec (`592bae9`) | applied 14 Dec, written against live's own `request_ride` (keeps its advisory lock and the expiry of stale searches, which `security_hardening.sql` on `main` lacks); 1.1.7 and 1.1.8 still call it with 9 arguments | 1.1.9's "choose your ride" list (`ride_options`, `ride_ring_all`) works; without it 1.1.9 couldn't book a ride. Still to be added to the backend line live runs from, or its next deploy drops it |
| `trip` function reading the `x-trip-token` header | since `d3c5123` | deployed 14 Dec (version 3); still reads `?t=` | Shared trip links work again: the page on GitHub Pages (served from `main`) sends the header, which live's version 2 ignored |
| On-device intent model (Android assistant Tier 1, `feat/ondevice-intent-tier1`) | `settings` row `intent_tier1_enabled` read by `ai/IntentModel.kt`; model file `bucks-intent-run4_q8_ekv1024.litertlm` (285 MB, SHA-256 `430cf431…d236`) | neither: the row is missing (reads as off) and the file is not hosted | The app behaves as before (rules, then search). To turn it on: host the file at `INTENT_MODEL_URL`, then insert the row with value 1 (`ml/intent/README.md`, "Shipping") |
| Social wave: `social_wave.sql`, `map_overview.sql`, `post_recommenders.sql` (PRs 95–104) | since 1–2 Jan | present (checked 2 Jan: `create_plan`, `ask_answers`, `card_view`, `my_saved_posts`, `chat_plans`, `map_overview`, `post_recommenders`) | 1.2.11's Plans, Ask my Syncs, cards, Save, map overview and "recommended by" work |
| `call_media_keys.sql` (PR 111, 1:1 call encryption) | since 2 Jan | not applied (checked 2 Jan) | Calls connect unencrypted, as before: the apps fall back when `offer_call_key`, `answer_call_e2ee` or `call_media_key` is missing. Add it to the backend line live runs from, then apply it, to turn encryption on |
| `nudity_flags.sql` (PR 112, nudity reports and chat media bans) | since 2 Jan | not applied (checked 2 Jan) | Off: the apps show no blur, report or ban until the `nudity_flags_on` switch exists. Add it to the backend line live runs from, then apply it |
| Changed since 1.2.10: `dispatch.sql`, `interactions.sql`, `notifications.sql`, `push.sql`, `content_screen.sql`, `NOTIFICATION_OPEN_ROUTE_APPLY.sql`, `notify` function | since 1–2 Jan | not checked | Still to compare with live |
