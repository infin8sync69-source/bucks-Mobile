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
- Locked product rules: `docs/design/GLASS_REDESIGN_HANDOFF.md` §1 and `docs/design/SOCIAL_AND_ALGORITHMS_AUDIT.md` §6. If a spec conflicts with them, stop and flag it.
- Direct and group chats will be end-to-end encrypted: nothing new may depend on the server reading private chat bodies.

## Gotchas
- A merge to `main` can publish an Android tester build.
- Only the owner applies migrations to the live project and deploys functions.
- The live project does not run `main`'s migration set as-is: never run `supabase/apply_all.sh` against live. New migrations are applied one file at a time, by the owner.
