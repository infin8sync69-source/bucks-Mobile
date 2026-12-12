# Cloud AI for the assistant (Tier 2)

Status, 2026-12-08: **built, not live.** Everything below is in the code and off by default (`ai_cloud_enabled = 0`,
`ai_gemini_enabled = 0`). Nothing is applied to the live project, no function is deployed and no AI key is set.

## The tiers

| Tier | Where | Takes | Cost to the person | Cost to Bucks |
|---|---|---|---|---|
| 0 Rules | the phone (`ai/Intent.kt`, `BucksCore/Intent.swift`) | "auto to MG Road", "my orders", "yes" | free, offline | ₹0 |
| 1 On-device model | Android only, FunctionGemma 270M (`ai/FunctionGemmaIntentEngine.kt`, `intent_tier1_enabled`) | the same commands in Hindi, Kannada, Tamil, Telugu, Malayalam and their Latin-letter forms | free, offline | ₹0 |
| 2a Gemini (lite route) | `supabase/functions/assistant` → Gemini Flash | lines the phone could not place, **Indian-language lines first**; short help; Claude's stand-in once the quota is used up | free, never counted | ≈ ₹0.1 a question |
| 2b Claude (reason route) | `supabase/functions/assistant` → Claude Sonnet 5.5 | questions, several steps, price or time limits ("veg biryani under ₹200 in 30 min") | 5 a day free, 50 with an active licence | ≈ ₹0.6–1.2 a question |
| Classic search | the phone | anything else | free | ₹0 |

The gate is `CloudGate` (same rules on both apps, tests in `CloudGateTest.kt` and `AssistantTests.swift`): a line the phone
understood stays on the phone unless it carries a price or time limit or several steps; a question goes to Claude; a line the phone
could not place goes to Gemini when it is in an Indian language (script, romanised words such as "kya", "beku", "venum", or an
Indian voice language picked) or long, and otherwise to the plain results list.

The server can move a question from Claude to Gemini without a release:

- `ai_route_vernacular = 2`: questions written in an Indian language go to Gemini (free) instead of Claude.
- Past the day's quota, when `ai_gemini_enabled = 1`, a Claude question is answered by Gemini and the app says so once, with
  "Upgrade to Pro".

Neither model books, pays, sends or confirms anything. Each answers in text (result cards come from the database, never from the
model's words) or proposes one of the app's own tools; the app checks it (`IntentRouter.accept`, `CloudAssistant.accept`) and runs
it through `execute`, so rides and orders still go through `PendingAction` and the confirmation sheet with biometrics at ₹500 or a
first-time provider. `confirm_pending` is never offered to a model.

## In the Home search bar

The assistant has no button of its own: it lives in Home's search bar, "Search or ask anything", with the mic inside the bar.

- Typing shows the usual results (places, shops, products, people). When the words read like a question or a task (a "?", a command
  word, an Indian script, or 3+ words: `AgentGate` / `isAgentQuery`), an **Ask Bucks: “…”** row comes first; for other words an
  **Ask Bucks about “…”** row comes after the results.
- The keyboard's search key sends a question or a task to the assistant and plain words ("milk") to search, as before.
- The mic in the bar uses the phone's own speech recognition. A spoken question or task goes straight to the assistant and is answered
  aloud; a spoken word or name fills the bar and searches.

The assistant's conversation opens as a panel (Android `ui/screens/AssistantScreen.kt`, route `assistant`; iOS `AskAiSheet`). It
keeps the session's conversation; each reply carries a badge saying who answered (On this phone, Gemini, Claude); Claude's replies
stream in word by word; result cards open the listing; "Cloud AI: N of 5 left today" sits at the top and opens the consent and quota
screen; offline and quota-out notes say what still works. A proposed ride or order opens the app's own confirmation sheet, with
biometrics when the usual rule asks. Colours come from the theme only (no brand colour).

Streaming: with `"stream": true` the function answers as Server-Sent Events (`meta`, `delta`, `done`). A delta is the reply so far,
cut at a clause boundary, with its last words held back until they can no longer change under redaction, redacted, and screened
against `content_screen_terms` before it is sent; once the screen hits, nothing more is streamed and `done` carries the neutral line.
`done` is the same JSON a plain request returns and replaces the streamed text.

## Voice

The mic in the search bar and in the panel uses the phone's own recogniser (Android `SpeechRecognizer`, iOS `SFSpeechRecognizer`)
in the voice language, which follows the app language (English, हिन्दी, ಕನ್ನಡ, தமிழ், తెలుగు, മലയാളം) until the person picks another.
The microphone permission is asked the first time. The transcript goes through the same router, so it counts against the Claude
quota only when it reaches Claude. A spoken question gets a spoken answer through the phone's text-to-speech.
The cloud is told the language and that the reply will be read aloud: one or two short sentences, amounts in words. Audio is never
uploaded or stored. Live voice (a hands-free loop on the phone first, then streaming Sarvam speech-to-text and text-to-speech with
barge-in through `supabase/functions/voice-live`) is designed in [VOICE_LIVE.md](VOICE_LIVE.md); the cloud part needs its own
consent screen and a Privacy Policy change, because audio would then leave the phone.

## What leaves Bucks

Sent to the model: the question as text with phone numbers, UPI ids, e-mail addresses, PINs, OTPs and card-like numbers removed
(`supabase/functions/assistant/redact.ts`), the area name, the language, what is waiting for confirmation, and search rows (name,
category, area, distance, trust votes, price; no descriptions, owners' numbers or exact places). The person's coordinates are used by
Bucks' own database for the search and are never sent to a model. Questions and answers go through the live content filter
(`content_screen_terms`) both ways. Answers lose links and the same personal numbers.

Kept by Bucks (`ai_calls`, `ai_usage`): per question the model, tokens, cost, which tools ran and the outcome; per day the count.
Never the question or the answer.

Consent: one screen on each app, shown the first time the assistant wants the cloud and from Settings. Adults only (the server
refuses an under-18 age band), names Anthropic and Google, says what is kept, and turns off with one tap. Raising
`ai_consent_version` asks everyone again. **Before switching on**: have the lawyer read the consent text and add both processors to
the Privacy Policy; the Gemini key must be on a paid Google account (unpaid Gemini API traffic may be used to improve Google's
products).

## Switches (`public.settings`)

| Key | Default | Meaning |
|---|---|---|
| `ai_cloud_enabled` | 0 | kill switch for both cloud models |
| `ai_free_daily` / `ai_pro_daily` | 5 / 50 | Claude questions a day; "Pro" = at least one licence with VALID TILL ahead and not paused (`billing.sql`). The live project has no billing tables yet, so everyone gets 5 there until `billing.sql` is applied. |
| `ai_cloud_model` | 1 | `ai_models` row for Claude (1 = `claude-sonnet-5-5`) |
| `ai_gemini_enabled` | 0 | the Gemini lite route and the stand-in after the quota |
| `ai_gemini_model` | 10 | `ai_models` row for Gemini (10 = `gemini-flash-latest`; check its prices in that row) |
| `ai_route_vernacular` | 1 | Indian-language questions: 1 Claude, 2 Gemini |
| `ai_consent_version` | 1 | the notice people agreed to |
| `ai_daily_usd_cap` | 25 | all model spend in a day (IST), across everyone; past it the assistant answers "busy" and the phone tiers carry on |
| `rate_assistant_per_hour` / `rate_assistant_lite_per_hour` | 30 / 60 | per person per hour |

The day resets at midnight Asia/Kolkata. A question counts only when Claude answered it; a failed, refused or filtered question costs
the person nothing.

## Cost per question (list prices, ₹94 per US$)

Claude Sonnet 5.5: $2 input, $10 output, $0.10 cache read, $2.50 cache write per million tokens. The tools and the system prompt
(about 1,800 tokens) are the same for everyone and cached; the question and search rows are not.

| Question | Calls | Tokens in / out | Cost, cache warm | Cost, cache cold |
|---|---|---|---|---|
| Claude, with a search ("veg biryani under ₹200 in 30 min") | 2 | ≈ 4,700 / 400 | ≈ $0.0066 (₹0.62) | ≈ $0.013 (₹1.23) |
| Claude, proposing an action ("book an auto to the metro after I finish") | 1 | ≈ 2,000 / 200 | ≈ $0.0025 (₹0.24) | ≈ $0.006 (₹0.56) |
| Gemini Flash, one call with search rows | 1 | ≈ 1,500 / 300 | ≈ $0.0012 (₹0.11) | same |

Measure the real figure from `ai_calls` once it runs (the query is at the end of `supabase/migrations/ai_cloud.sql`).

### Monthly, at the cap

Worst case, using the cold-cache figure ($0.013) for every Claude question:

| Who | Questions a month | Model cost a month |
|---|---|---|
| A free user who uses all 5 every day | 150 | ≤ $1.95 (≈ ₹183) |
| A Pro user who uses all 50 every day | 1,500 | ≤ $19.50 (≈ ₹1,833) |
| 1,000 free users at 20% of the cap (1 a day) | 30,000 | ≈ $200–390 (≈ ₹19k–37k) |
| 1,000 users, 900 free at 1 a day + 100 Pro at 10 a day | 57,000 | ≈ $375–740 (≈ ₹35k–70k) |
| Everyone together, whatever the use | — | ≤ $25 a day = **≤ $750 a month** while `ai_daily_usd_cap` is 25 |

Gemini adds about ₹0.1 per lite line and is held under the same daily cap. Prices exclude GST and bank FX charges.

## To switch on (each step needs the owner's go-ahead)

1. Apply the migration: `supabase/apply_all.sh` (it now ends with `ai_cloud.sql`).
2. In the Anthropic Console create an API key and set it yourself as the Supabase secret `ANTHROPIC_API_KEY` (never paste it into a
   chat or an app). For Gemini, `GEMINI_API_KEY` (paid account) is already used by `ai-assist`.
3. Deploy: `supabase functions deploy assistant --no-verify-jwt` (the function checks the Firebase token itself).
4. Try it with a test account, then `update public.settings set value = 1 where key = 'ai_cloud_enabled';` and, for Gemini,
   `ai_gemini_enabled`.

The older `ai-assist` function (Gemini intent proxy from `main`) is no longer called by these apps; it can be retired once no
installed build uses it.
