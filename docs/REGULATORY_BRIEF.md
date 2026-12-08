# Regulatory brief for the lawyer and CA

Prepared 8 December 2026. The source links point to each publisher's home page: search there for the article named for launch-readiness item 7 and go-live L2 and L3.

This brief is not legal advice. It sets out what the app does today, what the rules appear to require, and the questions we need answered before launch. The rule summaries come from secondary sources (law firms, PRS India, legal news). Check each one against the gazette before relying on it. Where sources disagree, or something couldn't be confirmed, the text says so.

## What Bucks is, in the terms the rules use

- **Launch:** Bengaluru (Karnataka) first.
- **Services in 1.0:**
  - rides (TAXI and AUTO; bike taxis are not offered)
  - parcel (switched off at launch)
  - shops and food sellers (FOOD, GROCERY, VEGETABLES, MEAT)
  - skills and gigs (work inside homes)
  - property listings
  - a social feed
  - accounts from age 13, with guardian consent for ages 13–17
- **Money:**
  - Riders and buyers pay drivers and shops directly, in cash or by UPI. Bucks never receives, holds or refunds that money ([terms.md](legal/terms.md), clause 3).
  - Bucks earns from provider licences sold through Razorpay Payment Pages, GST included: Taxi ₹199 a month per vehicle, Skills ₹99, Business ₹299 ([BILLING_SETUP.md](BILLING_SETUP.md)).
- **Bucks sets the ride fare.** The server computes it as ₹20 plus ₹12/km for an auto or ₹18/km for a cab ([hardening_dispatch.sql:19](../supabase/migrations/hardening_dispatch.sql#L19), [security_hardening.sql:249](../supabase/migrations/security_hardening.sql#L249)). This matters for both the aggregator question and the GST question below.
- **Bucks matches riders to drivers** and dispatches the trip. That is what Section 2(1A) and Section 93 of the Motor Vehicles Act call an aggregator. Being open source doesn't change this: the licence attaches to whoever runs the service.

## 1. Rides: aggregator licence

**What the rules appear to require**

- **Motor Vehicle Aggregator Guidelines 2025** (MoRTH, 1 July 2025). They are advisory until a state adopts them, and states were asked to adopt within three months. Adoption has been patchy. Reported terms:
  - a state licence for each state of operation
  - driver background checks (police verification), medical checks and induction training (reported as 40 hours)
  - driver insurance (reported as ₹5 lakh health cover and ₹10 lakh term cover)
  - passenger insurance for each trip
  - a vehicle location and tracking device (VLTD) with a panic button, linked to the aggregator's 24×7 control room and the state's command centre
  - fares between 50% below and 2× the state's base fare
  - at least 80% of the fare to drivers who own their vehicle
  - a grievance officer, and data kept in India
- **Karnataka** still appears to run on its own **On-Demand Transportation Technology Aggregator Rules 2016**:
  - Those rules were read as covering taxis (cabs). Whether autos need the same licence is unclear.
  - The security deposit was ₹2 lakh for fewer than 1,000 vehicles (old figure).
  - Bike taxis are litigated separately (Karnataka High Court rulings in 2025–26). Bucks doesn't offer bike taxis, so this only matters if BIKE is switched on later.

**What the app does today**

| Requirement | In the app | Where |
|---|---|---|
| Vehicle documents | RC, insurance and driving licence required; permit required except for bikes; PUC optional. Staff approve each vehicle before it can go online. | `vehicles.status`, `StudioCommon.kt`, `BackendVehicles.swift` |
| Driver police verification | **Not done.** Listed as not done in [SAFETY.md:31](SAFETY.md#L31). | — |
| Driver training | **None.** | — |
| Driver and passenger insurance | **None.** Bucks arranges no cover. | — |
| Panic button | In-app SOS only: `raise_sos` and the `sos_events` / `sos_queue` tables. `ride_watch` raises an alert on its own when a trip stops or goes off route, and escalates it to SOS. Riders can share a live trip link. | [trip_safety.sql:115](../supabase/migrations/trip_safety.sql#L115), [trip_safety.sql:139](../supabase/migrations/trip_safety.sql#L139) |
| 24×7 control room | **Not staffed.** The staff SOS queue exists, but nobody is on duty around the clock. | — |
| VLTD, state command-centre link | **None.** Bucks has phone GPS only. | — |
| Fare within the state's band | Bucks' formula, not checked against Karnataka's notified fares. | `request_ride` |
| 80% to the driver | 100%: the rider pays the driver directly and Bucks takes no cut. | — |

**Questions for the lawyer**

1. Does Karnataka require an aggregator licence for (a) cabs and (b) autos on a platform that takes no commission and earns only a monthly subscription from drivers? Has Karnataka adopted MVAG 2025, or does the 2016 regime apply?
2. If a licence is needed, what does it take: the deposit, the timeline, and which conditions (control room, VLTD, insurance, training) must be in place before it is issued and which can follow?
3. Can we run a limited pilot without a licence, or must rides stay off until it is issued? (Go-live G3 already plans the fallback: TAXI and AUTO set to `OFF`, with a server check that refuses ride requests and going online.)
4. Is the in-app SOS plus phone GPS acceptable in place of a VLTD, given that drivers use their own permit-holding vehicles, which may already carry a VLTD under state rules?
5. Does our fixed formula count as "fixing the fare"? Should it follow Karnataka's notified auto and taxi fares?

## 2. GST

**What the rules appear to require**

- **Section 9(5) of the CGST Act.** For notified services sold through an electronic commerce operator (ECO), the ECO pays the GST, not the supplier. The notified services include:
  - passenger transport by radio taxi, motor cab, maxi cab, motorcycle or omnibus (5%)
  - restaurant services (5%)
- **Karnataka Authority for Advance Ruling.** Two rulings point in opposite directions:
  - **Namma Yatri (September 2023):** not liable under 9(5). Drivers paid a subscription, the platform took no part in the fare, and the platform didn't "supply through" itself.
  - **Rapido (July 2024):** liable, at least in part, because the platform was more involved in the ride.
  - The GST Council and the industry body IAMAI are reported to be reviewing the subscription model.
- **Section 52 TCS** (tax collected at source by e-commerce operators) applies to consideration the ECO collects. Bucks collects nothing for rides or goods, so it likely doesn't apply. Confirm.
- **Bucks' own sales.** Licence fees are Bucks' own supply, so Bucks needs GST registration. Prices already include GST.

**Why this matters for Bucks**

Bucks is closest to the Namma Yatri model: a subscription, no commission, and cash or UPI paid straight to the driver. But Bucks computes the fare itself, and Namma Yatri's ruling partly relied on the platform not setting the fare. If 9(5) applies, Bucks owes 5% of every ride fare even though it never touches the money. That liability grows with every ride.

**Questions for the CA**

1. On our facts (subscription only, fare computed by Bucks, paid directly to the driver), are we an ECO liable under 9(5) for rides? Should we seek our own advance ruling before launch?
2. Would letting drivers set their own fare (planned for phase 2) or showing a fare range instead of a fixed price take us out of 9(5)?
3. Food: if FOOD sellers include restaurants, does 9(5) restaurant-service liability apply when orders are paid to the restaurant directly?
4. Registration: one GSTIN in Karnataka for licence sales? Do we need to register in each state where drivers or sellers buy licences?
5. Confirm Section 52 TCS doesn't apply.

## 3. Food sellers: FSSAI

**What the rules appear to require**

- An e-commerce food business operator needs an **FSSAI Central Licence** for the platform itself. Sources disagree on whether a turnover threshold applies to platforms that don't handle the food.
- FSSAI's advisories to e-commerce FBOs:
  - list only sellers with a valid FSSAI licence or registration
  - show the seller's FSSAI number on the listing
  - from July 2025, show the FSSAI number on receipts and invoices

**What the app does today**

- FSSAI is a required document for FOOD, GROCERY, VEGETABLES and MEAT. It must be a 14-digit number, and it is shown to customers ([services.sql:168](../supabase/migrations/services.sql#L168), [services.sql:196-199](../supabase/migrations/services.sql#L196-L199)).
- **Gap.** With `golive_gate = 0`, the owner's decision of 1 December 2026, a page goes live before its documents are checked ([launch_open_listings.sql:17-20](../supabase/migrations/launch_open_listings.sql#L17-L20)). A food seller can therefore be listed without a verified FSSAI number. That seems to conflict with the "no listing without a valid FSSAI number" advisory.
- Nobody checks the number against FSSAI's FoSCoS register.
- Bucks issues no receipts, so the invoice rule would fall on the seller.

**Questions for the lawyer**

1. Does Bucks itself need an FSSAI Central Licence (e-commerce FBO) when it only lists sellers, with no ordering, payment or delivery through Bucks?
2. Must food listings stay hidden until the FSSAI number is verified? (The engineering change is small: keep `golive_gate` at 0 for everyone else, but gate the FSSAI categories.)
3. Is checking the format plus a manual FoSCoS lookup by staff enough "verification"?

## 4. Marketplace: Consumer Protection (E-Commerce) Rules

**What the rules appear to require**

- **E-Commerce Rules 2020.** A marketplace must:
  - show its own legal name, address and contact details, and those of each seller
  - name a grievance officer, acknowledge complaints within 48 hours and resolve them within one month
  - show return, refund, exchange, warranty and delivery terms for each listing
  - not manipulate prices
- **E-Commerce (Amendment) Rules 2026** (reported as G.S.R. 789(E), notified 9 September 2026, in force 1 January 2027). New duties reported:
  - give the complainant a copy of the recorded complaint
  - show prices transparently, including the full price
  - label sponsored listings
  - don't manipulate search ranking
  - avoid dark patterns (see also the CCPA's 2023 Dark Patterns Guidelines)

**What the app does today**

| Duty | In the app |
|---|---|
| Bucks' legal name, address, contact | Partly, in the legal pages. Check that the entity name and registered address are filled in. |
| Grievance officer | Shown in Settings and Legal, but **the name and contact are placeholders** (go-live L4). [grievance.md](legal/grievance.md) |
| 48-hour acknowledgement, 1-month resolution, copy of the complaint | Reports are recorded. There is **no acknowledgement to the complainant with a reference and copy**. |
| Seller legal name, address, contact on each listing | **Not shown.** Pages show the display name, FSSAI number (food) and GSTIN when given. |
| Return, refund, warranty, delivery terms | **None.** Terms say refunds are between buyer and seller. Listings carry no per-seller policy. |
| Sponsored labels, ranking | There are no paid placements today. Ranking uses recommendations, reviews and distance. |

**Questions for the lawyer**

1. Bucks lists and connects but takes no orders and no payments. Is it a "marketplace e-commerce entity" under the 2020 Rules?
2. If so, what is the minimum seller information on each listing (legal name, geographic address, contact), and can it sit behind a "Seller details" tap?
3. Is "refunds are between you and the seller", plus each seller writing their own policy, enough? Or must Bucks require a policy before a listing goes live?
4. Which 2026 amendment duties apply to us from 1 January 2027?

## 5. Children's data: DPDP Act and Rules

**What the rules appear to require**

- The **DPDP Rules 2025** were notified on 13/14 November 2025. Consent managers start on 13 November 2026; the main duties start on **13 May 2027**.
- For a child (under 18):
  - **verifiable consent** from a parent, who must be an identifiable adult, through an ID check or a DigiLocker-style token (Rule 10)
  - **no tracking, behavioural monitoring or targeted advertising** (Section 9(3))
- Penalties go up to ₹200 crore for children's data breaches.

**What the app does today**

- Teens (13–17) record guardian consent themselves: the teen types the guardian's name, phone and relation, saved with `method = 'DECLARED'` ([social_safety.sql:49](../supabase/migrations/social_safety.sql#L49), [social_safety.sql:58-67](../supabase/migrations/social_safety.sql#L58-L67)). The table already allows `OTP` and `DIGILOCKER` methods, but neither is built.
- Discovery logging and feed ranking haven't been checked for under-18 exclusion.

**Questions for the lawyer**

1. Does an OTP sent to the guardian's phone count as "verifiable", or is DigiLocker or ID needed?
2. Does ranking the feed by follows and recommendations count as "behavioural monitoring" of a teen? Must we turn off personalised ranking for under-18s?
3. Should we raise the minimum age to 18 until verifiable consent is built (before 13 May 2027)?

## 6. Property listings: RERA

- RERA registration is **optional** for PROPERTIES ([services.sql:202](../supabase/migrations/services.sql#L202)).
- The RERA Act requires agents, and projects above the threshold, to be registered. Karnataka RERA also requires the registration number on adverts.
- **Question:** must Bucks require the RERA number for agents and new projects, while letting owners list their own property without one?

## 7. Already covered elsewhere

- **IT Rules 2021** (intermediary due diligence, grievance officer, law-enforcement requests): see [LAW_ENFORCEMENT.md](LAW_ENFORCEMENT.md) and go-live L4.
- **Privacy policy and data deletion:** see [legal/privacy.md](legal/privacy.md) and [legal/delete-account.md](legal/delete-account.md).

## Decisions to take

| # | Decision | Who | If yes, the code change |
|---|---|---|---|
| D1 | Launch rides before the aggregator licence? | Lawyer, then you | No: set TAXI and AUTO to `OFF` and add the server refusal (go-live G3). Small. |
| D2 | Require police verification for drivers? | Lawyer | Make `POLICE_CERT` required for DRIVER and block going online without it. Small. |
| D3 | Staff a 24×7 SOS desk, or partner with one? | You | Ops, not code. Page staff on `sos_queue` (push or SMS). Medium. |
| D4 | Seek a GST advance ruling for rides? Change how fares are set? | CA | Driver-set fares or a fare range moves forward from phase 2. Medium. |
| D5 | Hide food listings until FSSAI is verified? | Lawyer | Gate the FSSAI categories in `launch_open_listings.sql`. Small. |
| D6 | Show seller details and a refund policy on every listing? | Lawyer | New page fields plus a "Seller details" sheet on Android and iOS. Medium. |
| D7 | Verifiable guardian consent, or 18+ only until it is built? | Lawyer, then you | Guardian OTP (`method = 'OTP'`) or raise the minimum age. Medium or small. |
| D8 | Require RERA for agents and projects? | Lawyer | Make `RERA` required for agent pages. Small. |
| D9 | Fill in the grievance officer and send complaint acknowledgements | You | Real values (L4) plus an acknowledgement with a reference number. Small. |

## Sources

These are secondary sources. Check them against the gazette.

- MVAG 2025:
  - [PRS India](https://prsindia.org/), summary of the Motor Vehicle Aggregator Guidelines 2025
  - [Medianama](https://www.medianama.com/), July 2025 coverage
  - [SCC Online blog](https://www.scconline.com/blog/), July 2025
- Karnataka aggregator rules and bike taxis:
  - [Deccan Herald](https://www.deccanherald.com/india/karnataka)
  - [TeamLease RegTech, Karnataka On-Demand Transportation Technology Aggregator Rules 2016](https://www.teamleaseregtech.com/)
- GST 9(5) and the subscription model: Karnataka AAR rulings for Namma Yatri (Juspay, 2023) and Rapido (Roppen Transportation, 2024), as reported by [TaxGuru](https://taxguru.in/) and [ClearTax](https://cleartax.in/).
- FSSAI e-commerce:
  - [FSSAI guidance for e-commerce FBOs](https://www.fssai.gov.in/)
  - FSSAI advisory on showing licence numbers on receipts and invoices (2025)
- E-Commerce Rules 2020 and the 2026 amendment:
  - [Consumer Affairs, E-Commerce Rules](https://consumeraffairs.nic.in/)
  - [Bar & Bench](https://www.barandbench.com/)
  - [LiveLaw](https://www.livelaw.in/)
- DPDP:
  - [MeitY, DPDP Rules 2025](https://www.meity.gov.in/)
