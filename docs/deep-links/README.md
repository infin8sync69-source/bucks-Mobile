# Bucks Referral Deep Links Setup

Both Android (`bucks://join` + `https://bucks.app/join`) and iOS (`onOpenURL`) already parse incoming `?ref=<ID_OR_UUID>&role=<ROLE>&area=<AREA>&service=<KEY>` links via `PendingReferral`.

## Host these two static files over HTTPS (200 OK, no redirects, `application/json`)

1. **Android App Links:** upload [assetlinks.json](assetlinks.json) to:
   `https://bucks.app/.well-known/assetlinks.json`
   - Replace placeholders with your Play App Signing SHA-256 fingerprint (Play Console -> App integrity) and local upload key fingerprint.
2. **iOS Universal Links:** upload [apple-app-site-association](apple-app-site-association) (no `.json` extension) to:
   `https://bucks.app/.well-known/apple-app-site-association`
   - Replace `REPLACE_WITH_APPLE_TEAM_ID` with your Apple Developer Team ID.
   - Add Associated Domains entitlement `applinks:bucks.app` and `applinks:www.bucks.app` in Xcode / signing profile.

## Immediate fallback (works before hosting)
- Custom scheme `bucks://join?ref=<code>&role=<ROLE>` works immediately when installed.
- Plain referral codes and UUIDs inside WhatsApp drafts always work inside **YouHub -> Refer & invite -> Add referral ID**.
- Android Play Install Referrer (`InstallReferrerReader.kt`) automatically recovers `ref=...` after a Play Store install.
