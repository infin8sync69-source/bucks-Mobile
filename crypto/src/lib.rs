//! Bucks end-to-end encrypted chats (Phase E1): a narrow wrapper around OpenMLS (MLS, RFC 9420), exported to Kotlin and Swift with
//! UniFFI. All cryptography is OpenMLS with its RustCrypto provider: this crate adds no cipher of its own. See crypto/README.md.
//!
//! One `MlsClient` is one device of one Bucks profile. It holds an Ed25519 signing identity and every MLS group the device is in, in an
//! in-memory store. After each call that changes state the app calls `export_state()` and keeps the bytes sealed with a wrapping key
//! that lives in the Android Keystore or the iOS Keychain; at the next start it passes them back to `MlsClient::restore`. The bytes
//! returned by `export_state()` are secret: they contain the private signing key and the group secrets.

use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex, MutexGuard};

use openmls::prelude::tls_codec::{Deserialize as TlsDeserialize, Serialize as TlsSerialize};
use openmls::prelude::*;
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::{MemoryStorage, RustCrypto};
use openmls_traits::crypto::OpenMlsCrypto;
use openmls_traits::random::OpenMlsRand;
use openmls_traits::types::HashType;
use openmls_traits::OpenMlsProvider;

uniffi::setup_scaffolding!();

/// MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519, the suite every MLS implementation must support (RFC 9420 §17.1).
const CIPHERSUITE: Ciphersuite = Ciphersuite::MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519;
const STATE_MAGIC: &[u8; 8] = b"BKMLS\x00\x01\x00";
/// Application messages are padded to a multiple of this many bytes, so their length says less about the text.
const PADDING: usize = 64;
/// Epochs whose secrets are kept for late messages. Older ones are deleted (forward secrecy).
const MAX_PAST_EPOCHS: usize = 8;
const OUT_OF_ORDER_TOLERANCE: u32 = 64;
const MAX_FORWARD_DISTANCE: u32 = 2000;
const SAFETY_ITERATIONS: usize = 5200;

#[derive(Debug, uniffi::Error)]
pub enum CryptoError {
    /// Bytes that don't parse, a key package that fails verification, or an argument out of range.
    BadInput { detail: String },
    /// This device has no state for that group (never joined it, or left).
    NoGroup,
    /// A commit or welcome would put someone in the group who isn't allowed there. Nothing was changed.
    Unauthorized { detail: String },
    /// A message this device sent itself: MLS can't decrypt its own messages. The app keeps its own copy.
    OwnMessage,
    /// The message belongs to an epoch whose keys were deleted, or was already decrypted once.
    Undecryptable { detail: String },
    /// Any other OpenMLS failure.
    Protocol { detail: String },
}

impl std::fmt::Display for CryptoError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            CryptoError::BadInput { detail } => write!(f, "bad input: {detail}"),
            CryptoError::NoGroup => write!(f, "no such group on this device"),
            CryptoError::Unauthorized { detail } => write!(f, "unauthorized: {detail}"),
            CryptoError::OwnMessage => write!(f, "own message"),
            CryptoError::Undecryptable { detail } => write!(f, "undecryptable: {detail}"),
            CryptoError::Protocol { detail } => write!(f, "protocol: {detail}"),
        }
    }
}

impl std::error::Error for CryptoError {}

fn bad(e: impl std::fmt::Debug) -> CryptoError {
    CryptoError::BadInput { detail: format!("{e:?}") }
}
fn proto(e: impl std::fmt::Debug) -> CryptoError {
    CryptoError::Protocol { detail: format!("{e:?}") }
}

/// A peer device's entry from the key directory (`fetch_e2ee_key_packages`): who the server says it belongs to, its signature key, and
/// its key package. The key package must be signed by that key and name that profile, or it is refused.
#[derive(Debug, Clone, uniffi::Record)]
pub struct PeerKeyPackage {
    pub profile_id: String,
    pub identity_key: Vec<u8>,
    pub key_package: Vec<u8>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct GroupStart {
    pub group_id: Vec<u8>,
    /// The Welcome for every added device (one message, encrypted to each of them).
    pub welcome: Vec<u8>,
    /// The epoch the group is in once `confirm` is called.
    pub epoch: u64,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct CommitOut {
    pub commit: Vec<u8>,
    /// Present when the commit adds devices.
    pub welcome: Option<Vec<u8>>,
    /// The epoch the commit was made in; the server accepts one commit per epoch.
    pub from_epoch: u64,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct MemberInfo {
    pub profile_id: String,
    pub identity_key: Vec<u8>,
    pub is_me: bool,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct Decrypted {
    pub plaintext: Vec<u8>,
    /// The sender as MLS authenticated it (its credential). The app checks this against the message's sender_id.
    pub sender_profile_id: String,
    pub sender_identity_key: Vec<u8>,
    pub epoch: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum HandshakeOutcome {
    /// Someone else's commit, applied.
    Applied,
    /// This device's own commit, which was pending: applied.
    OwnApplied,
    /// Already applied earlier (an older epoch, or this device's own commit already confirmed).
    AlreadyApplied,
}

#[derive(Default)]
struct Provider {
    crypto: RustCrypto,
    storage: MemoryStorage,
}

impl OpenMlsProvider for Provider {
    type CryptoProvider = RustCrypto;
    type RandProvider = RustCrypto;
    type StorageProvider = MemoryStorage;
    fn storage(&self) -> &MemoryStorage {
        &self.storage
    }
    fn crypto(&self) -> &RustCrypto {
        &self.crypto
    }
    fn rand(&self) -> &RustCrypto {
        &self.crypto
    }
}

struct Inner {
    provider: Provider,
    signer: SignatureKeyPair,
    profile_id: String,
}

impl Inner {
    fn credential(&self) -> CredentialWithKey {
        CredentialWithKey {
            credential: BasicCredential::new(self.profile_id.as_bytes().to_vec()).into(),
            signature_key: self.signer.to_public_vec().into(),
        }
    }

    fn load(&self, group_id: &[u8]) -> Result<MlsGroup, CryptoError> {
        MlsGroup::load(self.provider.storage(), &GroupId::from_slice(group_id))
            .map_err(proto)?
            .ok_or(CryptoError::NoGroup)
    }

    fn join_config() -> MlsGroupJoinConfig {
        MlsGroupJoinConfig::builder()
            .padding_size(PADDING)
            .max_past_epochs(MAX_PAST_EPOCHS)
            .sender_ratchet_configuration(SenderRatchetConfiguration::new(OUT_OF_ORDER_TOLERANCE, MAX_FORWARD_DISTANCE))
            .use_ratchet_tree_extension(true)
            .build()
    }
}

fn identity_of(c: &Credential) -> String {
    String::from_utf8_lossy(c.serialized_content()).into_owned()
}

/// Parses a directory entry and checks that the key package is well formed, correctly signed, of our ciphersuite, and names the same
/// profile and signature key the directory row does.
fn verified_key_package(crypto: &RustCrypto, peer: &PeerKeyPackage) -> Result<KeyPackage, CryptoError> {
    let kp_in = KeyPackageIn::tls_deserialize_exact(peer.key_package.as_slice()).map_err(bad)?;
    let kp = kp_in.validate(crypto, ProtocolVersion::Mls10).map_err(bad)?;
    if kp.ciphersuite() != CIPHERSUITE {
        return Err(CryptoError::BadInput { detail: "unsupported ciphersuite".into() });
    }
    let leaf = kp.leaf_node();
    if leaf.credential().credential_type() != CredentialType::Basic || identity_of(leaf.credential()) != peer.profile_id {
        return Err(CryptoError::BadInput { detail: "key package names another profile".into() });
    }
    if leaf.signature_key().as_slice() != peer.identity_key.as_slice() {
        return Err(CryptoError::BadInput { detail: "key package is signed by another key".into() });
    }
    Ok(kp)
}

fn check_allowed<'a>(identities: impl Iterator<Item = String>, allowed: &HashSet<&'a str>) -> Result<(), CryptoError> {
    for id in identities {
        if !allowed.contains(id.as_str()) {
            return Err(CryptoError::Unauthorized { detail: format!("{id} is not a member of this chat") });
        }
    }
    Ok(())
}

#[derive(uniffi::Object)]
pub struct MlsClient {
    inner: Mutex<Inner>,
}

impl MlsClient {
    fn lock(&self) -> MutexGuard<'_, Inner> {
        // A panic while locked can't leave half-written MLS state we would then trust: the app drops the client and restores from
        // the last exported state.
        self.inner.lock().unwrap_or_else(|p| p.into_inner())
    }
}

#[uniffi::export]
impl MlsClient {
    /// A new device identity for `profile_id` (a fresh Ed25519 key pair).
    #[uniffi::constructor]
    pub fn new(profile_id: String) -> Result<Arc<Self>, CryptoError> {
        if profile_id.is_empty() || profile_id.len() > 64 {
            return Err(CryptoError::BadInput { detail: "profile id".into() });
        }
        let provider = Provider::default();
        let signer = SignatureKeyPair::new(CIPHERSUITE.signature_algorithm()).map_err(proto)?;
        signer.store(provider.storage()).map_err(proto)?;
        Ok(Arc::new(Self { inner: Mutex::new(Inner { provider, signer, profile_id }) }))
    }

    /// The device as `export_state()` left it.
    #[uniffi::constructor]
    pub fn restore(state: Vec<u8>) -> Result<Arc<Self>, CryptoError> {
        let mut r = Reader { b: &state, at: 0 };
        if r.take(8)? != STATE_MAGIC {
            return Err(CryptoError::BadInput { detail: "not a Bucks MLS state".into() });
        }
        let profile_id = String::from_utf8(r.chunk()?.to_vec()).map_err(bad)?;
        let public = r.chunk()?.to_vec();
        let n = r.u32()? as usize;
        let mut values = HashMap::with_capacity(n);
        for _ in 0..n {
            let k = r.chunk()?.to_vec();
            let v = r.chunk()?.to_vec();
            values.insert(k, v);
        }
        if r.at != state.len() {
            return Err(CryptoError::BadInput { detail: "trailing bytes".into() });
        }
        let provider = Provider { crypto: RustCrypto::default(), storage: MemoryStorage { values: values.into() } };
        let signer = SignatureKeyPair::read(provider.storage(), &public, CIPHERSUITE.signature_algorithm())
            .ok_or(CryptoError::BadInput { detail: "signing key missing from state".into() })?;
        Ok(Arc::new(Self { inner: Mutex::new(Inner { provider, signer, profile_id }) }))
    }

    /// Everything this device knows, to be sealed with the platform wrapping key and stored. Secret.
    pub fn export_state(&self) -> Vec<u8> {
        let inner = self.lock();
        let values = inner.provider.storage.values.read().unwrap_or_else(|p| p.into_inner());
        let mut out = Vec::with_capacity(64 + values.iter().map(|(k, v)| k.len() + v.len() + 8).sum::<usize>());
        out.extend_from_slice(STATE_MAGIC);
        put_chunk(&mut out, inner.profile_id.as_bytes());
        put_chunk(&mut out, inner.signer.public());
        // Sorted, so the same state always gives the same bytes.
        let mut entries: Vec<_> = values.iter().collect();
        entries.sort();
        out.extend_from_slice(&(entries.len() as u32).to_be_bytes());
        for (k, v) in entries {
            put_chunk(&mut out, k);
            put_chunk(&mut out, v);
        }
        out
    }

    pub fn profile_id(&self) -> String {
        self.lock().profile_id.clone()
    }

    /// The public signature key: `identity_key` in the key directory and the input to safety numbers.
    pub fn identity_key(&self) -> Vec<u8> {
        self.lock().signer.to_public_vec()
    }

    /// A last-resort key package for the key directory (`register_e2ee_device`). The directory holds one per device and anyone may
    /// use it to add this device, so it is marked last-resort (RFC 9420 §16.8): reusable, at the cost of forward secrecy for the first
    /// message of a group until the first commit. Call again from time to time to replace it.
    pub fn key_package(&self) -> Result<Vec<u8>, CryptoError> {
        let inner = self.lock();
        let bundle = KeyPackage::builder()
            .mark_as_last_resort()
            .build(CIPHERSUITE, &inner.provider, &inner.signer, inner.credential())
            .map_err(proto)?;
        bundle.key_package().tls_serialize_detached().map_err(proto)
    }

    /// Starts a new group with this device and `peers` in it. The result is pending until `confirm` (the server took the Welcome) or
    /// `abandon` (someone else's group won).
    pub fn create_group(&self, peers: Vec<PeerKeyPackage>) -> Result<GroupStart, CryptoError> {
        if peers.is_empty() {
            return Err(CryptoError::BadInput { detail: "no one to add".into() });
        }
        let inner = self.lock();
        let kps = peers
            .iter()
            .map(|p| verified_key_package(&inner.provider.crypto, p))
            .collect::<Result<Vec<_>, _>>()?;
        let group_id = inner.provider.rand().random_vec(16).map_err(proto)?;
        let config = MlsGroupCreateConfig::builder()
            .ciphersuite(CIPHERSUITE)
            .padding_size(PADDING)
            .max_past_epochs(MAX_PAST_EPOCHS)
            .sender_ratchet_configuration(SenderRatchetConfiguration::new(OUT_OF_ORDER_TOLERANCE, MAX_FORWARD_DISTANCE))
            .use_ratchet_tree_extension(true)
            .build();
        let mut group = MlsGroup::new_with_group_id(
            &inner.provider,
            &inner.signer,
            &config,
            GroupId::from_slice(&group_id),
            inner.credential(),
        )
        .map_err(proto)?;
        let (_commit, welcome, _info) = group.add_members(&inner.provider, &inner.signer, &kps).map_err(proto)?;
        Ok(GroupStart {
            group_id,
            welcome: welcome.to_bytes().map_err(proto)?,
            epoch: group.epoch().as_u64() + 1,
        })
    }

    /// Joins a group from a Welcome. `allowed_profiles` are the chat's members: a Welcome into a group holding anyone else is refused.
    /// Answers the group id.
    pub fn join(&self, welcome: Vec<u8>, allowed_profiles: Vec<String>) -> Result<Vec<u8>, CryptoError> {
        let inner = self.lock();
        let msg = MlsMessageIn::tls_deserialize_exact(welcome.as_slice()).map_err(bad)?;
        let welcome = match msg.extract() {
            MlsMessageBodyIn::Welcome(w) => w,
            _ => return Err(CryptoError::BadInput { detail: "not a welcome".into() }),
        };
        let staged = StagedWelcome::new_from_welcome(&inner.provider, &Inner::join_config(), welcome, None).map_err(proto)?;
        let allowed: HashSet<&str> = allowed_profiles.iter().map(|s| s.as_str()).collect();
        check_allowed(staged.members().map(|m| identity_of(&m.credential)), &allowed)?;
        if staged.group_context().ciphersuite() != CIPHERSUITE {
            return Err(CryptoError::BadInput { detail: "unsupported ciphersuite".into() });
        }
        let group = staged.into_group(&inner.provider).map_err(proto)?;
        Ok(group.group_id().as_slice().to_vec())
    }

    pub fn has_group(&self, group_id: Vec<u8>) -> bool {
        self.lock().load(&group_id).is_ok()
    }

    pub fn epoch(&self, group_id: Vec<u8>) -> Result<u64, CryptoError> {
        Ok(self.lock().load(&group_id)?.epoch().as_u64())
    }

    pub fn members(&self, group_id: Vec<u8>) -> Result<Vec<MemberInfo>, CryptoError> {
        let inner = self.lock();
        let group = inner.load(&group_id)?;
        let me = group.own_leaf_index();
        Ok(group
            .members()
            .map(|m| MemberInfo { profile_id: identity_of(&m.credential), identity_key: m.signature_key.clone(), is_me: m.index == me })
            .collect())
    }

    /// Adds `add` and removes the members whose signature key is in `remove_identity_keys`, in one commit. Pending until `confirm`
    /// (the server accepted it for this epoch) or `discard` (someone else's commit got this epoch first).
    pub fn commit_changes(
        &self,
        group_id: Vec<u8>,
        add: Vec<PeerKeyPackage>,
        remove_identity_keys: Vec<Vec<u8>>,
    ) -> Result<CommitOut, CryptoError> {
        let inner = self.lock();
        let mut group = inner.load(&group_id)?;
        let kps = add.iter().map(|p| verified_key_package(&inner.provider.crypto, p)).collect::<Result<Vec<_>, _>>()?;
        let me = group.own_leaf_index();
        let removals: Vec<LeafNodeIndex> = group
            .members()
            .filter(|m| m.index != me && remove_identity_keys.iter().any(|k| k.as_slice() == m.signature_key.as_slice()))
            .map(|m| m.index)
            .collect();
        let from_epoch = group.epoch().as_u64();
        // With nothing to add or remove this is a plain key update (new secrets for everyone, post-compromise security).
        let bundle = group
            .commit_builder()
            .propose_adds(kps)
            .propose_removals(removals)
            .load_psks(inner.provider.storage())
            .map_err(proto)?
            .build(inner.provider.rand(), inner.provider.crypto(), &inner.signer, |_| true)
            .map_err(proto)?
            .stage_commit(&inner.provider)
            .map_err(proto)?;
        let welcome = bundle.to_welcome_msg().map(|w| w.to_bytes()).transpose().map_err(proto)?;
        let commit = bundle.into_commit().to_bytes().map_err(proto)?;
        Ok(CommitOut { commit, welcome, from_epoch })
    }

    /// Applies this device's pending commit (or a new group's first commit).
    pub fn confirm(&self, group_id: Vec<u8>) -> Result<u64, CryptoError> {
        let inner = self.lock();
        let mut group = inner.load(&group_id)?;
        if group.pending_commit().is_some() {
            group.merge_pending_commit(&inner.provider).map_err(proto)?;
        }
        Ok(group.epoch().as_u64())
    }

    /// Drops this device's pending commit: the server gave the epoch to someone else.
    pub fn discard(&self, group_id: Vec<u8>) -> Result<(), CryptoError> {
        let inner = self.lock();
        let mut group = inner.load(&group_id)?;
        group.clear_pending_commit(inner.provider.storage()).map_err(proto)
    }

    /// Forgets a group this device started but the server refused, or one it was removed from.
    pub fn abandon(&self, group_id: Vec<u8>) -> Result<(), CryptoError> {
        let inner = self.lock();
        let mut group = inner.load(&group_id)?;
        group.delete(inner.provider.storage()).map_err(proto)
    }

    /// Processes a commit from the server's handshake log, in epoch order. `allowed_profiles` are the chat's current members: a
    /// commit adding anyone else is refused and nothing changes.
    pub fn process_commit(
        &self,
        group_id: Vec<u8>,
        commit: Vec<u8>,
        allowed_profiles: Vec<String>,
    ) -> Result<HandshakeOutcome, CryptoError> {
        let inner = self.lock();
        let mut group = inner.load(&group_id)?;
        let msg = MlsMessageIn::tls_deserialize_exact(commit.as_slice()).map_err(bad)?;
        let pm = msg.try_into_protocol_message().map_err(bad)?;
        if pm.group_id().as_slice() != group_id.as_slice() {
            return Err(CryptoError::BadInput { detail: "commit for another group".into() });
        }
        if pm.epoch().as_u64() < group.epoch().as_u64() {
            return Ok(HandshakeOutcome::AlreadyApplied);
        }
        let processed = group.process_message(&inner.provider, pm).map_err(proto)?;
        match processed.into_content() {
            ProcessedMessageContent::StagedCommitMessage(staged) => {
                let allowed: HashSet<&str> = allowed_profiles.iter().map(|s| s.as_str()).collect();
                check_allowed(
                    staged.add_proposals().map(|a| identity_of(a.add_proposal().key_package().leaf_node().credential())),
                    &allowed,
                )?;
                let removed = staged.self_removed();
                group.merge_staged_commit(&inner.provider, *staged).map_err(proto)?;
                if removed {
                    group.delete(inner.provider.storage()).map_err(proto)?;
                }
                Ok(HandshakeOutcome::Applied)
            }
            ProcessedMessageContent::OwnPendingCommit => {
                group.merge_pending_commit(&inner.provider).map_err(proto)?;
                Ok(HandshakeOutcome::OwnApplied)
            }
            ProcessedMessageContent::OwnPrivateMessage => {
                if group.pending_commit().is_some() {
                    group.merge_pending_commit(&inner.provider).map_err(proto)?;
                    Ok(HandshakeOutcome::OwnApplied)
                } else {
                    Ok(HandshakeOutcome::AlreadyApplied)
                }
            }
            _ => Err(CryptoError::BadInput { detail: "not a commit".into() }),
        }
    }

    /// Encrypts an application message for the group's current epoch.
    pub fn encrypt(&self, group_id: Vec<u8>, plaintext: Vec<u8>) -> Result<Vec<u8>, CryptoError> {
        let inner = self.lock();
        let mut group = inner.load(&group_id)?;
        if group.pending_commit().is_some() {
            // A message sent now would be in the old epoch while our commit is in flight; the app confirms or discards first.
            return Err(CryptoError::Protocol { detail: "a commit is pending".into() });
        }
        let out = group.create_message(&inner.provider, &inner.signer, &plaintext).map_err(proto)?;
        out.to_bytes().map_err(proto)
    }

    /// Decrypts an application message. Each message can be decrypted once: the keys are deleted right after (forward secrecy), so the
    /// app keeps the plaintext it shows.
    pub fn decrypt(&self, group_id: Vec<u8>, ciphertext: Vec<u8>) -> Result<Decrypted, CryptoError> {
        let inner = self.lock();
        let mut group = inner.load(&group_id)?;
        let msg = MlsMessageIn::tls_deserialize_exact(ciphertext.as_slice()).map_err(bad)?;
        let pm = msg.try_into_protocol_message().map_err(bad)?;
        if pm.group_id().as_slice() != group_id.as_slice() {
            return Err(CryptoError::BadInput { detail: "message for another group".into() });
        }
        let epoch = pm.epoch().as_u64();
        let processed = group
            .process_message(&inner.provider, pm)
            .map_err(|e| CryptoError::Undecryptable { detail: format!("{e:?}") })?;
        let sender_key = match processed.sender() {
            Sender::Member(idx) => group.member_at(*idx).map(|m| m.signature_key).unwrap_or_default(),
            _ => Vec::new(),
        };
        let sender = identity_of(processed.credential());
        match processed.into_content() {
            ProcessedMessageContent::ApplicationMessage(app) => {
                if sender_key.is_empty() {
                    return Err(CryptoError::Undecryptable { detail: "sender is not a member".into() });
                }
                Ok(Decrypted { plaintext: app.into_bytes(), sender_profile_id: sender, sender_identity_key: sender_key, epoch })
            }
            ProcessedMessageContent::OwnPrivateMessage => Err(CryptoError::OwnMessage),
            _ => Err(CryptoError::BadInput { detail: "not an application message".into() }),
        }
    }

    /// A secret derived from the group's current epoch (MLS exporter, RFC 9420 §8.5), e.g. a call's media key. Everyone in the
    /// group derives the same bytes for the same label and context; nobody else can.
    pub fn export_secret(&self, group_id: Vec<u8>, label: String, context: Vec<u8>, length: u32) -> Result<Vec<u8>, CryptoError> {
        if length == 0 || length > 64 {
            return Err(CryptoError::BadInput { detail: "length must be 1 to 64".into() });
        }
        let inner = self.lock();
        let group = inner.load(&group_id)?;
        let secret = group.export_secret(inner.provider.crypto(), &label, &context, length as usize).map_err(proto)?;
        Ok(secret.as_slice().to_vec())
    }
}

/// The 60-digit safety number two people compare (in person, or by scanning the QR code) to check that nobody is in the middle:
/// 30 digits for each side, ordered by profile id so both phones show the same number. Each side's half is SHA-512 iterated over its
/// signature key and profile id, as Signal's safety numbers are.
#[uniffi::export]
pub fn safety_number(
    my_profile_id: String,
    my_identity_keys: Vec<Vec<u8>>,
    their_profile_id: String,
    their_identity_keys: Vec<Vec<u8>>,
) -> Result<String, CryptoError> {
    if my_identity_keys.is_empty() || their_identity_keys.is_empty() {
        return Err(CryptoError::BadInput { detail: "no keys".into() });
    }
    let crypto = RustCrypto::default();
    let a = half(&crypto, &my_profile_id, &my_identity_keys)?;
    let b = half(&crypto, &their_profile_id, &their_identity_keys)?;
    Ok(if my_profile_id <= their_profile_id { a + &b } else { b + &a })
}

fn half(crypto: &RustCrypto, profile_id: &str, keys: &[Vec<u8>]) -> Result<String, CryptoError> {
    let mut keys: Vec<&Vec<u8>> = keys.iter().collect();
    keys.sort();
    let mut material = Vec::new();
    for k in keys {
        put_chunk(&mut material, k);
    }
    let mut seed = b"BucksSafetyNumber\x00\x01".to_vec();
    put_chunk(&mut seed, profile_id.as_bytes());
    let mut h = seed.clone();
    h.extend_from_slice(&material);
    for _ in 0..SAFETY_ITERATIONS {
        let mut next = crypto.hash(HashType::Sha2_512, &h).map_err(proto)?;
        next.extend_from_slice(&material);
        h = next;
    }
    let digest = &h[..30];
    let mut out = String::with_capacity(30);
    for chunk in digest.chunks(5) {
        let n = chunk.iter().fold(0u64, |acc, b| (acc << 8) | u64::from(*b));
        out.push_str(&format!("{:05}", n % 100_000));
    }
    Ok(out)
}

/// The crate and OpenMLS versions, for the About screen and bug reports.
#[uniffi::export]
pub fn crypto_version() -> String {
    format!("bucks_crypto {} (openmls 0.10.0)", env!("CARGO_PKG_VERSION"))
}

fn put_chunk(out: &mut Vec<u8>, b: &[u8]) {
    out.extend_from_slice(&(b.len() as u32).to_be_bytes());
    out.extend_from_slice(b);
}

struct Reader<'a> {
    b: &'a [u8],
    at: usize,
}

impl<'a> Reader<'a> {
    fn take(&mut self, n: usize) -> Result<&'a [u8], CryptoError> {
        let end = self.at.checked_add(n).filter(|e| *e <= self.b.len()).ok_or(CryptoError::BadInput { detail: "truncated state".into() })?;
        let s = &self.b[self.at..end];
        self.at = end;
        Ok(s)
    }
    fn u32(&mut self) -> Result<u32, CryptoError> {
        let s = self.take(4)?;
        Ok(u32::from_be_bytes([s[0], s[1], s[2], s[3]]))
    }
    fn chunk(&mut self) -> Result<&'a [u8], CryptoError> {
        let n = self.u32()? as usize;
        self.take(n)
    }
}

#[cfg(test)]
mod tests;
