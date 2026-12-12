# Flow audit, December 2026 (QA BUG-065)

This audit looked for places where two parts of Bucks disagree. Three kinds of disagreement were checked:

- The app tells people one thing and the server does another.
- iOS and Android behave differently.
- One flow contradicts another.

It was checked against the live project's settings and functions on 12 Dec 2026.

## Method

1. Read every row of the live `settings` table and compared each rule with what both apps say or compute.
2. Compared the live ride, order and document functions with `main`. The ride functions match by md5 (`request_ride` differs only by a comment).
3. Walked the main journeys on both apps from end to end:
   - Booking a ride and taking it as a driver.
   - Ordering and accepting an order.
   - Creating a page and taking it live.
   - Adding documents and vehicles.
   - Searching.
   - The free trial.
4. Every contradiction found is fixed below. Each fix is on both apps where an app was involved, with a database test where the server was.

## Contradictions found and fixed

| # | What disagreed | Fix |
|---|---|---|
| 1 | **Go-live wording.** On live, `golive_gate` is 0: new pages go live the moment they are saved (`launch_open_listings.sql`). Both apps still said a page goes live "once N people nearby recommend it" and "Bucks checks any documents". This appeared in the saved message, the Studio empty state and the empty My listings screen. | Both apps now read `golive_gate`. While it is open they say the page is live now. Driver profiles keep the old wording, because the gate never opens for them. This PR. |
| 2 | **"7 people" hard-coded.** The "listing not available" screen said a listing goes live once **7** people recommend it. Live `min_recommendations` is **1**, and the gate is open anyway. | The sentence is removed on both apps and in all 18 Android languages. The other screens already use `min_recommendations`. This PR. |
| 3 | **Ride fare.** The app's fare could differ from the server's by ₹1, because the server rounds the distance to 0.1 km first. | Both apps now round the same way. PR #57 (BUG-055), with `ride_flow_scenarios.sql`. |
| 4 | **Free trial.** The plan screens and docs said 30 days; the agreed trial is 90 days. | `trial_days` is 90, and the billing tests check it. PR #53 (BUG-073). Live has no billing yet. |
| 5 | **Document checks.** The upload message said "Bucks checks documents within two working days" even when nothing would ever check them. | Documents and vehicles are now checked automatically, and the message says which happened. PR #58 (BUG-056). |
| 6 | **Search learning.** `discovery_log.sql` documents a nightly learning loop, but no app ever sent `log_discovery`, so the loop had no data on live. | Both apps now log searches and opens, following the "Help improve Bucks" switch. iOS gains that switch. PR #59 (BUG-070). |
| 7 | **"Help improve Bucks" missing on iOS.** Android had the switch and iOS didn't, so the same person had different privacy choices on each platform. | Added to iOS Appearance and data. PR #59. |

## Checked and consistent

These rules were compared and the apps match the server:

- Orders: shops accept within 5 minutes (`order_accept_minutes` 5); shops that ship accept within 24 hours.
- Rides:
  - Drivers within 5 km are rung (`ride_radius_m` 5000).
  - Fares: base ₹20, auto ₹12/km, cab ₹18/km, bike ₹8/km. The app constants match `fare_*`.
  - Bikes carry goods only. The server refuses a bike ride, and both apps stop it before calling.
  - The app refuses trips under 200 m. That is stricter than the server, so there is no conflict.
- Recommendations come from people within 3 km (`recommend_radius_m` 3000).
- Accounts: sign-up from 13 (`min_signup_age`), adults from 18, children not allowed (`allow_children` 0).
- Checkout uses the server's delivery fee (`delivery_base_fee` 20 + `delivery_fee_per_km` 8, road ≈ 1.3 × straight line).

## Left as they are

- **The old demo cart** on Android (`ProviderScreens.kt` `CartScreen`) says delivery is "Free (local, under 3 km)". Real orders go through the cloud cart, which uses the server's fee. The demo cart should be removed with the rest of the demo data, not reworded.
- **Live runs a different line from `main`** (the Bucks 1.0 line). The ride functions match, but any change here reaches live only when it is applied there on purpose. Never run `main`'s `apply_all.sh` against live.
