# App Store Launch & Optional ONDC Adapter Checklist

## 1. iOS Public App Store Release (Removes TestFlight Friction)
- [ ] Replace `Invite.storeURL` in `ios/Sources/BucksCore/Invite.swift` once App Store URL is live.
- [ ] Add `applinks:bucks.app` & `applinks:www.bucks.app` Associated Domains and host `docs/deep-links/apple-app-site-association`.
- [ ] Complete App Store Connect Privacy Nutrition Labels (location, audio for voice notes/calls, photos, optional contacts read locally).
- [ ] Confirm **ProOnboardingScreen.swift** stays free of external payment URLs/prices (App Store 3.1.1 / 3.1.3).
- [ ] Submit `1.2.9` build from TestFlight for App Review with demo reviewer phone/OTP notes.

## 2. Optional ONDC / Beckn Interoperability (Defer Until Town #1 Hits Density)
- Do **not** build an ONDC adapter before Town #1 liquidity is proven (30+ active vehicles, 150+ active shops).
- Cleanest future architecture: thin Edge Function adapter translating ONDC `search`/`select`/`init`/`confirm`/`status` into Bucks' existing `listings`, `orders`, and `locality_readiness()` — preserving Bucks' 0%-commission direct-UPI and trust graph core.
