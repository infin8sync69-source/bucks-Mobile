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
