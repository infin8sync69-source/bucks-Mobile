# Bucks End-to-End Encryption (E2EE) Architecture

> **Status:** Public-key directory & policy boundary shipped in [e2ee_keys.sql](file:///home/infin8sync/bucks-Mobile/supabase/migrations/e2ee_keys.sql). **Do not ship homegrown ciphers** — message ciphertext turns on only after integrating the audited Rust core below.

## 1. Why `OpenMLS` (MIT) / `vodozemac` (Apache-2.0) Instead of `libsignal` (AGPL-3.0)
- **`libsignal`** is **AGPL-3.0** (strong copyleft requiring source release of server/client modifications or a commercial license).
- **`OpenMLS` (MIT)** implements IETF **MLS (RFC 9420)** with native scalable group forward secrecy and post-compromise security — ideal for Bucks `DIRECT` and `GROUP` chats.
- **`vodozemac` (Apache-2.0)** implements Matrix's Olm/Megolm if a Signal-like 1:1 Double Ratchet is preferred.

## 2. Hard Scope Boundary
- **Allowed:** `DIRECT` 1:1 chats and opt-in private `GROUP` chats (`enable_conversation_e2ee`).
- **Disallowed:** `LISTING` / shop / order / delivery chats (enforced server-side in `enable_conversation_e2ee`) so multi-admin shop desks, automated order cards, and dispute support remain readable.

## 3. What Remains to Turn Ciphertext On (Phase E1)
1. **Rust core via UniFFI** (`openmls` crate compiled into Android `.aar` + iOS `.xcframework`):
   - Generates per-device signing identity + `KeyPackage` locally inside Android Keystore / iOS Keychain (never uploaded as private keys).
   - Calls `register_e2ee_device(...)` and fetches peer bundles via `fetch_e2ee_key_packages(...)`.
2. **Envelope format** inside `messages.body` (e.g., `mls1:<base64>`) + encrypted attachments (AES-256-GCM random file key sent inside the MLS message).
3. **Push privacy:** `supabase/functions/notify/index.ts` sends `"New encrypted message"` when `conversation_e2ee.enabled = true`; clients decrypt inside `BucksMessagingService` (Android) and a `UNNotificationServiceExtension` (iOS).
4. **Key backup & safety numbers:** Encrypted recovery PIN backup + QR safety-number compare in chat info.
5. **Legal check (India IT Rules 2021 / DPDP):** Confirm "first originator" traceability posture with counsel before marketing full E2EE; user-initiated abuse reports attach client-decrypted message + cryptographic proof.

## 4. Call Media E2EE (Fastest First Win)
LiveKit Cloud already uses DTLS-SRTP transport encryption. Enabling frame-level **SFrame / AES-GCM** (`FrameCryptor` / `E2EEManager` in `livekit-android` and `client-sdk-swift`) encrypts audio/video frames end-to-end between participants with a per-room shared key derived outside LiveKit Cloud — zero changes to chat storage.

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
