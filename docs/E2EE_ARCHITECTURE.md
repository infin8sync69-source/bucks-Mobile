# Bucks End-to-End Encryption (E2EE) Architecture

> **Status:** Phase E1 (encrypted direct chats) is built and **off**: the settings row `chat_e2ee_on` is 0 until a human security review
> (§7) and legal advice on traceability (§6). The key directory is [e2ee_keys.sql](../supabase/migrations/e2ee_keys.sql), the delivery
> service and guards are [chat_e2ee.sql](../supabase/migrations/chat_e2ee.sql), the crypto core is [crypto/](../crypto/README.md).
> **Do not ship homegrown ciphers:** every message cipher is OpenMLS; attachments use AES-256-GCM from the platform (CryptoKit, javax.crypto).

## 1. Why `OpenMLS` (MIT) / `vodozemac` (Apache-2.0) Instead of `libsignal` (AGPL-3.0)
- **`libsignal`** is **AGPL-3.0** (strong copyleft requiring source release of server/client modifications or a commercial license).
- **`OpenMLS` (MIT)** implements IETF **MLS (RFC 9420)** with native scalable group forward secrecy and post-compromise security — ideal for Bucks `DIRECT` and `GROUP` chats.
- **`vodozemac` (Apache-2.0)** implements Matrix's Olm/Megolm if a Signal-like 1:1 Double Ratchet is preferred.

## 2. Hard Scope Boundary
- **Allowed:** `DIRECT` 1:1 chats and opt-in private `GROUP` chats (`enable_conversation_e2ee`).
- **Disallowed:** `LISTING` / shop / order / delivery chats (enforced server-side in `enable_conversation_e2ee` and `e2ee_start_group`) so multi-admin shop desks, automated order cards, and dispute support remain readable.
- **Phase E1 encrypts DIRECT chats only.** Opt-in GROUP encryption is a follow-up: `e2ee_start_group` refuses a group chat with `BK_FEATURE_OFF`.

## 3. Phase E1: how it works

### 3.1 Crypto core (`crypto/`, Rust, UniFFI)
One `MlsClient` per phone and signed-in profile. Ciphersuite `MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519`. The API is narrow:

| Call | Does |
|---|---|
| `MlsClient.new(profileId)` / `MlsClient.restore(state)` / `exportState()` | a new identity / the saved one / the bytes to save after every change |
| `identityKey()`, `keyPackage()` | the public signature key and a last-resort key package, for `e2ee_register_device` |
| `createGroup(peers)` → `{groupId, welcome, epoch}` | a new group with those devices; pending until `confirm` or `abandon` |
| `join(welcome, allowedProfiles)` → groupId | refuses a Welcome whose group holds anyone not in the chat |
| `commitChanges(groupId, add, removeIdentityKeys)` → `{commit, welcome?, fromEpoch}`, `confirm`, `discard` | add/remove devices or rotate keys; two-phase so the server picks one commit per epoch |
| `processCommit(groupId, commit, allowedProfiles)` | applies a commit from the log; refuses one adding a stranger |
| `encrypt(groupId, bytes)` / `decrypt(groupId, bytes)` → `{plaintext, senderProfileId, senderIdentityKey, epoch}` | application messages |
| `exportSecret(groupId, label, context, len)` | MLS exporter secret, for call keys later |
| `safetyNumber(myId, myKeys, theirId, theirKeys)` | the 60-digit number both phones show |

A key package must name the profile and carry the signature key of its directory row, or it is refused. MLS can't decrypt the sender's
own messages, and a message can be decrypted only once (its key is deleted at once), so **each phone keeps the plaintext it shows**
(§3.4).

### 3.2 Keys at rest
- The Rust side never touches a file. After every call that changes state the app takes `exportState()` (the signing key and all group
  secrets) and seals it with **AES-256-GCM under a wrapping key the platform keystore holds**:
  - Android: a non-exportable AES-256 key in the Android Keystore (`bucks_e2ee_wrap_v1`, GCM, no user authentication so pushes and
    background sync work), in `noBackupFilesDir/e2ee/`.
  - iOS: a random 256-bit key in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synchronised), CryptoKit
    `AES.GCM`, in Application Support `e2ee/` excluded from backup.
- The wrapping key never leaves the keystore on Android (encryption runs inside it). On iOS the key is read into memory to seal and open.
- The same wrapping key seals the per-message plaintext cache. Nothing of it reaches backups or the server.
- No backup in E1: **if a phone is lost or Bucks is reinstalled, its encrypted history is gone.** The apps say so on the safety-number
  screen. Key backup with a recovery PIN is a follow-up.

### 3.3 Server (chat_e2ee.sql, additive)
- `e2ee_register_device(identity_key, key_package, label) → device id` (base64 strings). One phone per account in E1: registering retires
  the account's other devices. Switch off → `BK_FEATURE_OFF`.
- `conversation_e2ee` (read it directly; members only): `enabled`, `epoch` (the MLS epoch), `mls_group_id` (base64), `mls_devices`.
  A chat is encrypted when `enabled and mls_group_id is not null` (`e2ee_active`).
- `e2ee_start_group(conversation, device, group_id, welcome, recipients uuid[]) → 1`: DIRECT only, switch on, every other member has a
  registered device among `recipients` (i.e. runs a new build). `BK_E2EE_EXISTS` if a live group already exists: abandon yours, join theirs.
- `e2ee_commit(conversation, device, group_id, from_epoch, commit, welcome?, added uuid[], removed uuid[]) → new epoch`. One commit per
  epoch: `BK_E2EE_EPOCH` means someone else's came first (discard, process the log, retry). `BK_E2EE_NOT_IN`: this phone isn't in the
  group yet; wait for the other side to add it.
- `e2ee_handshakes` (select; members): `kind` WELCOME (only the account whose device is in `recipients` sees it) or COMMIT, `epoch`,
  `group_id`, `sender_device`, `payload` (base64). Process commits in `epoch` order.
- `bk_e2ee_guard` (before insert on messages): a client's envelope is refused outside an encrypted chat (`BK_E2EE_NOT_ON`) and must carry
  no `card` and no `attachment`; with the switch on, readable text from a client into an encrypted chat is refused (`BK_E2EE_REQUIRED`,
  e.g. an old build on a second phone). Server-written messages (plan, call and moment-reply cards) pass and stay readable.
  Encrypted messages can be deleted, not edited.
- Bucket `chat-e2ee`: `application/octet-stream` only, path `<conversation id>/<random uuid>.bin`, upload only into an encrypted chat.
- `e2ee_attach_report_text(report, text)`: right after `report_content` on an encrypted message, the reporter's phone adds the text it
  decrypted (once, within 10 minutes). It becomes the report's snapshot, prefixed "Decrypted on the reporter's phone:"; the ciphertext
  is kept in `reports.e2ee_original`.
- Push: `notify` sends "New encrypted message" for an envelope. The apps show that text as is.

### 3.4 Apps
- **Switch** `chat_e2ee_on` (settings row; missing = off). While 0: no registration, no new groups, and sending is readable text as today,
  even in a chat encrypted earlier (kill switch). Envelopes already received are still decrypted for display.
- **Envelope**: `messages.body = "mls1:" + base64(MLS message)` (standard alphabet, padded, no line breaks), nothing else readable, and
  `card`/`attachment` columns null. Inside, UTF-8 JSON, the same on both apps:
  `{"v":1,"text":"…","card":{"kind":"listing","id":"<uuid>"},"file":{"path":"<conv>/<uuid>.bin","name":"…","mime":"image/jpeg","size":123,"width":640,"height":480,"key":"<b64 32 bytes>","nonce":"<b64 12 bytes>"}}`
  (`card` and `file` optional; unknown keys ignored). The plaintext is at most 8000 bytes.
- **When a chat is encrypted**: a DIRECT chat, switch on, this phone supports it (native library loaded), and both people have a
  registered device. The first phone to open the chat starts the group; the other joins from its Welcome.
- **Opening a chat**: read `conversation_e2ee`; join from my Welcome if I have no group; process commits from my epoch on; then
  reconcile devices with `fetch_e2ee_key_packages([members])` (add devices missing from the group, remove members whose key is no longer
  in the directory) in one `commitChanges` + `e2ee_commit`.
- **Display**: decrypt in `created_at` order, check the MLS sender's profile equals the message's `sender_id` (else treat as unreadable),
  keep the plaintext in the sealed cache by message id. Own messages are cached when sent.
- **Fallback copy (same English on both apps):**
  - can't decrypt because this build or phone has no E2EE support: "Encrypted message, update Bucks to read it"
  - supported but no key for it (history from before this phone joined, or a lost key): "Encrypted message this phone can't read"
  - inbox preview of an envelope: "Encrypted message"
  - chat header line: "End-to-end encrypted" (with a lock; tap opens Safety number)
  - sending while the group is being set up: "Setting up encryption. Try again in a moment."
  - server `BK_E2EE_REQUIRED`: "This chat is end-to-end encrypted. Update Bucks to send messages here."
  - text over 8000 bytes: "This message is too long to send encrypted. Split it into shorter messages."
  - a scanned code that isn't one: "That isn't a Bucks safety number code."
- **Safety number screen** ("Safety number"): the 60 digits in 12 groups of 5, a QR code of `bucks-sn:1:<60 digits>`, and
  "Compare this number with %s's phone, in person or by scanning their code. If they match, nobody else can read this chat.",
  "Messages are stored only on this phone. If you lose it or reinstall Bucks, your encrypted chat history can't be recovered."
  Scanning their code answers "Numbers match" or "Numbers don't match. %s may have a new phone, or someone may be in the middle."
- **Cards**: `{kind,id}` travels inside the ciphertext and the app resolves it with `resolve_cards`, as for readable messages.
- **Scam Shield** runs on the decrypted text. **Reports** of an encrypted message call `report_content`, then `e2ee_attach_report_text`.
- **Attachments**: a random 256-bit key and 96-bit nonce per file, AES-256-GCM (tag appended), uploaded to `chat-e2ee`; the key and
  nonce travel inside the MLS message.
- **Push**: "New encrypted message" (the server's text). Decrypting in a Notification Service Extension (iOS) or in
  `BucksMessagingService` (Android) is a follow-up.

## 4. Call Media E2EE (Fastest First Win)
LiveKit Cloud already uses DTLS-SRTP transport encryption. Enabling frame-level **SFrame / AES-GCM** (`FrameCryptor` / `E2EEManager` in `livekit-android` and `client-sdk-swift`) encrypts audio/video frames end-to-end between participants with a per-room shared key derived outside LiveKit Cloud — zero changes to chat storage. `MlsClient.exportSecret` can derive that key for a direct chat's calls once chats are encrypted.

### 4.1 Phase 1 (built): the call provider can't listen in
Backend: [call_media_keys.sql](../supabase/migrations/call_media_keys.sql), tests in `supabase/tests/call_media_keys_scenarios.sql`. Apps: `data/CallEncryption.kt` + `ui/calls/CallRoomEncryption.kt` (Android), `BucksCore/CallEncryption.swift` + `App/CallRoomEncryption.swift` (iOS). Off until `settings.call_e2ee_on = 1` (missing row = off).

- **What is encrypted:** the audio and video frames of **1:1 calls**, with LiveKit's own frame encryption (SFrame, AES-GCM) and LiveKit's key provider in shared-key mode with its default ratchet settings (`BaseKeyProvider`, `E2EEOptions`). Bucks adds no cipher and no key derivation of its own: LiveKit derives the AES key from the shared key. Data packets are not encrypted on either app (iOS uses `E2EEOptions`, not `EncryptionOptions`, to match Android); calls send none.
- **The key:** the caller's phone makes 32 random bytes per call (`SecureRandom` / `SecRandomCopyBytes`), standard base64, and stores it with `offer_call_key` in `call_media_keys`. Only the call's caller and callee can read the row (RLS) or ask for it (`call_media_key`); it is never sent over Realtime. It is deleted when the call ends however it ends (trigger on `calls.status`), and after 24 hours at the latest (reads ignore it, `purge_call_media_keys()` deletes it hourly under pg_cron and on every offer).
- **Not end-to-end:** the Bucks server hands the key over, so Bucks could in principle read it. LiveKit Cloud can't. The apps therefore say "Encrypted so the call provider can't listen in", never "end-to-end encrypted".
- **Capability (both phones or neither):** installed old builds don't encrypt, and a phone without the key hears only noise. The signal is the callee's answer: a new build answers with `answer_call_e2ee`, which accepts the key in the same transaction that moves the call to `ANSWERED`; an old build answers with `answer_call` and the key is never accepted. The caller's phone connects to the room only after it sees `ANSWERED`, then asks `call_media_key`: a key means both phones encrypt, null means neither does. Because accept and answer are one transaction (with the `calls` row locked), the answer can't change afterwards, and a callee signed in on an old and a new phone can't split the call. A per-profile or per-device flag was rejected: it can't tell which of someone's phones will pick up. Cost: the caller joins the room about a second after the answer instead of while it rings.
- **Group calls:** never encrypted in phase 1. Anyone can be invited to a group room, including people on old builds, and LiveKit can't mix encrypted and plain participants. So an encrypted 1:1 call can't be turned into a group call: the backend refuses it (`call_media_keys_no_promote`, "You can't add people to an encrypted call yet.") and the apps show that message on Add. A 1:1 call that already became a group room is never encrypted (`answer_call_e2ee` won't accept a key for it).
- **Fallbacks:** switch off, old backend (function missing), old callee, or a key that expired → the call connects unencrypted exactly as before. A lost connection while reading the key → the app shows "Try again" rather than guessing.
- **In the call:** a small lock line ("Encrypted so the call provider can't listen in") shows only while the room is connected with encryption on; if the other phone's media fails to decrypt it turns into "Can't decrypt this call. Hang up and call again."

### 4.2 Phase 2 (after encrypted chats): truly end-to-end
Once a chat has an MLS group (section 3), both phones derive the call key from the MLS group's exporter secret (`MLS-Exporter("bucks call", call_id, 32)`) instead of fetching it, and the backend stops storing keys for that chat. The server never sees the key, which makes calls end-to-end encrypted; only then may the apps say so. Group calls can be encrypted the same way, since every member of the MLS group can derive the key.

## 5. Build
- `crypto/` is built in CI, never committed as binaries (the static library is ~55 MB per architecture). The generated bindings are
  committed (text, reviewed in diffs) and CI checks they match the Rust code: `scripts/crypto/bindings.sh --check`.
- Android: `scripts/crypto/build-android.sh` (cargo-ndk, arm64-v8a, armeabi-v7a, x86_64, 16 KB pages) writes
  `crypto/target/android-jniLibs/`, which Gradle packages when present. Without it the app builds and runs with E2EE unavailable.
- iOS: `scripts/crypto/build-apple.sh` writes `ios/Frameworks/BucksCryptoFFI.xcframework` (iOS, iOS Simulator arm64, macOS).
  `Package.swift` adds the `BucksCrypto` target only when it exists; without it the package builds with E2EE unavailable.

## 6. Legal (India IT Rules 2021 / DPDP)
Confirm the "first originator" traceability posture with counsel before turning on or marketing E2EE. User reports attach the
client-decrypted message; a cryptographic proof (message franking) is a later phase. iOS export compliance: the app now carries
non-exempt-looking encryption code (MLS); `ITSAppUsesNonExemptEncryption` stays `false` only if counsel confirms the mass-market
exemption applies and the annual self-classification is filed.

## 7. Before `chat_e2ee_on` goes to 1: human security review
- **Nudity reports on encrypted photos don't count yet.** `report_nudity` (nudity_flags.sql) counts a report only when the server can
  see that the message carried a photo or video, and an encrypted message hides that. So the report reaches the staff queue with the
  reporter's copy, but it never counts toward a ban. Decide how the server learns "this message had media" before switching on. For
  example, record the sender's `chat-e2ee` upload in that chat (metadata the server already sees) and count reports against it.
  A ban itself already holds in encrypted chats: a banned person can't upload into `chat-e2ee` (`bucks_chat_e2ee_media_ban`), which
  also blocks encrypted voice notes.
- crypto/src/lib.rs: configuration (suite, padding, past epochs, ratchet tolerances), key package checks, Welcome/commit authorisation
  (`allowedProfiles`), sender check, state format.
- Last-resort key packages reused from the directory (no one-time key packages in E1) and the one-phone-per-account rule.
- The directory is trusted to map profile → key: safety numbers are the only defence against a malicious server adding a key. No
  key-change warning yet.
- `openmls_memory_storage` serialised as a whole after each change (the crate calls itself "for testing and prototyping"); old
  snapshots are overwritten, not securely erased.
- The wrapping-key design (§3.2), the plaintext cache, and that iOS holds the wrapping key in memory.
- chat_e2ee.sql: RLS, who may start/replace a group, commit ordering, the guard triggers, the report text path.
- What stays readable to the server: who talks to whom and when, message sizes (padded to 64 bytes), reply links, plan/call/moment
  cards, and report text.
