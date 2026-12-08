# Privacy answers for the stores

The answers for Google Play's **Data safety** form and Apple's **App Privacy** labels, worked out from the code (what each app reads, what
the database stores, and the services in `web/privacy.html` section 2). Keep this page, the privacy policy and the forms in step: when a
feature starts collecting something new (crash reporting, audit item 9, will), update all three in the same pull request.

Links the stores ask for (Firebase Hosting, `web/`; replace the host once a custom domain is set, and set `LEGAL_URL` / `LegalURL` in
the apps to match):

| | URL |
|---|---|
| Privacy policy | `https://gen-lang-client-0213345088.web.app/privacy` |
| Terms of use | `https://gen-lang-client-0213345088.web.app/terms` |
| Account deletion (Play requires a web link) | `https://gen-lang-client-0213345088.web.app/delete-account` |

## Google Play: Data safety

General answers:

- Does the app collect or share any of the required user data types? **Yes.**
- Is all user data encrypted in transit? **Yes** (HTTPS to Supabase, Firebase, Mapbox, Google).
- Do you provide a way for users to request that their data is deleted? **Yes**: in the app (Settings → Delete account) and the web link above.
- "Shared" in Play's sense: **nothing**. Every outside service is a service provider processing data for Bucks, which Play does not count as sharing.

Collected, per data type. Every row: *processed ephemerally* **No** (stored), unless noted.

| Category | Data type | Purposes | Required or optional |
|---|---|---|---|
| Location | Approximate location, Precise location | App functionality (pick-up point, nearby riders, shops and services; drivers' live position, also in the background while online) | Required |
| Personal info | Name | App functionality, Account management | Required |
| Personal info | Phone number | Account management (sign-in), App functionality (contact for a trip or order) | Required |
| Personal info | Address | App functionality (delivery addresses) | Optional |
| Personal info | User IDs | Account management (profile id, Bucks ID code) | Required |
| Personal info | Other info | App functionality (bio, area) | Optional |
| Contacts | Contacts | App functionality: only the phone numbers, emails, organisation, title and address a person chooses to attach to someone they are synced with (`contact_links`, visible to them alone). The address book itself is never uploaded | Optional |
| Financial info | Purchase history | App functionality (orders) | Optional |
| Financial info | Other financial info | App functionality (UPI ID read from the payment QR a driver or shop uploads) | Optional |
| Messages | Other in-app messages | App functionality (chat) | Optional |
| Photos and videos | Photos, Videos | App functionality (posts, Moments, chat, listing photos) | Optional |
| Files and docs | Files and docs | App functionality (licences and certificates checked by staff; chat attachments) | Optional |
| App activity | Other user-generated content | App functionality (posts, comments, reviews, recommendations, job applications, reports) | Optional |
| App activity | Other actions | App functionality: the text of a voice or typed command, sent to Google Gemini when "Cloud understanding" is on. **Processed ephemerally: Yes** | Optional |
| Device or other IDs | Device or other IDs | App functionality (push notification token) | Required |

**Not collected:** the address book (read on the phone; only details a person attaches are saved, see Contacts above), audio (speech is turned into text by the phone's speech service; Bucks
receives no recordings; an audio file attached in chat is a file, under Files and docs), health, calendar, web history, app info and performance (no analytics or crash reporting yet), email, payment card or
bank details.

## Apple: App Privacy

`ios/App/PrivacyInfo.xcprivacy` declares the same types as the table below, and App Store Connect compares the two: change them together.

- Do you or your third-party partners collect data from this app? **Yes.**
- Tracking (used to track people across other companies' apps or websites): **No**, for every type. No App Tracking Transparency prompt is needed.

**Data linked to the user**, every row for **App Functionality** (add **Product Personalization** nowhere; Bucks has no ads or analytics):

| Apple category | Data type | Notes |
|---|---|---|
| Contact Info | Name, Phone Number, Physical Address | Address: delivery addresses |
| Contacts | Contacts | Only the details a person chooses to attach to someone they are synced with (`contact_links`); never the address book |
| Location | Precise Location, Coarse Location | Drivers in the background while online |
| User Content | Photos or Videos, Emails or Text Messages, Other User Content | Chat messages; posts, Moments, attachments, comments, reviews, reports |
| Financial Info | Other Financial Info | UPI ID |
| Purchases | Purchase History | Orders |
| Identifiers | User ID, Device ID | Profile id, Bucks ID code; Device ID: the push notification token |
| Other Data | Other Data Types | Licences and certificates checked by staff; the command text sent to Gemini when "Cloud understanding" is on |

**Not collected:** Health and Fitness, Sensitive Info, Browsing and Search History, Usage Data, Diagnostics,
Email Address, Payment Info (UPI payments happen in the person's own UPI app), Audio Data (on-device speech recognition; if it is set to
use Apple's server, that is Apple's processing, not Bucks').

## Before submitting

1. Fill every `[[…]]` blank in `web/privacy.html`, `web/terms.html` and `web/delete-account.html` (company name and address, Grievance
   Officer, email and phone, hosting region, court city, tax retention period, effective date) and have a lawyer review both texts.
   `scripts/check_legal.sh` fails while any blank is left.
2. Deploy the site: `firebase deploy --only hosting` (from the repo root, signed in to the Firebase project).
3. Open the three URLs on a phone and check them, then paste them into Play Console (App content → Privacy policy, Data safety, Data
   deletion) and App Store Connect (App Privacy, Privacy Policy URL).
