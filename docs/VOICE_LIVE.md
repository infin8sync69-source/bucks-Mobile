# Live voice for Ask Bucks

Status, 2026-12-08: **design and server prototype, nothing live.** Builds on the cloud assistant ([CLOUD_ASSISTANT.md](CLOUD_ASSISTANT.md),
PR #32). The server side is `supabase/functions/voice-live` and `supabase/migrations/voice_live.sql`, both off by default
(`voice_live_enabled = 0`). Nothing is applied to the live project, no function is deployed and no speech key exists. The apps have
no live voice code yet; the parity notes in §9 say what each needs.

## 1. Recommendation

Do it in two steps, the free one first.

1. **Hands-free mode on the phone (free, no policy change).** A continuous conversation loop built from what the apps already
   use: the phone's recogniser, the same router and gateway (`voice: true`, `stream: true`), the phone's own text-to-speech
   reading each sentence as it streams in, and barge-in from a small voice detector on the phone. Audio stays with the phone's speech
   service, as the privacy policy already says. Cost to Bucks: ₹0 for speech; the model turns cost what typed questions cost.
2. **Cloud live voice (paid, opt-in, behind its own consent).** For the people and languages where the phone's recogniser is not good
   enough: Kannada, Malayalam, code-mixed Hinglish, noisy shop counters and drivers. Speech goes to **Sarvam Saaras** (streaming
   speech-to-text, `codemix` mode) and answers come back from **Sarvam Bulbul** (streaming text-to-speech). Both run in India. For the
   pilot the transport is a **WebSocket into a Supabase Edge Function in Mumbai** (no LiveKit fee, and next to the database); move to
   **LiveKit** (self-hosted in Mumbai, or LiveKit Cloud once an India region is confirmed in writing) when sessions get longer than
   the Edge Function's wall clock or networks are poor enough to need WebRTC. **Google Chirp 3** is the second vendor if Sarvam fails
   the evaluation or goes down; **Bhashini** is worth an evaluation as a free speech-to-text source but not something to build on until
   its commercial terms and uptime are in writing.

Not recommended now: **Gemini Live** (native speech-to-speech). It is fast and has a free tier, but the model then speaks directly,
so the gateway's tools, redaction, content screen, quota and cards no longer sit between the model and the person; and free-tier
traffic may be used to improve Google's products, which rules the free tier out for users' audio.

## 2. What exists today

Push-to-talk dictation: Android `ui/Voice.kt` (`SpeechRecognizer`, `TextToSpeech`), iOS `BucksUI/Assistant/Voice.swift`
(`SFSpeechRecognizer`, `AVSpeechSynthesizer`). One utterance per tap; the transcript goes through the router (rules → on-device model
→ `CloudGate`) and a spoken question gets a spoken answer. No barge-in, no continuous listening. Voice languages: English, हिन्दी,
ಕನ್ನಡ, தமிழ், తెలుగు, മലയാളം (the app language by default).

## 3. Options compared

Prices are list prices found on 2026-12-08, converted at **₹88 = $1**, before GST. Check them again before launch; the `settings` rows
in §6 hold the rupee prices the cost log uses.

### 3.1 Speech-to-text

| Option | Kannada · Hindi · Tamil · Telugu · Malayalam · Hinglish | Streaming / end of turn | Latency (end of speech → final text) | Accuracy for Bucks (expected; to be measured, §8) | ₹ per minute of audio |
|---|---|---|---|---|---|
| **Phone recogniser** (Android `SpeechRecognizer`, iOS `SFSpeechRecognizer`) | All six on Android with Google's service (on-device packs vary by phone; online otherwise). iOS: Hindi and English solid; check the others per iOS version | Partial results; the phone decides the end of speech (silence ≈ 0.6–1 s) | 0.6–1.2 s | Good for Hindi and Indian English; weaker for Kannada, Malayalam and code-mixed speech, and in noise. Product names in Latin letters inside Kannada speech are a known weak spot | **₹0** |
| **Sarvam Saaras v3** (streaming WebSocket, `codemix` mode) | All six, 22 languages in total, code-mixed speech, language detection | Yes; voice activity events (start / end of speech) | ≈ 0.25–0.5 s (Sarvam quotes under 150 ms for its fastest mode; measure) | Built on Indian speech, including code-mixed and telephone-quality audio; the best expected fit for Hinglish and Kannada | **₹0.49** (pay as you go, per second; ₹0.38 on the Business plan) |
| **Google Chirp 3** (Speech-to-Text v2, `StreamingRecognize`) | All six listed; the Indian languages and the `asia-south1` region were marked **Preview** on 2026-12-08 | Yes | ≈ 0.3–0.6 s in `asia-south1`; +0.25 s if served from the US | Strong multilingual model; Preview status for our languages is the risk | **₹1.41** ($0.016, lower above 500k min/month) |
| **Bhashini** (Government of India, MeitY; IndicConformer-family models; REST and WebSocket) | All six, and most scheduled languages | Yes (WebSocket ASR) | Unknown; public endpoints have no published latency or uptime commitment | Good on clean read speech in published benchmarks; conversational, noisy and code-mixed speech untested | **₹0** for registered developers, as far as public material shows; terms for commercial apps not confirmed |
| **Self-hosted open model** (AI4Bharat IndicConformer, MIT licence) | 22 languages | Needs chunked decoding work; no ready streaming server | Depends on our GPU and engineering | As Bhashini (same model family) | ₹0 per minute, but a GPU in Mumbai costs roughly ₹35,000–60,000 a month and someone has to run it |
| **Gemini Live** (native audio) | Hindi, Kannada, Tamil, Telugu, Malayalam listed | Full duplex with its own turn-taking | Lowest (speech-to-speech) | Good, but it bypasses the gateway (§1) | Free tier (traffic may train Google's models); paid ≈ ₹0.45 in + ₹1.6 out per minute |

### 3.2 Text-to-speech

| Option | Languages | First audio | ₹ |
|---|---|---|---|
| **Phone TTS** (Android `TextToSpeech`, iOS `AVSpeechSynthesizer`) | Hindi everywhere; Kannada, Tamil, Telugu, Malayalam depend on installed voices (Google's TTS has them; iOS voices vary) | ≈ 0.1–0.3 s | **₹0** |
| **Sarvam Bulbul** (streaming WebSocket) | 11: Hindi, Bengali, Tamil, Telugu, Kannada, Malayalam, Marathi, Gujarati, Punjabi, Odia, Indian English | Sarvam claims under 250 ms; an independent test measured 300–400 ms for v3 | **₹2 per 1,000 characters** (v4 Flash) or ₹3 (v3) |
| **Google Cloud TTS** (Chirp 3 HD voices) | Indian languages available; check each voice | ≈ 0.3–0.5 s | ≈ ₹2.6 per 1,000 characters ($30 per million) |
| **Self-hosted** (AI4Bharat Indic Parler-TTS) | 20+ Indian languages | GPU-bound | GPU as above |

### 3.3 Free options, in short

| Free option | Usable for | Catch |
|---|---|---|
| Phone recogniser + phone TTS | **Step 1 (hands-free)**, today, for everyone | Accuracy in Kannada/Malayalam/Hinglish and noise; Android can't run the recogniser and our own microphone at once, so barge-in clips the first syllable (§9) |
| Sarvam's free credit (₹100 at sign-up) | The pilot's first ~100 minutes | One-off |
| LiveKit Cloud Build plan (1,000 agent minutes, 5,000 WebRTC minutes a month) | Trying LiveKit later | Region unconfirmed; free plan limits |
| Bhashini | A free speech-to-text vendor, after evaluation | Terms for commercial use, rate limits, uptime and data handling must be in writing first |
| Self-hosted IndicConformer / Indic Parler-TTS | No per-minute fee | Not free: a GPU and its upkeep |
| Gemini Live free tier | Internal experiments only | Free-tier audio may be used by Google; bypasses the gateway |

## 4. How cloud live voice works

```mermaid
flowchart LR
  PH["Phone<br/>echo-cancelled mic, local voice detector"] -->|"WebSocket: PCM 16 kHz"| VL["voice-live<br/>Edge Function, Mumbai"]
  VL -->|audio| STT["Sarvam Saaras<br/>streaming STT"]
  STT -->|"speech start / text"| VL
  VL -->|"heard {text}"| PH
  PH -->|"ask {text, context}"| VL
  VL -->|"voice: true, stream: true<br/>with the person's token"| GW["assistant gateway<br/>ai_begin, redaction, screen"]
  GW -->|"delta / done"| VL
  VL -->|sentences| TTS["Sarvam Bulbul<br/>streaming TTS"]
  TTS -->|audio| VL
  VL -->|"audio + reply {cards, action}"| PH
```

- **The phone stays the router.** The server sends what it heard; the phone runs its own tiers first, exactly as for typed text, and
  only then asks the cloud. So "haan" / "yes" confirms through the app's own confirmation sheet (with biometrics where the usual rule
  asks), "my orders" opens the screen on the phone, and only questions reach Claude and count against the quota. A line the phone
  answered itself can still be spoken in the same voice (`say`).
- **Every cloud turn is an ordinary gateway call** with the person's own token: `ai_begin` applies the cloud AI consent, the Claude
  quota, the rate limit and the model spend cap; redaction and the content screen run both ways; cards come from the database. Nothing
  is booked, paid, sent or confirmed by voice alone.
- **Streaming answers:** the gateway's deltas are cut into sentences and each goes to text-to-speech as soon as it is complete. If a
  turn has not produced a sentence in 0.9 s, a short holding line is said ("ಒಂದು ಕ್ಷಣ, ನೋಡುತ್ತಿದ್ದೇನೆ."). If the content screen replaces
  an answer midway, the queued audio is dropped and the neutral line is said.
- **Barge-in:** when the person starts speaking while the assistant is thinking or speaking, the gateway call is cancelled, the
  text-to-speech stream is closed (so no stale audio can arrive), and the phone is told to drop its buffer. The phone does the same
  on its own the moment its voice detector fires, which is faster than waiting for the server.
- **Limits:** a session lasts at most `voice_session_max_seconds` (300 s; the Edge Function's wall clock is 400 s on paid plans) and
  the phone reconnects to go on; 45 s without speech ends it; every 30 s `voice_check` may end it (kill switch, consent withdrawn,
  rupee cap).

### 4.1 Latency budget (end of speech → first audio)

| Step | Hands-free (phone) | Cloud live (Sarvam) |
|---|---|---|
| End of speech detected | 0.6–1.0 s (phone's silence timeout) | 0.25–0.5 s (Sarvam's voice events) |
| Final text | included | 0.15–0.25 s |
| Phone routes it (one round trip) | 0 | ≈ 0.1 s |
| Answered on the phone (rules, on-device model) | ≈ 0.05 s | ≈ 0.05 s |
| … or gateway to the first sentence (Gemini / Claude, warm) | 0.6–1.2 s | 0.6–1.2 s |
| First audio | 0.1–0.3 s (phone TTS) | 0.25–0.4 s (Bulbul) |
| **Total, cloud answer** | **≈ 1.4–2.5 s** | **≈ 1.4–2.4 s** |
| **Total, phone answer** | ≈ 0.8–1.3 s | ≈ 0.8–1.2 s |

The two are close for cloud answers; the cloud path wins on recognition quality in our harder languages and on turn-taking
(Sarvam's voice events end a turn sooner and barge-in is cleaner), not on raw speed. Target: median ≤ 1.5 s, p95 ≤ 2.5 s. Levers:
the holding line, prefetching the context frame when speech starts, and the `lite` route (Gemini) for short spoken lines.

## 5. Cost

Per minute of open cloud session, assuming the person speaks ~25 s, the assistant speaks ~25 s (≈ 330 characters) and three turns,
of which about one reaches a cloud model:

| Item | Sarvam, WebSocket (pilot) | Sarvam over LiveKit Cloud | Google Chirp 3 + Google TTS | Hands-free (phone) |
|---|---|---|---|---|
| Speech-to-text (whole session streamed, for barge-in) | ₹0.49 | ₹0.49 | ₹1.41 | ₹0 |
| Text-to-speech (330 characters) | ₹0.66 (v4 Flash) | ₹0.66 | ₹0.87 | ₹0 |
| Transport | ≈ ₹0.02 (Supabase egress) | ≈ ₹0.88 ($0.01 agent minute) + plan | ≈ ₹0.02 | ₹0 |
| Model turns (mostly Gemini; Claude counts against the 5 a day) | ≈ ₹0.45 | ≈ ₹0.45 | ≈ ₹0.45 | ≈ ₹0.45 |
| **₹ per minute** | **≈ ₹1.6** | **≈ ₹2.5** | **≈ ₹2.75** | **≈ ₹0.45** (model only) |

Sending audio only while the phone's detector hears speech (plus while the assistant talks, for barge-in) brings speech-to-text down
by about a third; the table does not count on it.

Monthly, if each person who uses live voice talks for **10 minutes a month**:

| People using live voice | Minutes a month | Sarvam, WebSocket | Sarvam + LiveKit Cloud | Chirp 3 + Google TTS | Hands-free (phone) |
|---|---|---|---|---|---|
| **1,000** | 10,000 | **≈ ₹16,000** (₹11,500 speech + ₹4,500 models) | ≈ ₹29,000 (incl. the $50 plan) | ≈ ₹27,500 | ≈ ₹4,500 |
| **10,000** | 100,000 | **≈ ₹1,60,000** (₹1,15,000 speech + ₹45,000 models) | ≈ ₹2,90,000 (incl. the $500 plan) | ≈ ₹2,75,000 | ≈ ₹45,000 |

Worst case, everyone at the free allowance (5 minutes a day): 150 minutes a month each, ≈ ₹240 a person on the Sarvam path. The
rupee cap bounds it: `voice_daily_inr_cap = 1000` stops speech services at ₹1,000 a day (≤ ₹30,000 a month), and the model side stays
under `ai_daily_usd_cap`. At 10,000 people × 10 minutes the speech bill is ≈ ₹3,800 a day, so the cap must be raised to about ₹4,000
before that scale, or the allowance lowered. Pro (an active licence) gets 30 minutes a day.

## 6. Server prototype

| File | What it does |
|---|---|
| `supabase/migrations/voice_live.sql` | Switches, `ai_voice_consents`, `ai_voice_sessions` (seconds, characters, turns, barge-ins, cost in paise; no audio, no text), `voice_quota`, `voice_consent_give` / `_withdraw`, `voice_begin` (as the person: both switches, adults only, cloud AI consent, voice consent, today's seconds with open sessions holding theirs, `rate_hit('voice_live')`, the rupee cap), `voice_check` and `voice_finish` (service role). Listed in `apply_all.sh` after `ai_cloud.sql`. |
| `supabase/tests/voice_live_scenarios.sql` | Off by default, both consents, minors refused, 300 s a day and per-session caps, open sessions holding seconds, the new day, Pro's 1800 s, `voice_check` stopping on the switch / withdrawal / cap, finishing twice, who may call what. Runs in the database CI. |
| `supabase/functions/voice-live/index.ts` | The WebSocket: token in the first message (never in the URL), `voice_begin`, Sarvam streams, gateway calls with the person's token, timers, `voice_check`, `voice_finish`. |
| `supabase/functions/voice-live/session.ts` | Transport- and vendor-free session: routing handshake, sentence cutting, holding line, status lines, barge-in, usage and cost. A LiveKit worker would reuse it unchanged. |
| `supabase/functions/voice-live/session_test.ts` | 31 cases with fake speech services and gateway: `node --experimental-strip-types supabase/functions/voice-live/session_test.ts` |
| `supabase/functions/voice-live/sarvam.ts` | Sarvam's two WebSockets. **Not yet run against Sarvam**: check the message shapes against Sarvam's docs before the first deploy (listed at the top of the file). |

Switches (`public.settings`):

| Key | Default | Meaning |
|---|---|---|
| `voice_live_enabled` | 0 | kill switch; also needs `ai_cloud_enabled = 1` |
| `voice_consent_version` | 1 | raise to ask everyone again |
| `voice_free_daily_seconds` / `voice_pro_daily_seconds` | 300 / 1800 | open-session seconds a day |
| `voice_session_max_seconds` | 300 | one connection |
| `voice_daily_inr_cap` | 1000 | speech services, all users, per IST day |
| `voice_stt_paise_per_min` / `voice_tts_paise_per_kchar` | 49 / 200 | prices for the cost log and the cap |
| `rate_voice_live_per_hour` | 20 | new sessions per person per hour |

Keys: `SARVAM_API_KEY` only in the function's secrets. No key in any app: the phones talk only to `voice-live` with their Firebase
ID token.

To switch on (owner, after §7 and §8): apply `voice_live.sql` with `apply_all.sh`; `supabase secrets set SARVAM_API_KEY=…`;
`supabase functions deploy voice-live --no-verify-jwt`; set `voice_live_enabled = 1` for a test account first (it is a global switch,
so do it when the apps that ship the button are on internal testing only).

## 7. Consent and privacy

### 7.1 The live voice consent screen

Shown before the first live voice session, from the assistant's wave button and from Settings › Cloud AI › Live voice. Adults only;
the cloud AI consent is asked first if it is missing. Same layout as the cloud AI screen (`AiConsentScreen.kt`,
`CloudAiConsentView.swift`); text to be read by the lawyer and translated into the six app languages:

> **Talk to Ask Bucks**
>
> Live voice lets you talk and interrupt, like a phone call. To do that, **your voice leaves your phone** while live voice is on.
>
> - **What is sent:** the sound from your microphone while the live voice screen is open, and the assistant's answers as text.
> - **Who processes it:** Sarvam AI (India) turns your speech into text and the answers into speech. The text of your questions goes
>   to the cloud AI you already agreed to (Anthropic or Google), as when you type.
> - **What Bucks keeps:** no recordings and no transcripts. Only how long you talked and how many questions you asked, to count your
>   daily minutes.
> - **Limits:** 5 minutes a day (30 with Bucks Pro). Live voice never books, pays or confirms anything: you still tap to confirm.
> - **You can stop any time:** close the screen, or turn live voice off here. The microphone button without live voice keeps working
>   as before, and its audio stays with your phone's speech service.
>
> [ Turn on live voice ]  [ Not now ]

Shown while live: a clear "Live" indicator with the minutes left, the system microphone indicator, and a stop button. Live voice
never starts by itself, never runs in the background, and stops when the app leaves the screen.

### 7.2 Privacy policy change

In `docs/legal/privacy.md` › Technical data, replace the **Voice search** row with two rows (apply when live voice is switched on,
not before):

| Data | Why | Shared with |
|---|---|---|
| **Voice search and hands-free mode** (only when you tap the microphone) | Turning what you say into a search, a command or a question, and reading answers aloud | Your phone's speech service (for example Google) converts it to text. Bucks receives only the text, never the audio |
| **Live voice** (only if you turn it on, while the live voice screen is open; adults only) | Talking with the assistant and interrupting it | Your voice is streamed to Sarvam AI in India, which turns it into text and turns the answers into speech; it is not used to train their models [confirm in Sarvam's agreement]. The text goes to the cloud AI you agreed to, as when you type. Bucks does not record or keep the audio or the words; we keep only how long you talked and how many questions you asked, for 13 months [match the cloud AI row]. You can turn it off in Settings › Cloud AI |

and add Sarvam AI to the list of processors. The current sentence "Bucks receives only the text, never the audio" then stays true for
the microphone button and hands-free mode only.

Store forms, when it ships: Play Data safety — **Audio › Voice or sound recordings: collected** (shared with a processor, processed
ephemerally, not stored, optional, for app functionality); remove "Audio is not collected" from `store/PLAY_CONSOLE.md`. App Store —
Audio Data: collected for App Functionality, not linked to identity and not used for tracking, if Sarvam confirms it keeps nothing
after processing; update `store/APP_STORE_CONNECT.md`, `PrivacyInfo.xcprivacy` and the microphone purpose string ("…for voice
commands, live voice with the assistant, and the sound in videos you record").

Before launch, in writing from Sarvam: where audio is processed (India), retention (none, or how long), no training on our audio,
a data processing agreement under the DPDP Act, 2023.

## 8. Evaluation before choosing for good

- **Set:** 40 utterances per language — Kannada, Hindi, Tamil, Telugu, Malayalam, Hinglish — taken from `ml/intent/eval_set_v3.jsonl`
  plus ten open questions each, read by two native speakers each, in a quiet room and at a shop counter / on a two-wheeler.
- **Measure:** word error rate, and what matters more, **router accuracy end to end** (did the right tool or answer come out), plus
  end-of-speech → first-audio latency, for: the phone recogniser (Android and iOS), Sarvam Saaras, Chirp 3, and Bhashini.
- **Pass:** cloud live voice is worth its cost where it beats the phone recogniser by ≥ 10 points of router accuracy in that language;
  where it does not, that language stays on hands-free mode.

## 9. Parity notes (Android and iOS)

Neither app has live voice code yet. Both build the same two pieces, behind the same server switches, reading `voice_quota()`.

| Piece | Android | iOS | Same on both |
|---|---|---|---|
| **Hands-free mode (step 1)** | A loop in `ui/Voice.kt`: `SpeechRecognizer` for one utterance → router → speak each streamed sentence with `TextToSpeech` (`QUEUE_ADD`) → while speaking, an `AudioRecord` (`VOICE_COMMUNICATION`, with `AcousticEchoCanceler` / `NoiseSuppressor` when available) runs an energy voice detector; on speech, stop TTS, release `AudioRecord`, start the recogniser. Android can't run both on one microphone on most phones, so the first ~0.3 s of a barge-in can be clipped | `VoiceRecognizer` in `BucksUI/Assistant/Voice.swift` stays running with `AVAudioEngine` and `inputNode.setVoiceProcessingEnabled(true)` (echo cancellation) while `Speaker` talks, so barge-in is cleaner; stop `AVSpeechSynthesizer` on the first partial result | Same voice languages, same router, same "Live / Stop" bar, ends when the screen closes; no consent beyond the microphone permission |
| **Cloud live voice client (step 2)** | New `ai/LiveVoice.kt`: Ktor WebSocket (OkHttp engine is already a dependency) to `/functions/v1/voice-live`; `AudioRecord` 16 kHz mono 16-bit with echo cancellation, 20 ms frames; `AudioTrack` (`USAGE_ASSISTANT`) for PCM at the `tts_start` rate; audio focus | New `BucksCore/LiveVoice.swift`: `URLSessionWebSocketTask`; `AVAudioSession` `.playAndRecord` / `.voiceChat`; `AVAudioEngine` input with voice processing, `AVAudioConverter` to 16 kHz Int16; `AVAudioPlayerNode` for playback | The protocol at the top of `voice-live/index.ts`; first message `start {token, lang}`; on `heard`, run the existing router and send `ask` or `say`; on `barge`, flush playback; on `reply`, show cards / open the confirmation sheet exactly as the chat panel does; refresh the token with `token` if it is near expiry; reconnect on `bye {reason: time}` while allowance remains |
| **Local barge-in** | Energy detector on the `AudioRecord` stream while playing; on speech, stop `AudioTrack`, send `barge` | Same on the engine tap; stop the player node, send `barge` | Threshold tuned on the evaluation recordings; ignore the first 200 ms of playback |
| **Consent and settings** | `ui/screens/AiConsentScreen.kt` gets a Live voice section; route under `settings/cloud-ai` | `Screens/Settings/CloudAiConsentView.swift` gets the same section | §7.1 text; `voice_consent_give(version)` / `voice_consent_withdraw()`; adults only |
| **Entry** | Wave button in the assistant panel (`AssistantScreen.kt`) next to the mic, shown when `voice_quota().enabled` | Same in `AskAiSheet` | Never auto-starts; minutes left on the bar; drivers moving above 10 km/h get short status answers only (VOICE_AND_VISION §1.4) |
| **Strings** | `values*/strings.xml` | `Localizable.strings` | Consent, bar, errors in the six app languages |

When either app ships a piece, add a row to [PARITY.md](PARITY.md).

## 10. Open questions

- Sarvam's agreement: India-only processing, retention, no training, DPA (§7.2).
- Bhashini: written terms for a commercial app, rate limits, uptime; then evaluate it as the free vendor.
- LiveKit Cloud: an India region for media and agents, in writing, before moving off the WebSocket.
- A barged-in Claude answer that had already finished on the server still counts against the daily five (the gateway finishes the
  call). Acceptable for the pilot; refund it later if people notice.
- The global model spend cap (`ai_daily_usd_cap`) does not include speech; speech has its own rupee cap. A single combined cap would
  need a change in `ai_cloud.sql`'s `ai_begin`.
